# Tests

Register of all tests, sorted by the [FEATURES.md](FEATURES.md) number each test covers. `npm test` runs everything; the guard `tests/docs-contract.sh` fails when a feature has no test entry here or a test carries a skip marker.

## E2E (`tests/run-e2e.sh`, client `tests/e2e/test_login.py`)

`npm run test:e2e -- auth` runs only the group `auth` (the `refuses_` cases of `AUTH` and `PORT`, empty_auth_is_password and the `open_` cases); the groups are `password`, `auth` and `docker`, and without a group every case runs.

- **F1** plain_login_page, hashed_login_page — code-server answers on port 8080.
- **F1** refuses_port_with_arguments — `PORT=8080 --auth none` stops the container with the message that names the value, so no value adds arguments to code-server.
- **F2** plain_editor_needs_login, plain_wrong_password_refused, plain_right_password_logs_in, and the same three for `hashed` — the editor needs the login, a wrong password gets no session, the right one does, with `PASSWORD` and with `HASHED_PASSWORD`.
- **F3** refuses_to_start_without_password — without a password the container ends with its message (regression: the repository carried a `.env` with a published password that every default installation used).
- **F4** docker_daemon_inside — `docker info` answers inside the running container.
- **F5** plain_login_page — the editor writes its configuration into `/code` and starts, which it cannot without write access.
- **F8** refuses_to_start_without_password — without `AUTH` the password login and its refusal without a password stay as they were.
- **F8** refuses_unknown_auth — `AUTH=passwort` stops the container with the message that names the value and the two allowed ones.
- **F8** refuses_auth_upper_case, refuses_auth_capitalised — `AUTH=NONE` and `AUTH=None` are refused as unknown values; only the lower case `none` opens the editor without a password.
- **F8** empty_auth_is_password — an empty `AUTH` is the password login, and without a password the container refuses to start with its message.
- **F8** open_answers, open_editor_without_login — with `AUTH=none` and no password the container starts, and code-server answers `/` with the editor itself instead of a redirect to its login.
- **F8** open_warns_in_the_log — with `AUTH=none` the start log carries the warning that the port must be reachable through the reverse proxy alone.

## E2E with OIDC (`tests/run-oidc-e2e.sh`, client `tests/e2e-oidc/runner/test_oidc.py`)

- **F8** test_only_signed_in_members_reach_the_editor, in Chromium and Firefox — through `mwaeckerlin/reverse-proxy` with `OIDC_AUTH` and an oauth2-proxy: a request without a session to `/`, `/healthz` or a static file of code-server is sent to the Authentik sign-in, and a WebSocket upgrade without a session gets 302, 401 or 403, never 101; the signed-in `outsider`, outside the group `developers`, gets 403 on the same paths and no workbench; the test-runner cannot reach `vscode:8080` without the reverse proxy; the signed-in `developer` is back on the editor, the workbench is shown with no password field, its WebSocket to code-server receives data through the proxy, and the explorer lists `.profile` of `/code`.

## Compose contract (`tests/compose-contract.py`)

- **F1** compose_port_on_loopback, compose_port_from_environment — `docker compose config` of `docker-compose.yaml`, without a local `.env`, publishes container port 8080 on `127.0.0.1:8080`, and on `0.0.0.0:9000` with `BIND_ADDRESS=0.0.0.0` and `PORT=9000` (regression: the port was published on every address of the host).
- **F5** fix_access_runs_once — in `production.yaml`, `fix-access` has the Swarm restart policy `none`, so it runs once and is not restarted after it ends.
- **F8** compose_auth_defaults_to_password, compose_passes_auth — `docker-compose.yaml` passes `AUTH=password` to the container without `AUTH`, and `AUTH=none` with it.

## Docs contract (`tests/docs-contract.sh`)

- **F8** oauth2_proxy_example_tested, oauth2_proxy_example_protected — every `OAUTH2_PROXY_` setting of the README example stands in the stack of the OIDC suite, and the example carries `OAUTH2_PROXY_COOKIE_SAMESITE: lax` and `OAUTH2_PROXY_WHITELIST_DOMAINS` as the `mwaeckerlin/reverse-proxy` README does.

## Production stack (`tests/production-config.py`)

- **F5** fix_access_as_in_compose, fix_access_on_the_volume_of_vscode — `production.yaml` gives write access with the same image `mwaeckerlin/allow-write-access` and the same volume mount as `docker-compose.yaml`, on the volume of the vscode service (regression: the production sample ran a shell `chown` on the build-only image `mwaeckerlin/very-base`).
- **F7** renders_without_warning — `docker compose -f production.yaml config --no-interpolate` prints nothing, no warning included (regression: the obsolete attribute `version` made every call warn).
- **F7** requires_vscode_hostname, requires_acme_email, gateway_starts, vscode_route_host, acme_challenge_route_host, acme_domain, acme_account_email — `docker compose config` of `production.yaml` stops without either variable; with both, the gateway image of `production.yaml` starts and its admin API reports the host name on both routes and the domain and e-mail address in the acme plugin.

## Workflow contract

- **F6** `tests/workflow-contract.sh` of `mwaeckerlin/scratch` — the reusable workflow selects exactly the images a repository publishes; this repository calls it from `.github/workflows/docker.yml`.
