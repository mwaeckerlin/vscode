"""E2E tests for mwaeckerlin/vscode, run inside the compose network.

Logs in to code-server with the right and a wrong password, for the plain
and the hashed variant, and opens the editor without a login with AUTH=none.
Only the Python standard library is used.
"""
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

results = []


def check(name, condition, detail=''):
    results.append(condition)
    print(f"  {'PASS' if condition else 'FAIL'}  {name}" + ('' if condition else f': {detail}'))


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


opener = urllib.request.build_opener(NoRedirect)


def call(url, password=None, cookie=None):
    data = urllib.parse.urlencode({'password': password}).encode() if password is not None else None
    request = urllib.request.Request(url, data=data)
    if cookie:
        request.add_header('Cookie', cookie)
    try:
        with opener.open(request, timeout=20) as response:
            return response.status, response.headers, response.read().decode(errors='replace')
    except urllib.error.HTTPError as error:
        # closed, since Python 3.15 reports an HTTPError left open as a ResourceWarning
        with error:
            return error.code, error.headers, error.read().decode(errors='replace')


def wait_for(base, path='/login'):
    for _ in range(180):
        try:
            if call(base + path)[0] == 200:
                return True
        except OSError:
            pass
        time.sleep(1)
    return False


# groups to run: password, open; without an argument both
SELECTED = sys.argv[1:] or ['password', 'open']

for name, base, password in (('plain', 'http://vscode:8080', 'e2e-password'),
                             ('hashed', 'http://vscode-hashed:8080', 'e2e-hashed')) if 'password' in SELECTED else ():
    if not wait_for(base):
        raise SystemExit(f'{base} did not answer')
    status, _, body = call(base + '/login')
    check(f'{name}_login_page', status == 200 and 'code-server' in body.lower(), (status, body[:200]))
    status, headers, _ = call(base + '/', None)
    check(f'{name}_editor_needs_login', status in (302, 303) and 'login' in (headers.get('Location') or ''),
          (status, headers.get('Location')))
    status, headers, body = call(base + '/login', 'wrong-password')
    check(f'{name}_wrong_password_refused', not (headers.get('Set-Cookie') or '').startswith('code-server-session'),
          (status, headers.get('Set-Cookie')))
    status, headers, _ = call(base + '/login', password)
    check(f'{name}_right_password_logs_in', status in (302, 303) and 'code-server-session' in (headers.get('Set-Cookie') or ''),
          (status, headers.get('Set-Cookie')))
    # the session cookie opens the workbench page: code-server, its native
    # modules (argon2 checks the hashed password) and its Node.js work together
    cookie = (headers.get('Set-Cookie') or '').split(';')[0]
    status, _, body = call(base + '/', None, cookie)
    check(f'{name}_workbench_after_login', status == 200 and 'vscode-workbench-web-configuration' in body,
          (status, body[:200]))

# AUTH=none: the editor itself answers, without a login and without a session
OPEN = 'http://vscode-open:8080'
if 'open' in SELECTED:
    check('open_answers', wait_for(OPEN, '/'), f'{OPEN} did not answer')
    status, headers, body = call(OPEN + '/')
    check('open_editor_without_login', status == 200 and 'vscode-workbench-web-configuration' in body,
          (status, headers.get('Location'), body[:200]))

print(f"\n==> E2E results: {results.count(True)} passed, {results.count(False)} failed")
sys.exit(0 if results and all(results) else 1)
