#!/usr/bin/env bash
# E2E tests for mwaeckerlin/vscode: no start without a password, login with a
# plain and with a hashed password, the editor without a login and the
# warning in the log with AUTH=none, the docker daemon inside the container.
# Usage: bash tests/run-e2e.sh [password] [auth] [docker]
#   password: refuses_to_start_without_password and the login cases
#   auth:     the values of AUTH and PORT the container refuses, the editor
#             and the warning with AUTH=none
#   docker:   docker_daemon_inside
# Without an argument every group runs.
set -uo pipefail

cd "$(dirname "$0")/.."
COMPOSE="tests/e2e/docker-compose.yml"
IMAGE="mwaeckerlin/vscode"

SELECTED=("$@")
if [[ ${#SELECTED[@]} -eq 0 ]]; then SELECTED=(password auth docker); fi
for group in "${SELECTED[@]}"; do
    case "${group}" in
        password|auth|docker) ;;
        *) echo "run-e2e.sh: unknown group ${group}, use password, auth or docker" >&2; exit 2 ;;
    esac
done
want() { [[ " ${SELECTED[*]} " == *" $1 "* ]]; }

cleanup() { docker compose -f "$COMPOSE" --profile tester down -v --remove-orphans > /dev/null 2>&1 || true; }
trap cleanup EXIT

EXIT=0
_pass() { echo "  PASS  $1"; }
_fail() { echo "  FAIL  $1: $2"; EXIT=1; }

# refused NAME EXPECTED DOCKER-RUN-ARGS...: the container ends with an error
# whose output contains EXPECTED
refused() {
    local name="$1" expected="$2"
    shift 2
    local out rc
    out=$(timeout 60 docker run --rm --pull=never "$@" "$IMAGE" 2>&1)
    rc=$?
    if [[ ${rc} -ne 0 && "${out}" == *"${expected}"* ]]; then
        _pass "${name}"
    else
        # ${out: -300} is empty for a shorter output
        if (( ${#out} > 300 )); then out="${out: -300}"; fi
        _fail "${name}" "rc=${rc}: ${out}"
    fi
}

SERVICES=()
TESTER=()
if want password; then
    echo "==> E2E: no default password"
    refused refuses_to_start_without_password "set PASSWORD or HASHED_PASSWORD"

    # the argon2 hash of «e2e-hashed», made with the argon2 module code-server brings
    E2E_HASH=$(docker run --rm --pull=never --entrypoint node -w /usr/local/lib/node_modules/code-server "$IMAGE" \
        -e "require('argon2').hash('e2e-hashed').then(h => console.log(h))" 2>&1)
    export E2E_HASH
    if [[ "${E2E_HASH}" != '$argon2'* ]]; then
        _fail "hash_for_the_test" "${E2E_HASH}"
    fi
    SERVICES+=(vscode vscode-hashed)
    TESTER+=(password)
fi

if want auth; then
    echo "==> E2E: AUTH and PORT"
    refused refuses_unknown_auth "AUTH is password or none, not passwort" -e AUTH=passwort
    refused refuses_auth_upper_case "AUTH is password or none, not NONE" -e AUTH=NONE
    refused refuses_auth_capitalised "AUTH is password or none, not None" -e AUTH=None
    refused empty_auth_is_password "set PASSWORD or HASHED_PASSWORD" -e AUTH=
    refused refuses_port_with_arguments "PORT is a number, not 8080 --auth none" -e AUTH=none -e "PORT=8080 --auth none"
    SERVICES+=(vscode-open)
    TESTER+=(open)
fi

if want docker && ! want password; then SERVICES+=(vscode); fi

cleanup
docker compose -f "$COMPOSE" up -d "${SERVICES[@]}" > /dev/null 2>&1
if [[ ${#TESTER[@]} -gt 0 ]]; then
    docker compose -f "$COMPOSE" run --build --rm tester python -u test_login.py "${TESTER[@]}" || EXIT=1
fi

if want auth; then
    echo "==> E2E: warning without a password"
    LOG=$(docker compose -f "$COMPOSE" logs vscode-open 2>&1)
    if [[ "${LOG}" == *"WARNING: AUTH=none, code-server asks for no password; this is safe only when port 8080 is reachable through a reverse proxy"* ]]; then
        _pass "open_warns_in_the_log"
    else
        _fail "open_warns_in_the_log" "${LOG: -1500}"
    fi
fi

if want docker; then
    echo "==> E2E: docker inside"
    DOCKER_OK=0
    for _ in $(seq 60); do
        if docker compose -f "$COMPOSE" exec -T vscode docker info > /dev/null 2>&1; then DOCKER_OK=1; break; fi
        sleep 2
    done
    if [[ ${DOCKER_OK} -eq 1 ]]; then _pass "docker_daemon_inside"; else _fail "docker_daemon_inside" "$(docker compose -f "$COMPOSE" logs vscode 2>&1 | tail -20)"; fi
fi

if [[ ${EXIT} -ne 0 ]]; then
    echo "==> vscode logs:"
    docker compose -f "$COMPOSE" logs "${SERVICES[@]}" 2>&1 | tail -60
fi
exit ${EXIT}
