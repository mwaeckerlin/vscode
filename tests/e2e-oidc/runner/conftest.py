"""Shared fixtures of the OIDC e2e suite.

The browser reaches the editor through the reverse proxy as http://code and
Authentik by its service name, so the issuer the oauth2-proxy discovers is the
one the browser signs in at.
"""
import os
import re
import time
import urllib.error
import urllib.request

import pytest
from playwright.sync_api import Page, expect

AUTHENTIK = "http://authentik:9000"
ISSUER = f"{AUTHENTIK}/application/o/vscode/"
CODE = "http://code"

USER_PASSWORD = os.environ["VS_USER_PASSWORD"]

# Authentik migrates its database at the first start and the worker applies the
# blueprint after it; the oauth2-proxy starts once the provider exists.
STARTUP_BOUND = 900


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


def _status(url: str) -> int:
    opener = urllib.request.build_opener(NoRedirect)
    # every answer is closed: Python 3.15 reports an answer or HTTPError left open as an unraisable ResourceWarning
    try:
        with opener.open(urllib.request.Request(url), timeout=10) as answer:
            return answer.status
    except urllib.error.HTTPError as error:
        with error:
            return error.code


def _wait(url: str, accept, deadline: float) -> None:
    last = None
    while time.time() < deadline:
        try:
            status = _status(url)
            if accept(status):
                return
            last = f"status {status}"
        except OSError as error:
            last = error
        time.sleep(2)
    raise TimeoutError(f"{url} not ready within {STARTUP_BOUND}s: {last}")


@pytest.fixture(scope="session", autouse=True)
def stack_ready():
    deadline = time.time() + STARTUP_BOUND
    _wait(f"{ISSUER}.well-known/openid-configuration", lambda s: s == 200, deadline)
    _wait("http://oauth2-proxy:4180/ping", lambda s: s == 200, deadline)
    _wait(f"{CODE}/", lambda s: s == 302, deadline)


@pytest.fixture(autouse=True)
def page_timeout(page: Page):
    # an Authentik page renders its flow with several API calls
    page.set_default_timeout(60_000)
    expect.set_options(timeout=60_000)
    yield


AT_AUTHENTIK = re.compile("^" + re.escape(AUTHENTIK) + "/")
AT_CODE = re.compile("^" + re.escape(CODE) + "/")


def sign_in(page: Page, url: str, username: str) -> None:
    """Open url, sign in at Authentik as username and wait until the editor host is back."""
    page.goto(url)
    expect(page).to_have_url(AT_AUTHENTIK)
    uid = page.locator('input[name="uidField"]')
    uid.fill(username)
    uid.press("Enter")
    password = page.locator('ak-stage-password input[type="password"]')
    password.fill(USER_PASSWORD)
    password.press("Enter")
    page.wait_for_url(AT_CODE)
