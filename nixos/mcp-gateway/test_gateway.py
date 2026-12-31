import asyncio
import base64
import contextlib
import contextvars
import hashlib
import json
import logging
import pathlib
import tempfile
import time
import unittest
from unittest import mock
from urllib.parse import parse_qs, parse_qsl, urlencode, urlsplit

import httpx2
from cryptography.fernet import Fernet
from mcp.client import Client
from mcp.client.streamable_http import streamable_http_client
from mcp.server.lowlevel import Server
from mcp_types import CallToolResult, ListToolsResult, TextContent, Tool

import gateway
from gateway import DAY, HOUR, MINUTE

PUBLIC = "https://mcp.test"
CLAUDE = "https://claude.ai/api/mcp/auth_callback"
VERIFIER = "v" * 64
CHALLENGE = (
    base64.urlsafe_b64encode(hashlib.sha256(VERIFIER.encode()).digest())
    .rstrip(b"=")
    .decode()
)

caller = contextvars.ContextVar("caller")


def upstream(name, tools):
    async def list_tools(context, params):
        return ListToolsResult(
            tools=[Tool(name=t, input_schema={"type": "object"}) for t in tools]
        )

    async def call_tool(context, params):
        text = f"{name} {params.name} as {caller.get()}"
        return CallToolResult(content=[TextContent(type="text", text=text)])

    return Server(
        name, on_list_tools=list_tools, on_call_tool=call_tool
    ).streamable_http_app(stateless_http=True, json_response=True, host=name)


class Homelab(httpx2.AsyncBaseTransport):
    """Fake Authelia, LLDAP, Donetick and Outline behind one transport."""

    def __init__(self):
        self.groups = {
            "ann": ["mcp-outline", "mcp-donetick", "donetick"],
            "bob": ["mcp-outline", "mcp-donetick", "donetick-admin"],
        }
        self.down = set()
        self.refusing = set()
        self.tokens = {}
        self.refresh = {}
        self.renewals = 0
        self.serial = 0
        self.mcp = {
            "donetick.test": upstream("donetick", ["list_chores", "delete_chore"]),
            "outline.test": upstream("outline", ["list_documents"]),
        }

    def mint(self, site, user):
        self.serial += 1
        access, refresh = f"{site}-access-{self.serial}", f"{site}-refresh-{self.serial}"
        self.tokens[access] = user
        self.refresh[refresh] = user
        return access, refresh

    async def handle_async_request(self, request):
        body = await request.aread()
        host, path = request.url.host, request.url.path
        if host in self.down:
            raise httpx2.ConnectError("down", request=request)
        token = request.headers.get("authorization", "").removeprefix("Bearer ")
        if path == "/mcp":
            if token not in self.tokens:
                return httpx2.Response(401, request=request)
            caller.set(self.tokens[token])
            return await httpx2.ASGITransport(self.mcp[host]).handle_async_request(
                request
            )
        if body[:1] == b"{":
            data = json.loads(body)
        else:
            data = dict(parse_qsl(body.decode()))
        status, answer, *cookie = await getattr(self, host.split(".")[0])(
            request, path, data, token
        )
        headers = {"set-cookie": cookie[0]} if cookie else {}
        return httpx2.Response(status, json=answer, headers=headers, request=request)

    async def auth(self, request, path, data, token):
        if path.endswith("/token"):
            assert data["client_secret"] == "authelia-secret" and data["code_verifier"]
            return 200, {"access_token": data["code"]}
        return 200, {"preferred_username": token.removeprefix("code-")}

    async def lldap(self, request, path, data, token):
        if path == "/auth/simple/login":
            return 200, {"token": "lldap-token"}
        people = [
            {
                "id": user,
                "email": f"{user}@test",
                "groups": [{"displayName": group} for group in groups],
            }
            for user, groups in self.groups.items()
        ]
        return 200, {"data": {"users": people}}

    async def outline(self, request, path, data, token):
        if path == "/api/auth.info":
            return 200, {"data": {"user": {"email": f"{self.tokens[token]}@test"}}}
        if path == "/oauth/revoke":
            self.refresh.pop(data["token"], None)
            return 200, {"success": True}
        assert data["client_secret"] == "outline-secret"
        if data["grant_type"] == "refresh_token":
            user = self.refresh.pop(data["refresh_token"], None)
            await asyncio.sleep(0.01)
            if user is None or "outline.test" in self.refusing:
                return 400, {"error": "invalid_grant"}
            self.renewals += 1
        else:
            assert data["code_verifier"]
            user = data["code"].removeprefix("code-")
        access, refresh = self.mint("outline", user)
        return 200, {
            "access_token": access,
            "refresh_token": refresh,
            "expires_in": HOUR,
        }

    async def donetick(self, request, path, data, token):
        if path.endswith("/oauth2/callback"):
            user = data["code"].removeprefix("code-")
        elif path.endswith("/auth/refresh"):
            # As in Donetick, the cookie wins over the body.
            cookie = request.headers.get("cookie", "").removeprefix("refresh_token=")
            user = self.refresh.pop(cookie or data["refresh_token"], None)
            if user is None:
                return 401, {"error": "invalid"}
            self.renewals += 1
        elif path.endswith("/users/profile"):
            return 200, {"res": {"email": f"{self.tokens[token]}@test"}}
        elif path.endswith("/users/tokens"):
            self.tokens[f"dt_{token}"] = self.tokens[token]
            return 200, {"res": {"id": f"dt_{token}", "token": f"dt_{token}"}}
        elif request.method == "DELETE":
            self.tokens.pop(path.rsplit("/", 1)[1], None)
            return 200, {}
        elif path.endswith("/auth/logout"):
            self.refresh.pop(data["refresh_token"], None)
            return 200, {}
        else:
            owner = self.tokens.get(path.rsplit("/", 1)[1])
            return (200, {}) if owner == self.tokens[token] else (400, {})
        access, refresh = self.mint("donetick", user)
        session = {"access_token": access, "refresh_token": refresh}
        return 200, session, f"refresh_token={refresh}; Path=/"


class GatewayTest(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        logging.disable(logging.CRITICAL)
        self.addCleanup(logging.disable, logging.NOTSET)
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.database = pathlib.Path(directory.name, "gateway.db")
        self.offset = 0
        clock = time.time
        patch = mock.patch("time.time", lambda: clock() + self.offset)
        patch.start()
        self.addCleanup(patch.stop)

    @contextlib.asynccontextmanager
    async def running(self):
        self.lab = Homelab()
        self.gateway = gateway.Gateway(
            {
                "PUBLIC_URL": PUBLIC,
                "DATABASE": str(self.database),
                "ENCRYPTION_KEY": Fernet.generate_key().decode(),
                "AUTHELIA_URL": "https://auth.test",
                "AUTHELIA_CLIENT_SECRET": "authelia-secret",
                "LLDAP_URL": "http://lldap.test",
                "LLDAP_USERNAME": "gateway",
                "LLDAP_PASSWORD": "lldap-secret",
                "DONETICK_URL": "http://donetick.test",
                "OUTLINE_URL": "https://outline.test",
                "OUTLINE_CLIENT_ID": "outline-client",
                "OUTLINE_CLIENT_SECRET": "outline-secret",
            },
            transport=self.lab,
        )
        self.addCleanup(self.gateway.store.db.close)
        async with contextlib.AsyncExitStack() as stack:
            for app in (self.gateway.app, *self.lab.mcp.values()):
                await stack.enter_async_context(app.router.lifespan_context(app))
            yield

    def browser(self, **options):
        return httpx2.AsyncClient(
            transport=httpx2.ASGITransport(self.gateway.app),
            base_url=PUBLIC,
            **options,
        )

    async def register(self, redirect_uri=CLAUDE):
        async with self.browser() as http:
            return await http.post(
                "/register",
                json={
                    "redirect_uris": [redirect_uri],
                    "token_endpoint_auth_method": "none",
                },
            )

    async def start(self, http, client_id):
        query = {
            "client_id": client_id,
            "redirect_uri": CLAUDE,
            "response_type": "code",
            "code_challenge": CHALLENGE,
            "code_challenge_method": "S256",
            "state": "claude-state",
            "scope": "mcp offline_access",
            "resource": f"{PUBLIC}/mcp",
        }
        response = await http.get(f"/authorize?{urlencode(query)}")
        flow = parse_qs(urlsplit(response.headers["location"]).query)["flow"][0]
        page = await http.get(f"/oauth/start?flow={flow}")
        self.assertIn("Claude wants to connect", page.text)
        form = {"flow": flow, "browser": http.cookies[gateway.COOKIE]}
        return await http.post("/oauth/start", data=form)

    async def follow(self, http, response, users):
        """Approve every sign-in page until the browser is back at the client."""
        while response.status_code == 303:
            url = urlsplit(response.headers["location"])
            query = dict(parse_qsl(url.query))
            if url.hostname == "claude.ai":
                return query
            user = users.get(url.hostname, users["auth.test"])
            callback = urlsplit(query["redirect_uri"]).path
            answer = {"code": f"code-{user}", "state": query["state"]}
            response = await http.get(f"{callback}?{urlencode(answer)}")
        return response

    async def connect(self, user):
        client_id = (await self.register()).json()["client_id"]
        async with self.browser() as http:
            response = await self.start(http, client_id)
            query = await self.follow(http, response, {"auth.test": user})
        self.assertEqual(query["state"], "claude-state")
        grant = {
            "grant_type": "authorization_code",
            "client_id": client_id,
            "code": query["code"],
            "code_verifier": VERIFIER,
            "redirect_uri": CLAUDE,
        }
        tokens = await self.token(grant)
        self.assertEqual((await self.token(grant)).status_code, 400)
        return client_id, tokens.json()

    async def token(self, grant):
        async with self.browser() as http:
            return await http.post("/token", data=grant)

    @contextlib.asynccontextmanager
    async def mcp(self, tokens):
        headers = {"Authorization": f"Bearer {tokens['access_token']}"}
        async with (
            self.browser(headers=headers) as http,
            Client(
                streamable_http_client(f"{PUBLIC}/mcp", http_client=http)
            ) as client,
        ):
            yield client

    async def tools(self, tokens):
        async with self.mcp(tokens) as client:
            return [tool.name for tool in (await client.list_tools()).tools]

    async def call(self, tokens, name):
        async with self.mcp(tokens) as client:
            result = await client.call_tool(name, {})
        return result.content[0].text

    async def status(self, tokens):
        async with self.browser() as http:
            response = await http.post(
                "/mcp",
                json={"jsonrpc": "2.0", "id": 1, "method": "ping"},
                headers={
                    "Authorization": f"Bearer {tokens['access_token']}",
                    "Accept": "application/json, text/event-stream",
                },
            )
        return response.status_code

    async def test_each_person_acts_as_themselves(self):
        async with self.running():
            _, ann = await self.connect("ann")
            _, bob = await self.connect("bob")
            self.assertEqual(
                await self.tools(ann),
                ["donetick_list_chores", "outline_list_documents"],
            )
            for tokens, user in ((ann, "ann"), (bob, "bob")):
                self.assertEqual(
                    await self.call(tokens, "donetick_list_chores"),
                    f"donetick list_chores as {user}",
                )
                self.assertEqual(
                    await self.call(tokens, "outline_list_documents"),
                    f"outline list_documents as {user}",
                )

    async def test_renewals_never_mix_people_up(self):
        async with self.running():
            people = {user: (await self.connect(user))[1] for user in ("ann", "bob")}
            self.offset = DAY + MINUTE
            await self.gateway.maintain()
            self.assertEqual(self.lab.renewals, 4)
            for user in people:
                link = self.gateway.store.get("link", f"donetick:{user}")
                self.assertEqual(self.lab.tokens[link["session"]], user)
                self.assertEqual(self.lab.refresh[link["refresh"]], user)
                self.assertGreater(link["expires"], time.time() + 6 * DAY)

    async def test_deleting_chores_is_refused(self):
        async with self.running():
            _, ann = await self.connect("ann")
            self.assertIn("don't have access", await self.call(ann, "donetick_delete_chore"))

    async def test_groups_decide_which_apps_are_offered(self):
        async with self.running():
            self.lab.groups["ann"] = ["mcp-outline", "mcp-donetick"]
            _, ann = await self.connect("ann")
            self.assertEqual(await self.tools(ann), ["outline_list_documents"])

    async def test_leaving_a_group_ends_access_and_revokes_the_sign_in(self):
        async with self.running():
            _, ann = await self.connect("ann")
            link = self.gateway.store.get("link", "donetick:ann")
            self.lab.groups["ann"] = ["mcp-outline"]
            self.offset = 2 * MINUTE
            self.assertEqual(await self.tools(ann), ["outline_list_documents"])
            self.assertIn("don't have access", await self.call(ann, "donetick_list_chores"))
            await self.gateway.maintain()
            self.assertNotIn(link["token"], self.lab.tokens)
            self.assertNotIn(link["refresh"], self.lab.refresh)
            self.assertIsNone(self.gateway.store.get("link", "donetick:ann"))

    async def test_nothing_works_while_the_directory_is_down(self):
        async with self.running():
            client_id, ann = await self.connect("ann")
            self.offset = 2 * MINUTE
            self.lab.down.add("lldap.test")
            with self.assertRaises(Exception):
                await self.tools(ann)
            await self.gateway.maintain()
            self.assertIsNotNone(self.gateway.store.get("link", "donetick:ann"))
            self.lab.down.clear()
            self.assertEqual(len(await self.tools(ann)), 2)

    async def test_one_app_being_down_leaves_the_other(self):
        async with self.running():
            _, ann = await self.connect("ann")
            self.lab.down.add("donetick.test")
            self.assertEqual(await self.tools(ann), ["outline_list_documents"])
            self.assertIn("didn't answer", await self.call(ann, "donetick_list_chores"))

    async def test_an_expired_token_is_renewed_once_and_survives_cancellation(self):
        async with self.running():
            await self.connect("ann")
            outline = self.gateway.apps["outline"]
            self.offset = HOUR
            first = asyncio.create_task(self.gateway.links.token(outline, "ann"))
            await asyncio.sleep(0.005)
            first.cancel()
            tokens = await asyncio.gather(
                *(self.gateway.links.token(outline, "ann") for _ in range(5))
            )
            self.assertEqual(len(set(tokens)), 1)
            self.assertEqual(self.lab.renewals, 1)
            link = self.gateway.store.get("link", "outline:ann")
            self.assertIn(link["refresh"], self.lab.refresh)

    async def test_losing_an_app_sign_in_asks_to_reconnect(self):
        async with self.running():
            client_id, ann = await self.connect("ann")
            self.offset = HOUR - 30
            self.lab.refusing.add("outline.test")
            self.assertEqual(await self.status(ann), 200)
            link = self.gateway.store.get("link", "outline:ann")
            self.gateway.store.put("link", "outline:ann", {**link, "expires": 0})
            self.assertIn("Reconnect", await self.call(ann, "outline_list_documents"))
            self.assertEqual(await self.status(ann), 401)

    async def test_an_app_signed_in_as_someone_else_is_refused(self):
        async with self.running():
            client_id = (await self.register()).json()["client_id"]
            async with self.browser() as http:
                response = await self.follow(
                    http,
                    await self.start(http, client_id),
                    {"auth.test": "ann", "outline.test": "bob"},
                )
            self.assertEqual(response.status_code, 400)
            self.assertIn("someone else", response.text)
            self.assertIsNone(self.gateway.store.get("link", "outline:ann"))

    async def test_a_sign_in_cannot_move_to_another_browser(self):
        async with self.running():
            client_id = (await self.register()).json()["client_id"]
            async with self.browser() as attacker, self.browser() as victim:
                response = await self.start(attacker, client_id)
                await self.start(victim, client_id)
                query = parse_qs(urlsplit(response.headers["location"]).query)
                callback = f"/oauth/authelia/callback?code=code-ann&state={query['state'][0]}"
                self.assertEqual((await victim.get(callback)).status_code, 400)
                self.assertEqual((await attacker.get(callback)).status_code, 303)
                self.assertEqual((await attacker.get(callback)).status_code, 400)

    async def test_only_known_clients_may_register(self):
        async with self.running():
            for allowed in (
                CLAUDE,
                "https://chatgpt.com/connector/oauth/abc_123",
                "http://localhost:3118/callback",
            ):
                self.assertEqual((await self.register(allowed)).status_code, 201)
            for refused in (
                "https://evil.test/api/mcp/auth_callback",
                "https://claude.ai.evil.test/api/mcp/auth_callback",
                "https://claude.ai/api/mcp/auth_callback?next=evil",
                "http://localhost@evil.test/callback",
                "https://chatgpt.com/connector/oauth/../../evil",
            ):
                response = await self.register(refused)
                self.assertEqual(response.status_code, 400, refused)

    async def test_client_tokens_rotate_expire_and_revoke(self):
        async with self.running():
            client_id, ann = await self.connect("ann")

            def grant(tokens):
                return {
                    "grant_type": "refresh_token",
                    "client_id": client_id,
                    "refresh_token": tokens["refresh_token"],
                }

            self.offset = HOUR + MINUTE
            self.assertEqual(await self.status(ann), 401)
            renewed = (await self.token(grant(ann))).json()
            self.assertEqual(await self.status(renewed), 200)
            self.offset += 2 * MINUTE
            self.assertEqual((await self.token(grant(ann))).status_code, 400)
            async with self.browser() as http:
                await http.post(
                    "/revoke",
                    data={
                        "client_id": client_id,
                        # The SDK wants this field even from clients without one.
                        "client_secret": "",
                        "token": renewed["access_token"],
                    },
                )
            self.assertEqual(await self.status(renewed), 401)
            self.assertEqual((await self.token(grant(renewed))).status_code, 400)
            await self.gateway.maintain()
            self.assertIsNone(self.gateway.store.get("link", "outline:ann"))
            self.assertEqual(self.lab.refresh, {})

    async def test_the_database_holds_no_readable_secret(self):
        async with self.running():
            _, ann = await self.connect("ann")
            link = self.gateway.store.get("link", "outline:ann")
            stored = self.database.read_bytes()
            for secret in (*ann.values(), link["token"], link["refresh"]):
                if isinstance(secret, str) and len(secret) > 10:
                    self.assertNotIn(secret.encode(), stored)

    async def test_discovery_matches_what_clients_require(self):
        async with self.running(), self.browser() as http:
            refused = await http.post("/mcp", json={})
            self.assertEqual(refused.status_code, 401)
            metadata = f"{PUBLIC}/.well-known/oauth-protected-resource/mcp"
            self.assertIn(metadata, refused.headers["www-authenticate"])
            resource = (await http.get(metadata)).json()
            self.assertEqual(resource["resource"], f"{PUBLIC}/mcp")
            self.assertEqual(resource["authorization_servers"], [PUBLIC])
            server = await http.get("/.well-known/oauth-authorization-server")
            self.assertEqual(server.json()["code_challenge_methods_supported"], ["S256"])
            self.assertIn("offline_access", server.json()["scopes_supported"])


if __name__ == "__main__":
    unittest.main()
