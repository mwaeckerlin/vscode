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

SELECTED=("$@")
if [[ ${#SELECTED[@]} -eq 0 ]]; then SELECTED=(password auth docker); fi
for group in "${SELECTED[@]}"; do
    case "${group}" in
        password|auth|docker) ;;
        *) echo "run-e2e.sh: unknown group ${group}, use password, auth or docker" >&2; exit 2 ;;
    esac
done
want() { [[ " ${SELECTED[*]} " == *" $1 "* ]]; }

# the project, the images and the lock of this checkout (tests/stack.sh)
source tests/stack.sh
stack_use vscode-e2e vscode tester
IMAGE="${E2E_IMAGE_VSCODE}"
STACK_COMPOSE=(docker compose -f "$COMPOSE" --profile tester)
# the containers this runner starts with docker run carry the owner and the id
# of this run, so the end of the run finds them also after an interruption
RUNNER_ID="${E2E_OWNER}-$$"
LABELS=(--label "claude.machine-run=${PACTA_LOCK_HOLDER_MACHINE:-}" --label "vscode.e2e-owner=${E2E_OWNER}" --label "vscode.e2e-runner=${RUNNER_ID}")

# containers_down LABEL: removes the containers of this checkout that carry the
# label, by their ids; a listing that fails, a line that is no id or a removal
# that fails prints the reason and fails
containers_down() {
    local ids id
    if ! ids=$(docker ps -a --no-trunc --quiet --filter "label=vscode.e2e-owner=${E2E_OWNER}" --filter "label=$1"); then
        echo "the containers with the label $1 could not be listed"
        return 1
    fi
    for id in ${ids}; do
        if [[ ! "${id}" =~ ^[0-9a-f]{64}$ ]]; then
            echo "the listing of the label $1 printed «${id}», which is no container id"
            return 1
        fi
        if ! docker rm -fv "${id}" > /dev/null; then
            echo "the container ${id} with the label $1 could not be removed"
            return 1
        fi
    done
}

# finish: the EXIT trap; the containers of this run go first, then the stack and
# its images; a removal that fails turns a green run red, a red one keeps its status
finish() {
    local status=$? reason
    # a further INT or TERM neither ends the cleanup nor frees the lock before it ended
    trap - EXIT
    trap '' INT TERM
    if ! reason=$(containers_down "vscode.e2e-runner=${RUNNER_ID}"); then
        echo "FAIL  the containers of this run could not be removed: ${reason}" >&2
        [[ ${status} -ne 0 ]] || status=1
    fi
    ( exit "${status}" )
    stack_exit
}

stack_start
# the stack, its images and the containers of this run are removed at the end,
# also when the run failed or was interrupted
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

EXIT=0
_pass() { echo "  PASS  $1"; }
_fail() { echo "  FAIL  $1: $2"; EXIT=1; }

# the image under test, built under the tag of this checkout
if ! BUILD_LOG=$(docker compose -f "$COMPOSE" build vscode 2>&1); then
    echo "FAIL: the image under test could not be built, so no test runs"
    echo "${BUILD_LOG}"
    exit 1
fi

# leftover NAME RUN: removes the containers that a run of `refused` left when
# timeout ended its docker client, found by the owner and the label of that run
# alone; a listing or a removal that fails is a failure
leftover() {
    local reason
    if ! reason=$(containers_down "vscode.e2e-run=$2"); then
        _fail "$1_cleanup" "${reason}"
    fi
}

# refused NAME EXPECTED DOCKER-RUN-ARGS...: the container ends with an error
# whose output contains EXPECTED; each run carries a label of its own
refused() {
    local name="$1" expected="$2"
    shift 2
    local out rc run="${name}-$$"
    out=$(timeout 60 docker run --rm --pull=never "${LABELS[@]}" --label "vscode.e2e-run=${run}" "$@" "$IMAGE" 2>&1)
    rc=$?
    leftover "${name}" "${run}"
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
    E2E_HASH=$(docker run --rm --pull=never "${LABELS[@]}" --label "vscode.e2e-run=hash_for_the_test-$$" --entrypoint node -w /usr/local/lib/node_modules/code-server "$IMAGE" \
        -e "require('argon2').hash('e2e-hashed').then(h => console.log(h))" 2>&1)
    HASH_STATUS=$?
    export E2E_HASH
    leftover hash_for_the_test "hash_for_the_test-$$"
    if [[ ${HASH_STATUS} -ne 0 ]]; then
        _fail "hash_for_the_test" "docker run ended with ${HASH_STATUS}: ${E2E_HASH}"
    elif [[ "${E2E_HASH}" != '$argon2'* ]]; then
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

if ! UP_LOG=$(docker compose -f "$COMPOSE" up -d "${SERVICES[@]}" 2>&1); then
    echo "FAIL: the stack did not start, so no test runs"
    echo "${UP_LOG}"
    exit 1
fi
if [[ ${#TESTER[@]} -gt 0 ]]; then
    docker compose -f "$COMPOSE" run --build --rm tester python -u test_login.py "${TESTER[@]}" || EXIT=1
fi

if want auth; then
    echo "==> E2E: warning without a password"
    LOG=$(docker compose -f "$COMPOSE" logs vscode-open 2>&1)
    LOG_STATUS=$?
    if [[ ${LOG_STATUS} -ne 0 ]]; then
        _fail "open_warns_in_the_log" "docker compose logs ended with ${LOG_STATUS}: $(tail -c 1500 <<< "${LOG}")"
    elif [[ "${LOG}" == *"WARNING: AUTH=none, code-server asks for no password; this is safe only when port 8080 is reachable through a reverse proxy"* ]]; then
        _pass "open_warns_in_the_log"
    else
        _fail "open_warns_in_the_log" "$(tail -c 1500 <<< "${LOG}")"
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
