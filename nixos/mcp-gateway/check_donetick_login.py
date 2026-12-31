"""Check that a Donetick API token can be issued, renewed and revoked via Authelia.

The MCP gateway relies on this sequence for each user:

    Authelia code -> Donetick session -> scoped API token -> renewed session
    -> extended API token -> revoked API token

Run it on rucaslab, sign in at the printed address, and paste the address the
browser ends up on. That page fails to load, because nothing serves it yet. The
token it creates lasts an hour and is revoked before the script exits.
"""

import argparse
import datetime
import json
import secrets
import sys
import urllib.error
import urllib.parse
import urllib.request

REDIRECT_URI = "https://mcp.rucaslab.com/oauth/donetick/callback"
SCOPES = ["chores:read", "profile:read"]


class CheckFailed(Exception):
    pass


def request(base_url, method, path, body=None, headers=None):
    req = urllib.request.Request(
        base_url + path,
        method=method,
        data=None if body is None else json.dumps(body).encode(),
        headers={"Content-Type": "application/json", **(headers or {})},
    )
    try:
        with urllib.request.urlopen(req, timeout=15) as response:
            return response.status, json.load(response)
    except urllib.error.HTTPError as error:
        with error:
            return error.code, {}


def expect(step, actual_status, wanted_status=200):
    if actual_status != wanted_status:
        raise CheckFailed(f"{step}: HTTP {actual_status}, expected {wanted_status}")
    print(f"ok  {step}")


def authorize_url(auth_url, state):
    query = urllib.parse.urlencode(
        {
            "client_id": "donetick",
            "response_type": "code",
            "redirect_uri": REDIRECT_URI,
            "scope": "openid profile email groups",
            "state": state,
        }
    )
    return f"{auth_url}/api/oidc/authorization?{query}"


def code_from_callback(url, state):
    if url.split("?", 1)[0] != REDIRECT_URI:
        raise CheckFailed(f"that address does not start with {REDIRECT_URI}")
    query = dict(urllib.parse.parse_qsl(urllib.parse.urlsplit(url).query))
    if not secrets.compare_digest(query.get("state", "").encode(), state.encode()):
        raise CheckFailed("state does not match this run")
    if "code" not in query:
        raise CheckFailed(f"Authelia refused the login: {query.get('error')}")
    return query["code"]


def expiry(hours):
    when = datetime.datetime.now(datetime.UTC) + datetime.timedelta(hours=hours)
    return when.replace(microsecond=0)


def bearer(session):
    return {"Authorization": f"Bearer {session['access_token']}"}


def check(base_url, code):
    status, session = request(
        base_url,
        "POST",
        "/api/v1/auth/oauth2/callback",
        {"code": code, "redirect_uri": REDIRECT_URI},
    )
    expect("exchange the Authelia code for a Donetick session", status)
    if session.get("mfaRequired"):
        raise CheckFailed("this account uses Donetick's own two-factor")

    token_id = None
    try:
        status, created = request(
            base_url,
            "POST",
            "/api/v1/users/tokens",
            {
                "name": f"mcp-gateway check {secrets.token_hex(4)}",
                "scopes": SCOPES,
                "expiresAt": expiry(hours=1).isoformat(),
            },
            bearer(session),
        )
        expect("create a scoped API token", status)
        token_id = created["res"]["id"]
        token = {"secretkey": created["res"]["token"]}

        _, by_session = request(
            base_url, "GET", "/api/v1/users/profile", headers=bearer(session)
        )
        status, by_token = request(
            base_url, "GET", "/api/v1/users/profile", headers=token
        )
        expect("use the API token", status)
        if by_token["res"]["id"] != by_session["res"]["id"]:
            raise CheckFailed("the API token belongs to a different user")

        status, _ = request(base_url, "GET", "/api/v1/labels", headers=token)
        expect("refuse a scope the API token lacks", status, 403)

        status, renewed = request(
            base_url,
            "POST",
            "/api/v1/auth/refresh",
            {"refresh_token": session["refresh_token"]},
        )
        expect("renew the session without signing in", status)
        if renewed["refresh_token"] == session["refresh_token"]:
            raise CheckFailed("the refresh token was not replaced")
        session = renewed

        extended = expiry(hours=2)
        status, _ = request(
            base_url,
            "PUT",
            f"/api/v1/users/tokens/{token_id}",
            {"scopes": SCOPES, "expiresAt": extended.isoformat()},
            bearer(session),
        )
        expect("extend the API token", status)
        _, listed = request(
            base_url, "GET", "/api/v1/users/tokens", headers=bearer(session)
        )
        stored = next(t for t in listed["res"] if t["id"] == token_id)
        if datetime.datetime.fromisoformat(stored["expiresAt"]) != extended:
            raise CheckFailed("Donetick did not store the new expiry")

        status, _ = request(
            base_url,
            "DELETE",
            f"/api/v1/users/tokens/{token_id}",
            headers=bearer(session),
        )
        expect("revoke the API token", status)
        token_id = None
        status, _ = request(base_url, "GET", "/api/v1/users/profile", headers=token)
        expect("refuse the revoked API token", status, 401)
    finally:
        if token_id is not None:
            status, _ = request(
                base_url,
                "DELETE",
                f"/api/v1/users/tokens/{token_id}",
                headers=bearer(session),
            )
            if status != 200:
                print(
                    f"Could not revoke API token {token_id}; delete it in Donetick",
                    file=sys.stderr,
                )
        request(
            base_url,
            "POST",
            "/api/v1/auth/logout",
            {"refresh_token": session["refresh_token"]},
        )


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--donetick-url", default="http://localhost:2021")
    parser.add_argument("--auth-url", default="https://auth.rucaslab.com")
    args = parser.parse_args()

    state = secrets.token_urlsafe(24)
    print(f"Sign in here:\n\n{authorize_url(args.auth_url, state)}\n")
    print("Then paste the address the browser ends up on within a minute.")
    try:
        check(args.donetick_url, code_from_callback(input("> ").strip(), state))
    except CheckFailed as error:
        sys.exit(f"FAILED  {error}")
    print("\nAll steps passed; the test token is revoked.")


if __name__ == "__main__":
    main()
