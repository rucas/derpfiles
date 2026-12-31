"""Run with: python3 -m unittest discover nixos/mcp-gateway"""

import contextlib
import io
import unittest
from unittest import mock

import check_donetick_login as login


class FakeDonetick:
    """Answers like Donetick 0.1.91, for the routes the check uses."""

    def __init__(self, broken_route=None):
        self.broken_route = broken_route
        self.api_token = None
        self.session = 0
        self.logged_out = None

    def new_session(self):
        self.session += 1
        return {
            "access_token": f"access-{self.session}",
            "refresh_token": f"refresh-{self.session}",
        }

    def request(self, _base_url, method, path, body=None, headers=None):
        headers = headers or {}
        route = f"{method} {path}"
        if route == self.broken_route:
            return 500, {}
        if route == "POST /api/v1/auth/oauth2/callback":
            return 200, self.new_session()
        if route == "POST /api/v1/auth/refresh":
            if body["refresh_token"] != f"refresh-{self.session}":
                return 401, {}
            return 200, self.new_session()
        if route == "POST /api/v1/auth/logout":
            self.logged_out = body["refresh_token"]
            return 200, {}
        if "secretkey" in headers:
            if self.api_token is None:
                return 401, {}
            if path == "/api/v1/users/profile":
                return 200, {"res": {"id": 7}}
            return 403, {}
        if headers.get("Authorization") != f"Bearer access-{self.session}":
            return 401, {}
        if route == "GET /api/v1/users/profile":
            return 200, {"res": {"id": 7}}
        if route == "POST /api/v1/users/tokens":
            self.api_token = {"id": 3, "token": "dt_x", "expiresAt": body["expiresAt"]}
            return 200, {"res": self.api_token}
        if route == "GET /api/v1/users/tokens":
            return 200, {"res": [self.api_token]}
        if route == "PUT /api/v1/users/tokens/3":
            self.api_token["expiresAt"] = body["expiresAt"]
            return 200, {}
        if route == "DELETE /api/v1/users/tokens/3":
            self.api_token = None
            return 200, {}
        return 404, {}


def run(fake):
    with (
        mock.patch.object(login, "request", fake.request),
        contextlib.redirect_stdout(io.StringIO()),
    ):
        login.check("http://donetick", "code")


class CheckTest(unittest.TestCase):
    def test_passes_and_leaves_nothing_behind(self):
        fake = FakeDonetick()
        run(fake)
        self.assertIsNone(fake.api_token)
        self.assertEqual(fake.logged_out, "refresh-2")

    def test_revokes_the_token_when_a_later_step_fails(self):
        for route in ("POST /api/v1/auth/refresh", "PUT /api/v1/users/tokens/3"):
            with self.subTest(route):
                fake = FakeDonetick(broken_route=route)
                with self.assertRaises(login.CheckFailed):
                    run(fake)
                self.assertIsNone(fake.api_token)
                self.assertIsNotNone(fake.logged_out)

    def test_callback_address_must_match_this_run(self):
        good = f"{login.REDIRECT_URI}?code=abc&state=s1"
        self.assertEqual(login.code_from_callback(good, "s1"), "abc")
        for url, state in (
            (good, "other"),
            (good.replace("mcp.", "evil."), "s1"),
            (f"{login.REDIRECT_URI}?error=access_denied&state=s1", "s1"),
        ):
            with self.subTest(url), self.assertRaises(login.CheckFailed):
                login.code_from_callback(url, state)


if __name__ == "__main__":
    unittest.main()
