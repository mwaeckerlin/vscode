# Tests

The register maps tests to the numbers in [FEATURES.md](FEATURES.md). `npm test` runs the documentation contract, Compose contract, ownership contract, login E2E suite, OIDC suite and production contract. The documentation guard checks unique feature numbers, registered references, OIDC example settings and skip/xfail markers in the Python E2E files. It does not establish whether a registered assertion covers its feature.

## Runner ownership

`npm run test:ownership` invokes `tests/stack-ownership.sh`. Controlled Docker responses exercise the actual runners and production helper; the service-user and resource-label checks use rendered Compose configurations. These checks complement the actual editor, Docker daemon, OIDC and production-gateway tests.

- **F1** Both E2E runners preserve stacks with foreign, missing or mixed ownership, and refuse failed discovery or removal before startup. Idle volume/network cases use project-label-only and name-only discovery independently. An unrelated name containing the project name is excluded from exact-prefix results; genuinely owned resources are removed.
- **F1** The runners build under checkout-private tags while holding the stack lock. A held lock prevents another command from touching the stack. Successful and failed runs check final stack/image cleanup; cleanup failures fail a successful run while an existing failure retains its status.
- **F2** Password-refusal and Argon2 probes carry owner and run labels and are removed by checked container IDs. Interruption during hashing cleans up the probe and stack and preserves status 143. Failed discovery, malformed IDs and removal failures cannot pass as successful cleanup.
- **F2** A plausible Argon2 hash is accepted only when the producing command succeeds. The warning case likewise requires successful log retrieval; failed commands with plausible output are negative controls.
- **F7** The production gateway uses an invocation-specific label and full container IDs. Normal, failed-create and interrupted-create cases check cleanup, including interruption before Docker returns the ID. Failed or malformed label listings fail the helper, and another invocation's container remains untouched.
- **F1, F7** audit_ends_its_cleanup_and_keeps_the_lock_through_a_second_signal, run-e2e_ends_its_cleanup_and_keeps_the_lock_through_a_second_signal, run-oidc-e2e_ends_its_cleanup_and_keeps_the_lock_through_a_second_signal, production-config_ends_its_cleanup_and_keeps_the_lock_through_a_second_signal: a first TERM reaches the command while a fake Docker call waits, a second TERM reaches its whole process group while the first removal after it runs. The removal must end, the lock must stay held until then and be free afterwards, and the command must exit 143. The production helper holds no lock and is checked without it. The signals come from two nested `timeout` calls, at 5 s and 12 s for the runners and at 20 s and 35 s for the production helper, whose real Compose renders come first.
- **F8** run-oidc-e2e_green_run_copies_the_picture_of_the_editor_with_its_record_and_removes_its_runner, run-oidc-e2e_FAKE_CP_fail_is_red, run-oidc-e2e_FAKE_OIDC_RUNNER_none_is_red, run-oidc-e2e_FAKE_OIDC_RUNNER_fail_is_red, run-oidc-e2e_FAKE_APP_fail_leaves_a_picture_that_is_not_current_and_is_red, run-oidc-e2e_FAKE_INSPECT_fail_leaves_a_picture_that_is_not_current_and_is_red, run-oidc-e2e_red_tests_copy_no_picture_and_remove_their_runner: after green tests, the runner finds its test-runner by owner and run label, copies the picture of the editor out by the container ID, writes its record and removes the test-runner by ID. A failed copy, a missing or unlisted test-runner, or a failed listing or inspection of the vscode container is red; red tests copy no picture and still remove the test-runner.
- **F8** provenance_green_record_is_current, provenance_a_byte_changed_in_a_changed_file_gives_another_record, provenance_inputs_changed_during_the_run_are_not_current_and_red, provenance_image_inspect_fail_is_not_current_and_red, provenance_image_inspect_short_is_not_current_and_red, provenance_short_container_id_is_rejected, provenance_failed_observation_of_the_runner_is_not_current_and_red, provenance_phone_frame_records_its_viewport_and_browser, provenance_record_without_viewport_and_browser_names_1280x800_and_chromium, provenance_viewport_with_a_colon_is_refused, provenance_viewport_of_width_zero_is_refused, provenance_viewport_without_its_value_is_refused, provenance_unknown_browser_is_refused, provenance_browser_without_its_value_is_refused: `tests/screenshot-provenance.py` on a repository of its own. A record is current only when no source file changed between start and end, the container ID has 64 hex digits and its image ID is `sha256:` with 64 hex digits; two different edits of one changed file give two different records, environment files are never read, and a symbolic link counts by its target name.
- **F8** Rendered configurations require checkout-owner and machine-queue labels on services, volumes and networks. An explicit non-root Compose `user:` takes precedence over an inherited user; otherwise helpers are checked against the final Dockerfile stage. Root variants, missing final-stage users, failed JSON commands and non-root controls exercise the rule. The product image retains its existing privileged-container exception.

## E2E (`tests/run-e2e.sh`, client `tests/e2e/test_login.py`)

`npm run test:e2e -- auth` runs only the group `auth` (the `refuses_` cases of `AUTH` and `PORT`, empty_auth_is_password and the `open_` cases); the groups are `password`, `auth` and `docker`, and without a group every case runs.

- **F1** plain_login_page, hashed_login_page — code-server answers on port 8080.
- **F1** refuses_port_with_arguments — `PORT=8080 --auth none` stops the container with the message that names the value, so no value adds arguments to code-server.
- **F2** plain_editor_needs_login, plain_wrong_password_refused, plain_right_password_logs_in, plain_workbench_after_login (the session cookie opens the workbench page, and the hashed variant runs the native module argon2 on the installed Node.js), and the same four for `hashed` — the editor needs the login, a wrong password gets no session, the right one does, with `PASSWORD` and with `HASHED_PASSWORD`.
- **F2** npnp proof of the install of the current code-server under Node.js 26 (2026-12-10, priority 0, in the checkout): the Dockerfile without `FORCE_NODE_VERSION` fails the build in all three install attempts with «code-server currently requires node v24» (negative, twice); the Dockerfile with `FORCE_NODE_VERSION` set to the major version of the installed Node.js builds, and the full `npm test` is green with the E2E cases above (positive, twice).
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

- **F8** test_only_signed_in_members_reach_the_editor, in Chromium and Firefox — through `mwaeckerlin/reverse-proxy` with `OIDC_AUTH` and an oauth2-proxy: a request without a session to `/`, `/healthz` or a static file of code-server is sent to the Authentik sign-in, and a WebSocket upgrade without a session gets 302, 401 or 403, never 101; the signed-in `outsider`, outside the group `developers`, gets 403 on the same paths and no workbench; the test-runner cannot reach `vscode:8080` without the reverse proxy; the signed-in `developer` is back on the editor, the workbench is shown with no password field, its WebSocket to code-server receives data through the proxy, and the explorer lists `.profile` of `/code`. In Chromium at 1280 × 800, the case then closes code-server's notice about the plain http of the test stack («I understand») and saves the signed-in editor as `/tmp/screenshots/vscode-editor.png`. After green tests, the runner copies it to `build/screenshots/vscode-editor.png` and writes `vscode-editor.json` beside it with `tests/screenshot-provenance.py`: the image, the container of vscode the browser talked to, the test and every source file of the checkout, hashed before the build and again after the run. A record whose sources changed or whose container or image could not be observed is marked `"current": false` and fails the run.

## Dependency audit (`tests/audit.sh`)

`npm run test:audit` runs separately from `npm test` and needs `jq` on the host. It builds an image with pip-audit that runs as an unprivileged user, audits `tests/e2e-oidc/runner/requirements.txt` as pip resolves it at that moment, and keeps the JSON report, the messages and the exit status in `build/audit/`. A reported vulnerability, a package pip-audit skipped and a missing report fail it. The audit image and its containers are removed at the end, also after an interruption.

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
