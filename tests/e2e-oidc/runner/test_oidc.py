"""Sign-in at Authentik through mwaeckerlin/reverse-proxy with OIDC_AUTH, in
front of mwaeckerlin/vscode with AUTH=none.

The reverse proxy admits the members of the group developers; developer is
one of them, outsider is not. The test-runner shares no network with vscode,
as the README requires for AUTH=none.
"""
import os
import socket
import urllib.error
import urllib.request

from playwright.sync_api import Browser, Page, expect

from conftest import CODE, sign_in

WORKSPACE = f"{CODE}/?folder=/code"
# the editor, the health check and a static file of code-server
PATHS = ("/", "/healthz", "/_static/src/browser/media/favicon.ico")
# the picture of the editor for the README; tests/run-oidc-e2e.sh copies it out
SCREENSHOT = "/tmp/screenshots/vscode-editor.png"


def upgrade_status(path: str) -> int:
    """The status the reverse proxy answers to a WebSocket upgrade without a session."""
    with socket.create_connection(("code", 80), timeout=30) as connection:
        connection.sendall((f"GET {path} HTTP/1.1\r\nHost: code\r\nOrigin: http://code\r\n"
                            "Upgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 13\r\n"
                            "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n").encode())
        status_line = connection.makefile("rb").readline().decode()
    return int(status_line.split()[1])


def test_only_signed_in_members_reach_the_editor(page: Page, browser: Browser):
    # without a session: the sign-in of the identity provider, on every path
    for path in PATHS:
        response = page.request.get(f"{CODE}{path}", max_redirects=0)
        assert response.status == 302, f"{path}: {response.status}"
        assert response.headers["location"].startswith(
            "http://authentik:9000/application/o/authorize/"), path
    # and no WebSocket to code-server
    status = upgrade_status("/?type=management")
    assert status in (302, 401, 403), f"WebSocket upgrade without a session: {status}"

    # signed in, but not a member of developers: 403 and no editor
    context = browser.new_context()
    outsider = context.new_page()
    sign_in(outsider, f"{CODE}/", "outsider")
    for path in PATHS:
        assert outsider.request.get(f"{CODE}{path}", max_redirects=0).status == 403, path
    expect(outsider.locator(".monaco-workbench")).to_have_count(0)
    context.close()

    # the port of the editor is reachable through the reverse proxy alone
    try:
        with urllib.request.urlopen("http://vscode:8080/", timeout=10):
            reached = True
    except urllib.error.HTTPError as error:
        error.close()
        reached = True
    except OSError:
        reached = False
    assert not reached, "the test-runner reached vscode:8080 without the reverse proxy"

    # a member: the editor without its login, connected to code-server, at a
    # desktop size
    page.set_viewport_size({"width": 1280, "height": 800})
    frames = []
    with page.expect_websocket(lambda socket: socket.url.startswith("ws://code/")) as opened:
        page.on("websocket", lambda socket: socket.url.startswith("ws://code/") and socket.on(
            "framereceived", lambda payload: frames.append(socket.url)))
        sign_in(page, WORKSPACE, "developer")
    if not frames:
        opened.value.wait_for_event("framereceived")
    expect(page.locator(".monaco-workbench")).to_be_visible()
    assert "/login" not in page.url
    expect(page.locator('input[type="password"]')).to_have_count(0)
    # the explorer lists /code, which code-server reads over that connection
    expect(page.get_by_role("treeitem", name=".profile")).to_be_visible()
    # the signed-in editor as the README shows it, once, from Chromium
    if browser.browser_type.name == "chromium":
        # code-server warns once that the test stack serves plain http; the
        # picture shows the editor after the user closed that notice
        understood = page.get_by_role("button", name="I understand")
        understood.wait_for(state="visible", timeout=30_000)
        understood.click()
        expect(understood).to_have_count(0)
        os.makedirs(os.path.dirname(SCREENSHOT), exist_ok=True)
        page.screenshot(path=SCREENSHOT)
