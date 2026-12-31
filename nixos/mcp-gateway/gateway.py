"""One MCP connector in front of the homelab apps that speak MCP.

Claude and ChatGPT sign in here over OAuth. The gateway signs the same person in
to Authelia and to each app their LLDAP groups allow, keeps those app sign-ins
renewed, and forwards tool calls with that person's own app token.
"""

import asyncio
import base64
import collections
import contextlib
import datetime
import hashlib
import html
import json
import logging
import os
import re
import secrets
import sqlite3
import time
from urllib.parse import urlencode, urlsplit

import httpx2
import uvicorn
from cryptography.fernet import Fernet
from mcp.client import Client
from mcp.client.streamable_http import streamable_http_client
from mcp.server.auth.middleware.auth_context import get_access_token
from mcp.server.auth.provider import (
    AccessToken,
    AuthorizationCode,
    AuthorizeError,
    ProviderTokenVerifier,
    RefreshToken,
    RegistrationError,
    TokenError,
    construct_redirect_uri,
)
from mcp.server.auth.settings import (
    AuthSettings,
    ClientRegistrationOptions,
    RevocationOptions,
)
from mcp.server.lowlevel import Server
from mcp.server.transport_security import TransportSecuritySettings
from mcp.shared.auth import OAuthClientInformationFull, OAuthToken
from mcp_types import CallToolResult, ListToolsResult, TextContent
from starlette.responses import HTMLResponse, RedirectResponse
from starlette.routing import Route

log = logging.getLogger("mcp-gateway")

MINUTE = 60
HOUR = 60 * MINUTE
DAY = 24 * HOUR

SCOPES = ["mcp", "offline_access"]
COOKIE = "__Host-mcp-sign-in"
MAX_RECORD_BYTES = 16 * 1024

CLIENT_CALLBACKS = re.compile(
    r"https://claude\.(ai|com)/api/mcp/auth_callback"
    r"|https://chatgpt\.com/connector/oauth/[\w-]+"
    r"|https://chatgpt\.com/connector_platform_oauth_redirect"
)


class Rejected(Exception):
    """An app or Authelia refused a request, so retrying it will not help."""

    def __init__(self, message, error=None):
        super().__init__(message)
        self.error = error


class NotLinked(Exception):
    """The person has to sign in again before this app can be used."""


def digest(secret):
    return hashlib.sha256(secret.encode()).hexdigest()


def client_label(redirect_uri):
    """Name the app a sign-in returns to, or None if it may not use the gateway."""
    url = urlsplit(redirect_uri)
    if url.scheme == "http" and url.hostname in ("localhost", "127.0.0.1"):
        return "An app on this computer"
    if not CLIENT_CALLBACKS.fullmatch(redirect_uri):
        return None
    return "ChatGPT" if url.hostname == "chatgpt.com" else "Claude"


class Http:
    """JSON requests that never carry cookies from one request to the next.

    Donetick sets its refresh token as a cookie and prefers that cookie over the
    request body, so a shared client would renew one person's session as another.
    """

    def __init__(self, transport=None):
        self.transport = transport

    def client(self, **options):
        return httpx2.AsyncClient(transport=self.transport, **options)

    async def __call__(self, method, url, **options):
        async with self.client(timeout=10) as client:
            response = await client.request(method, url, **options)
        if 400 <= response.status_code < 500 and response.status_code != 429:
            try:
                error = response.json().get("error")
            except ValueError, AttributeError:
                error = None
            raise Rejected(f"{method} {url}: HTTP {response.status_code}", error)
        response.raise_for_status()
        return response.json() if response.content else {}


def bearer(token):
    return {"Authorization": f"Bearer {token}"}


class Store:
    """Encrypted records in SQLite. Secrets used as keys are stored hashed."""

    def __init__(self, path, key):
        self.fernet = Fernet(key)
        self.db = sqlite3.connect(path, autocommit=True)
        self.db.execute(
            "CREATE TABLE IF NOT EXISTS records ("
            " kind TEXT, key TEXT, owner TEXT, grant_id TEXT, expires REAL,"
            " value BLOB NOT NULL, PRIMARY KEY (kind, key))"
        )

    def put(self, kind, key, value, *, expires=None, owner=None, grant=None):
        blob = self.fernet.encrypt(json.dumps(value).encode())
        self.db.execute(
            "INSERT OR REPLACE INTO records VALUES (?, ?, ?, ?, ?, ?)",
            (kind, digest(key), owner, grant, expires, blob),
        )

    def get(self, kind, key):
        row = self.db.execute(
            "SELECT value FROM records WHERE kind = ? AND key = ?"
            " AND (expires IS NULL OR expires > ?)",
            (kind, digest(key), time.time()),
        ).fetchone()
        return row and json.loads(self.fernet.decrypt(row[0]))

    def pop(self, kind, key):
        value = self.get(kind, key)
        self.delete(kind, key)
        return value

    def delete(self, kind, key):
        self.db.execute(
            "DELETE FROM records WHERE kind = ? AND key = ?", (kind, digest(key))
        )

    def values(self, kind):
        rows = self.db.execute("SELECT value FROM records WHERE kind = ?", (kind,))
        return [json.loads(self.fernet.decrypt(blob)) for (blob,) in rows.fetchall()]

    def delete_grant(self, grant):
        self.db.execute("DELETE FROM records WHERE grant_id = ?", (grant,))

    def sign_out(self, owner):
        self.db.execute(
            "DELETE FROM records WHERE owner = ? AND kind IN ('access', 'refresh')",
            (owner,),
        )

    def signed_in(self, owner):
        return bool(
            self.db.execute(
                "SELECT 1 FROM records WHERE owner = ? AND kind = 'refresh'"
                " AND expires > ?",
                (owner, time.time()),
            ).fetchone()
        )

    def purge(self):
        self.db.execute("DELETE FROM records WHERE expires <= ?", (time.time(),))


class Outline:
    key = "outline"
    label = "Outline"
    groups = [{"mcp-outline"}]

    def __init__(self, http, *, url, client_id, client_secret, redirect_uri):
        self.http = http
        self.url = url
        self.mcp_url = f"{url}/mcp"
        self.client = {"client_id": client_id, "client_secret": client_secret}
        self.redirect_uri = redirect_uri

    def allows(self, tool):
        return True

    def authorize_url(self, **request):
        query = {
            "client_id": self.client["client_id"],
            "redirect_uri": self.redirect_uri,
            "scope": "read write",
            **request,
        }
        return f"{self.url}/oauth/authorize?{urlencode(query)}"

    async def _tokens(self, **grant):
        tokens = await self.http(
            "POST", f"{self.url}/oauth/token", data={**self.client, **grant}
        )
        return {
            "token": tokens["access_token"],
            "refresh": tokens["refresh_token"],
            "expires": time.time() + tokens["expires_in"],
        }

    async def link(self, code, verifier):
        link = await self._tokens(
            grant_type="authorization_code",
            code=code,
            code_verifier=verifier,
            redirect_uri=self.redirect_uri,
        )
        account = await self.http(
            "POST", f"{self.url}/api/auth.info", json={}, headers=bearer(link["token"])
        )
        return {**link, "email": account["data"]["user"]["email"]}

    async def renew(self, link, save):
        try:
            link.update(
                await self._tokens(
                    grant_type="refresh_token", refresh_token=link["refresh"]
                )
            )
        except Rejected as error:
            # Anything else is a mistake in the gateway's own client credentials,
            # which must not cost people their sign-ins.
            if error.error != "invalid_grant":
                raise RuntimeError(f"Outline: {error} ({error.error})") from error
            raise
        save()

    async def revoke(self, link):
        await self.http(
            "POST", f"{self.url}/oauth/revoke", data={"token": link["refresh"]}
        )


class Donetick:
    key = "donetick"
    label = "Donetick"
    # Authelia only lets members of the second set sign in to Donetick.
    groups = [{"mcp-donetick"}, {"donetick", "donetick-admin"}]
    scopes = [
        "chores:read",
        "chores:write",
        "chores:execute",
        "labels:read",
        "projects:read",
        "profile:read",
    ]
    # What those scopes permit; Donetick lists every tool whatever the token.
    tools = {
        "list_chores",
        "get_chore",
        "create_chore",
        "update_chore",
        "complete_chore",
        "skip_chore",
        "archive_chore",
        "unarchive_chore",
        "get_chore_history",
        "list_recent_activity",
        "list_labels",
        "list_projects",
    }

    def __init__(self, http, *, url, auth_url, redirect_uri):
        self.http = http
        self.api = f"{url}/api/v1"
        self.mcp_url = f"{url}/mcp"
        self.auth_url = auth_url
        self.redirect_uri = redirect_uri

    def allows(self, tool):
        return tool in self.tools

    def authorize_url(self, *, response_type, state, **pkce):
        # Donetick exchanges the code without a verifier, so asking Authelia for
        # PKCE here would make that exchange fail.
        query = {
            "client_id": "donetick",
            "redirect_uri": self.redirect_uri,
            "scope": "openid profile email groups",
            "response_type": response_type,
            "state": state,
        }
        return f"{self.auth_url}/api/oidc/authorization?{urlencode(query)}"

    def _token_request(self):
        expires = int(time.time()) + 7 * DAY
        when = datetime.datetime.fromtimestamp(expires, datetime.UTC)
        return {"scopes": self.scopes, "expiresAt": when.isoformat()}, expires

    async def link(self, code, verifier):
        session = await self.http(
            "POST",
            f"{self.api}/auth/oauth2/callback",
            json={"code": code, "redirect_uri": self.redirect_uri},
        )
        if session.get("mfaRequired"):
            raise Rejected("the account uses Donetick's own two-factor", "mfa")
        headers = bearer(session["access_token"])
        profile = await self.http(
            "GET", f"{self.api}/users/profile", headers=headers
        )
        body, expires = self._token_request()
        created = await self.http(
            "POST",
            f"{self.api}/users/tokens",
            json={"name": f"mcp-gateway {secrets.token_hex(4)}", **body},
            headers=headers,
        )
        return {
            "token": created["res"]["token"],
            "token_id": created["res"]["id"],
            "expires": expires,
            "session": session["access_token"],
            "refresh": session["refresh_token"],
            "email": profile["res"]["email"],
        }

    async def renew(self, link, save):
        session = await self.http(
            "POST",
            f"{self.api}/auth/refresh",
            json={"refresh_token": link["refresh"]},
        )
        link["session"] = session["access_token"]
        link["refresh"] = session["refresh_token"]
        # The old refresh token is already spent, so keep the new one even if
        # extending the API token fails.
        save()
        body, expires = self._token_request()
        await self.http(
            "PUT",
            f"{self.api}/users/tokens/{link['token_id']}",
            json=body,
            headers=bearer(link["session"]),
        )
        link["expires"] = expires
        save()

    async def revoke(self, link):
        with contextlib.suppress(Rejected):
            await self.http(
                "DELETE",
                f"{self.api}/users/tokens/{link['token_id']}",
                headers=bearer(link["session"]),
            )
        await self.http(
            "POST",
            f"{self.api}/auth/logout",
            json={"refresh_token": link["refresh"]},
        )


class Authelia:
    key = "authelia"
    label = "Authelia"

    def __init__(self, http, *, url, client_id, client_secret, redirect_uri):
        self.http = http
        self.url = url
        self.client = {"client_id": client_id, "client_secret": client_secret}
        self.redirect_uri = redirect_uri

    def authorize_url(self, **request):
        query = {
            "client_id": self.client["client_id"],
            "redirect_uri": self.redirect_uri,
            "scope": "openid profile email",
            **request,
        }
        return f"{self.url}/api/oidc/authorization?{urlencode(query)}"

    async def username(self, code, verifier):
        tokens = await self.http(
            "POST",
            f"{self.url}/api/oidc/token",
            data={
                **self.client,
                "grant_type": "authorization_code",
                "code": code,
                "code_verifier": verifier,
                "redirect_uri": self.redirect_uri,
            },
        )
        claims = await self.http(
            "GET",
            f"{self.url}/api/oidc/userinfo",
            headers=bearer(tokens["access_token"]),
        )
        return claims["preferred_username"].lower()


class Directory:
    """Who may use which app, read from LLDAP and never guessed when it is down."""

    def __init__(self, http, *, url, username, password, apps):
        self.http = http
        self.url = url
        self.credentials = {"username": username, "password": password}
        self.apps = apps
        self.lock = asyncio.Lock()
        self.people = {}
        self.fetched = 0

    async def _fetch(self):
        login = await self.http(
            "POST", f"{self.url}/auth/simple/login", json=self.credentials
        )
        result = await self.http(
            "POST",
            f"{self.url}/api/graphql",
            json={"query": "{ users { id email groups { displayName } } }"},
            headers=bearer(login["token"]),
        )
        if result.get("errors"):
            raise RuntimeError(f"LLDAP: {result['errors']}")
        return {
            person["id"].lower(): (
                person["email"].lower(),
                {group["displayName"] for group in person["groups"]},
            )
            for person in result["data"]["users"]
        }

    async def lookup(self, user):
        """Return the person's email and the apps their groups allow."""
        async with self.lock:
            if time.time() - self.fetched > MINUTE:
                self.people = await self._fetch()
                self.fetched = time.time()
        email, groups = self.people.get(user, (None, set()))
        return email, [
            app for app in self.apps if all(groups & wanted for wanted in app.groups)
        ]


class Links:
    """Each person's sign-in to each app, renewed by one task at a time."""

    def __init__(self, store):
        self.store = store
        self.locks = collections.defaultdict(asyncio.Lock)
        self.tasks = set()

    async def _finish(self, work):
        """Run work to its end even if the request that started it is cancelled.

        Refresh tokens work once, so losing a response loses the sign-in.
        """
        task = asyncio.create_task(work)
        self.tasks.add(task)
        task.add_done_callback(self.tasks.discard)
        return await asyncio.shield(task)

    def _save(self, app, user, link):
        self.store.put("link", f"{app.key}:{user}", link)

    def _get(self, app, user):
        return self.store.get("link", f"{app.key}:{user}")

    async def _renew(self, app, user, link):
        try:
            await app.renew(link, lambda: self._save(app, user, link))
        except Rejected as error:
            log.warning("%s refused to renew %s: %s", app.label, user, error)
            if link["expires"] > time.time():
                return
            self.store.delete("link", f"{app.key}:{user}")
            # Without a gateway token, Claude and ChatGPT ask to reconnect.
            self.store.sign_out(user)
            raise NotLinked(app.label) from error
        link["renewed"] = time.time()
        self._save(app, user, link)

    async def token(self, app, user):
        async def work():
            async with self.locks[app.key, user]:
                link = self._get(app, user)
                if link is None:
                    raise NotLinked(app.label)
                if link["expires"] - time.time() < MINUTE:
                    await self._renew(app, user, link)
                return link["token"]

        return await self._finish(work())

    async def renew(self, app, user):
        async def work():
            async with self.locks[app.key, user]:
                link = self._get(app, user)
                if link and time.time() - link["renewed"] > DAY:
                    await self._renew(app, user, link)

        await self._finish(work())

    async def replace(self, app, user, link):
        async def work():
            async with self.locks[app.key, user]:
                old = self._get(app, user)
                now = time.time()
                self._save(
                    app,
                    user,
                    {**link, "app": app.key, "user": user, "renewed": now, "made": now},
                )
            if old:
                await self._revoke(app, old)

        await self._finish(work())

    async def _revoke(self, app, link):
        try:
            await app.revoke(link)
        except (Rejected, httpx2.HTTPError) as error:
            log.warning("could not revoke a %s sign-in: %s", app.label, error)

    async def remove(self, app, user):
        async def work():
            async with self.locks[app.key, user]:
                link = self._get(app, user)
                if link is None:
                    return
                with contextlib.suppress(Rejected):
                    await app.revoke(link)
                self.store.delete("link", f"{app.key}:{user}")

        await self._finish(work())


class GrantedRefresh(RefreshToken):
    grant: str


class GrantedAccess(AccessToken):
    grant: str


class OAuth:
    """What the MCP SDK's /authorize, /token, /register and /revoke call."""

    def __init__(self, store, directory, public_url):
        self.store = store
        self.directory = directory
        self.public_url = public_url
        self.resource = f"{public_url}/mcp"

    async def get_client(self, client_id):
        client = self.store.get("client", client_id)
        return client and OAuthClientInformationFull.model_validate(client)

    async def register_client(self, client_info):
        if not client_info.redirect_uris or not all(
            client_label(str(uri)) for uri in client_info.redirect_uris
        ):
            raise RegistrationError(
                "invalid_redirect_uri", "Only Claude and ChatGPT may connect"
            )
        client_info.scope = " ".join(SCOPES)
        record = client_info.model_dump(mode="json", exclude_none=True)
        if len(json.dumps(record)) > MAX_RECORD_BYTES:
            raise RegistrationError("invalid_client_metadata", "Too large")
        # Anyone can register, so forget clients nobody signs in with.
        self.store.put(
            "client", client_info.client_id, record, expires=time.time() + DAY
        )

    async def authorize(self, client, params):
        if params.resource and params.resource.rstrip("/") != self.resource:
            raise AuthorizeError("invalid_target", "Unknown resource")
        flow = {
            "client_id": client.client_id,
            "params": params.model_dump(mode="json"),
        }
        if len(json.dumps(flow)) > MAX_RECORD_BYTES:
            raise AuthorizeError("invalid_request", "Too large")
        flow_id = secrets.token_urlsafe(32)
        self.store.put("flow", flow_id, flow, expires=time.time() + 15 * MINUTE)
        return f"{self.public_url}/oauth/start?{urlencode({'flow': flow_id})}"

    def issue_code(self, flow, user):
        """Return the address that hands the finished sign-in to the client."""
        params = flow["params"]
        client = self.store.get("client", flow["client_id"])
        if client is None:
            raise Rejected("the client registration expired")
        self.store.put("client", flow["client_id"], client)
        code = secrets.token_urlsafe(32)
        expires = time.time() + 5 * MINUTE
        granted = AuthorizationCode(
            code=code,
            scopes=params["scopes"] or SCOPES,
            expires_at=expires,
            client_id=flow["client_id"],
            code_challenge=params["code_challenge"],
            redirect_uri=params["redirect_uri"],
            redirect_uri_provided_explicitly=params["redirect_uri_provided_explicitly"],
            resource=self.resource,
            subject=user,
        )
        self.store.put(
            "code", code, granted.model_dump(mode="json"), expires=expires, owner=user
        )
        return construct_redirect_uri(
            params["redirect_uri"], code=code, state=params["state"]
        )

    def _issue_tokens(self, user, client_id, scopes, grant):
        common = {
            "client_id": client_id,
            "scopes": scopes,
            "resource": self.resource,
            "subject": user,
            "grant": grant,
        }
        issued = {}
        for kind, lifetime in (("access", HOUR), ("refresh", 60 * DAY)):
            issued[kind] = secrets.token_urlsafe(32)
            expires = int(time.time()) + lifetime
            self.store.put(
                kind,
                issued[kind],
                {**common, "expires_at": expires},
                expires=expires,
                owner=user,
                grant=grant,
            )
        return OAuthToken(
            access_token=issued["access"],
            refresh_token=issued["refresh"],
            expires_in=HOUR,
            scope=" ".join(scopes),
        )

    async def _require_access(self, user):
        _, apps = await self.directory.lookup(user)
        if not apps:
            raise TokenError("invalid_grant", "This account has no MCP apps")

    async def load_authorization_code(self, client, authorization_code):
        code = self.store.get("code", authorization_code)
        return code and AuthorizationCode.model_validate(code)

    async def exchange_authorization_code(self, client, authorization_code):
        await self._require_access(authorization_code.subject)
        if self.store.pop("code", authorization_code.code) is None:
            raise TokenError("invalid_grant", "This code was already used")
        return self._issue_tokens(
            authorization_code.subject,
            client.client_id,
            authorization_code.scopes,
            grant=secrets.token_hex(16),
        )

    async def load_refresh_token(self, client, refresh_token):
        record = self.store.get("refresh", refresh_token)
        return record and GrantedRefresh(token=refresh_token, **record)

    async def exchange_refresh_token(self, client, refresh_token, scopes):
        await self._require_access(refresh_token.subject)
        record = self.store.get("refresh", refresh_token.token)
        if record is None:
            raise TokenError("invalid_grant", "This sign-in was revoked")
        # A minute of overlap lets the client retry if it lost the response.
        self.store.put(
            "refresh",
            refresh_token.token,
            record,
            expires=min(record["expires_at"], time.time() + MINUTE),
            owner=refresh_token.subject,
            grant=refresh_token.grant,
        )
        # Narrower scopes would not limit anything, so the grant keeps its own.
        return self._issue_tokens(
            refresh_token.subject,
            client.client_id,
            refresh_token.scopes,
            refresh_token.grant,
        )

    async def load_access_token(self, token):
        record = self.store.get("access", token)
        return record and GrantedAccess(token=token, **record)

    async def revoke_token(self, token):
        self.store.delete_grant(token.grant)


PAGE = """<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title}</title>
<style>
  :root {{ color-scheme: light dark; }}
  body {{ font: 1.1rem/1.5 system-ui; max-width: 32rem; margin: 15vh auto; padding: 0 1rem; }}
  button {{ font: inherit; padding: .5rem 1.25rem; }}
</style>
<h1>{title}</h1>
{body}
</html>
"""


def page(title, body, status=200):
    return HTMLResponse(
        PAGE.format(title=html.escape(title), body=body),
        status_code=status,
        headers={
            "Cache-Control": "no-store",
            "Content-Security-Policy": "default-src 'none';"
            " style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'",
            "Referrer-Policy": "no-referrer",
        },
    )


def problem(message):
    return page(
        "Sign-in didn't finish",
        f"<p>{html.escape(message)}</p>"
        "<p>Go back to Claude or ChatGPT and connect again.</p>",
        status=400,
    )


class SignIn:
    """The browser half: consent, Authelia, then each app the person may use."""

    def __init__(self, store, authelia, directory, links, oauth):
        self.store = store
        self.authelia = authelia
        self.directory = directory
        self.links = links
        self.oauth = oauth
        self.steps = {step.key: step for step in (authelia, *directory.apps)}

    def routes(self):
        return [
            Route("/oauth/start", self.start, methods=["GET"]),
            Route("/oauth/start", self.approve, methods=["POST"]),
            Route("/oauth/{step}/callback", self.callback, methods=["GET"]),
        ]

    async def start(self, request):
        flow_id = request.query_params.get("flow", "")
        flow = self.store.get("flow", flow_id)
        if flow is None or "step" in flow:
            return problem("This sign-in expired.")
        browser = request.cookies.get(COOKIE) or secrets.token_urlsafe(32)
        label = client_label(flow["params"]["redirect_uri"])
        response = page(
            f"{label} wants to connect",
            "<p>It will be able to read and change things in your homelab apps as"
            " you. Continue only if you just started this yourself.</p>"
            '<form method="post">'
            f'<input type="hidden" name="flow" value="{html.escape(flow_id)}">'
            f'<input type="hidden" name="browser" value="{html.escape(browser)}">'
            "<button>Continue</button></form>",
        )
        response.set_cookie(
            COOKIE, browser, max_age=HOUR, secure=True, httponly=True, samesite="lax"
        )
        return response

    def _same_browser(self, request, expected):
        cookie = request.cookies.get(COOKIE, "")
        return bool(cookie) and secrets.compare_digest(digest(cookie), expected)

    async def approve(self, request):
        form = await request.form()
        browser = digest(str(form.get("browser", "")))
        flow_id = str(form.get("flow", ""))
        flow = self.store.get("flow", flow_id)
        if (
            flow is None
            or "step" in flow
            or not self._same_browser(request, browser)
        ):
            return problem("This sign-in expired.")
        self.store.delete("flow", flow_id)
        return self._send_to(self.authelia, {**flow, "browser": browser})

    def _send_to(self, step, flow):
        state = secrets.token_urlsafe(32)
        verifier = secrets.token_urlsafe(48)
        challenge = base64.urlsafe_b64encode(
            hashlib.sha256(verifier.encode()).digest()
        ).rstrip(b"=")
        self.store.put(
            "flow",
            state,
            {**flow, "step": step.key, "verifier": verifier},
            expires=time.time() + 15 * MINUTE,
        )
        return RedirectResponse(
            step.authorize_url(
                response_type="code",
                state=state,
                code_challenge=challenge.decode(),
                code_challenge_method="S256",
            ),
            status_code=303,
        )

    async def callback(self, request):
        state = request.query_params.get("state", "")
        flow = self.store.get("flow", state)
        if (
            flow is None
            or flow.get("step") != request.path_params["step"]
            or not self._same_browser(request, flow["browser"])
        ):
            return problem("This sign-in expired or was started in another browser.")
        self.store.delete("flow", state)
        step = self.steps[flow["step"]]
        code = request.query_params.get("code")
        if not code:
            log.info("%s: %s", step.label, request.query_params.get("error"))
            return problem(f"{step.label} didn't approve the sign-in.")
        try:
            return await self._complete(step, flow, code)
        except Rejected as error:
            log.warning("sign-in at %s failed: %s", step.label, error)
            if error.error == "mfa":
                return problem(
                    "Donetick's own two-factor is on for this account, so it can't"
                    " be connected. Authelia already asks for a second factor."
                )
            return problem(f"{step.label} didn't accept the sign-in.")
        except httpx2.HTTPError:
            log.exception("sign-in at %s failed", step.label)
            return problem(f"{step.label} or the user directory isn't responding.")

    async def _complete(self, step, flow, code):
        if step is self.authelia:
            user = await step.username(code, flow["verifier"])
            _, apps = await self.directory.lookup(user)
            if not apps:
                return problem("Your account isn't in any MCP group yet.")
            flow = {**flow, "user": user, "pending": [app.key for app in apps]}
        else:
            user = flow["user"]
            email, _ = await self.directory.lookup(user)
            link = await step.link(code, flow["verifier"])
            if not email or link["email"].lower() != email:
                await step.revoke(link)
                return problem(
                    f"{step.label} is signed in as someone else. Sign out there first."
                )
            await self.links.replace(step, user, link)
        if flow["pending"]:
            following, *pending = flow["pending"]
            return self._send_to(self.steps[following], {**flow, "pending": pending})
        return RedirectResponse(self.oauth.issue_code(flow, user), status_code=303)


class Tools:
    """The apps' tools under one roof, each named after its app."""

    def __init__(self, http, directory, links):
        self.http = http
        self.directory = directory
        self.links = links

    @contextlib.asynccontextmanager
    async def _connect(self, app, user):
        token = await self.links.token(app, user)
        async with (
            self.http.client(headers=bearer(token), timeout=60) as http,
            Client(streamable_http_client(app.mcp_url, http_client=http)) as client,
        ):
            yield client

    async def _tools_of(self, app, user):
        tools, cursor = [], None
        try:
            async with self._connect(app, user) as client:
                while True:
                    listed = await client.list_tools(cursor=cursor)
                    tools += listed.tools
                    cursor = listed.next_cursor
                    if not cursor:
                        break
        except NotLinked:
            return []
        except Exception:
            log.exception("could not list the %s tools", app.label)
            return []
        return [
            tool.model_copy(update={"name": f"{app.key}_{tool.name}"})
            for tool in tools
            if app.allows(tool.name)
        ]

    async def list(self, context, params):
        user = get_access_token().subject
        _, apps = await self.directory.lookup(user)
        listed = await asyncio.gather(*(self._tools_of(app, user) for app in apps))
        return ListToolsResult(tools=[tool for tools in listed for tool in tools])

    async def call(self, context, params):
        user = get_access_token().subject
        _, apps = await self.directory.lookup(user)
        key, _, tool = params.name.partition("_")
        app = next((app for app in apps if app.key == key), None)
        if app is None or not app.allows(tool):
            return failure(f"You don't have access to a tool named {params.name}.")
        try:
            async with self._connect(app, user) as client:
                return await client.call_tool(tool, params.arguments)
        except NotLinked:
            return failure(f"Reconnect this connector to sign in to {app.label}.")
        except Exception:
            log.exception("%s failed for %s", params.name, user)
            return failure(
                f"{app.label} didn't answer, so this may or may not have happened."
                " Check before trying again. If it keeps failing, reconnect this"
                " connector."
            )


def failure(message):
    return CallToolResult(
        content=[TextContent(type="text", text=message)], is_error=True
    )


class Gateway:
    def __init__(self, env, transport=None):
        public_url = env["PUBLIC_URL"]
        self.http = Http(transport)
        self.store = Store(env["DATABASE"], env["ENCRYPTION_KEY"])
        apps = [
            Donetick(
                self.http,
                url=env["DONETICK_URL"],
                auth_url=env["AUTHELIA_URL"],
                redirect_uri=f"{public_url}/oauth/donetick/callback",
            ),
            Outline(
                self.http,
                url=env["OUTLINE_URL"],
                client_id=env["OUTLINE_CLIENT_ID"],
                client_secret=env["OUTLINE_CLIENT_SECRET"],
                redirect_uri=f"{public_url}/oauth/outline/callback",
            ),
        ]
        self.apps = {app.key: app for app in apps}
        self.directory = Directory(
            self.http,
            url=env["LLDAP_URL"],
            username=env["LLDAP_USERNAME"],
            password=env["LLDAP_PASSWORD"],
            apps=apps,
        )
        self.links = Links(self.store)
        oauth = OAuth(self.store, self.directory, public_url)
        sign_in = SignIn(
            self.store,
            Authelia(
                self.http,
                url=env["AUTHELIA_URL"],
                client_id="mcp",
                client_secret=env["AUTHELIA_CLIENT_SECRET"],
                redirect_uri=f"{public_url}/oauth/authelia/callback",
            ),
            self.directory,
            self.links,
            oauth,
        )
        tools = Tools(self.http, self.directory, self.links)
        self.app = Server(
            "rucaslab", on_list_tools=tools.list, on_call_tool=tools.call
        ).streamable_http_app(
            stateless_http=True,
            json_response=True,
            # Every request needs a bearer token, which a rebound page can't have.
            transport_security=TransportSecuritySettings(
                enable_dns_rebinding_protection=False
            ),
            auth=AuthSettings(
                issuer_url=public_url,
                resource_server_url=oauth.resource,
                validate_token_resource=True,
                required_scopes=["mcp"],
                client_registration_options=ClientRegistrationOptions(
                    enabled=True, valid_scopes=SCOPES, default_scopes=SCOPES
                ),
                revocation_options=RevocationOptions(enabled=True),
            ),
            auth_server_provider=oauth,
            token_verifier=ProviderTokenVerifier(oauth),
            custom_starlette_routes=sign_in.routes(),
        )

    async def maintain(self):
        """Renew idle sign-ins and end the ones nobody may or does use."""
        self.store.purge()
        for link in self.store.values("link"):
            app, user = self.apps[link["app"]], link["user"]
            try:
                _, allowed = await self.directory.lookup(user)
                abandoned = (
                    time.time() - link["made"] > HOUR and not self.store.signed_in(user)
                )
                if app not in allowed or abandoned:
                    await self.links.remove(app, user)
                else:
                    await self.links.renew(app, user)
            except Exception:
                log.exception("could not maintain %s for %s", app.label, user)

    async def maintain_hourly(self):
        while True:
            await self.maintain()
            await asyncio.sleep(HOUR)


async def serve(env):
    gateway = Gateway(env)
    server = uvicorn.Server(
        uvicorn.Config(
            gateway.app,
            host="127.0.0.1",
            port=int(env["PORT"]),
            access_log=False,
            log_config=None,
        )
    )
    async with asyncio.TaskGroup() as tasks:
        maintenance = tasks.create_task(gateway.maintain_hourly())
        await server.serve()
        maintenance.cancel()


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(name)s %(message)s")
    logging.getLogger("httpx2").setLevel(logging.WARNING)
    asyncio.run(serve(os.environ))
