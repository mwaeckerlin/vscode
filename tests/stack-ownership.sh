#!/usr/bin/env bash
# Ownership contract of tests/stack.sh, tests/run-e2e.sh and
# tests/run-oidc-e2e.sh, with a fake `docker` first in PATH: a stack is changed
# only when its containers were listed and every one carries this checkout's
# owner label, only while the lock of the stack is free; a failed removal at the
# start stops the run before it starts the stack, a stack that does not start
# runs no test, a failed removal of the stack or of an image at the end turns a
# green run red, and a red run keeps its status. The image under test has a tag
# of the stack and the checkout. The fake docker records its calls and answers
# the runs as their stacks would; no stack is started. The rendered compose
# files come from the real `docker compose config`, which starts nothing.
#
# Usage: tests/stack-ownership.sh

set -uo pipefail
ROOT="$(dirname "$(dirname "$(realpath "$0")")")"
OWNER="$(printf '%s' "${ROOT}" | sha256sum | cut -c1-8)"
REAL_DOCKER="$(command -v docker)"
declare -A STACK_OF=([run-e2e.sh]=vscode-e2e [run-oidc-e2e.sh]=vscode-e2e-oidc)
declare -A IMAGES_OF=([run-e2e.sh]="vscode tester" [run-oidc-e2e.sh]="vscode authentik runner")
# far above the seconds a run with the fake docker takes, far below a hang
LIMIT=120

PASS=0
FAIL=0
declare -a FAILED_NAMES

_pass() { PASS=$((PASS + 1)); echo "  PASS  $1"; }
_fail() { FAIL=$((FAIL + 1)); FAILED_NAMES+=("$1"); echo "  FAIL  $1: $2"; }

WORK=$(mktemp -d)
trap 'rm -rf "${WORK}"' EXIT
mkdir "${WORK}/bin"
cat > "${WORK}/bin/docker" << 'FAKE'
#!/usr/bin/env bash
echo "$* [project=${COMPOSE_PROJECT_NAME:-}]" >> "${FAKE_DOCKER_LOG}"
[[ "$1" == compose && " $* " == *" build "* ]] && echo "env of the build: AUTHENTIK_VERSION=${AUTHENTIK_VERSION:-}" >> "${FAKE_DOCKER_LOG}"
# the image of the Authentik release on ghcr: FAKE_MANIFEST=missing has none yet, fail cannot be looked up
if [[ "$1 $2" == "manifest inspect" ]]; then
    case "${FAKE_MANIFEST:-}" in
        missing) echo "manifest unknown" >&2; exit 1 ;;
        fail) echo "Get \"https://ghcr.io/v2/\": dial tcp: lookup ghcr.io: no such host" >&2; exit 1 ;;
    esac
    echo '{"schemaVersion": 2}'
    exit 0
fi
# FAKE_HANG=<words>: the first call whose arguments hold the words waits
# FAKE_HANG_SECONDS (8), the work during which a first signal arrives;
# FAKE_SLOW_CLEANUP=<dir>: the first removal of an image, a container or a stack
# after it takes FAKE_SLOW_SECONDS (10) and leaves the times it started and
# ended in <dir>, so a second signal meets it
if [[ -n "${FAKE_HANG:-}" && " $* " == *" ${FAKE_HANG} "* && ! -e "${FAKE_SLOW_CLEANUP}/hanging" ]]; then
    : > "${FAKE_SLOW_CLEANUP}/hanging"
    sleep "${FAKE_HANG_SECONDS:-8}"
    exit 0
fi
if [[ -n "${FAKE_SLOW_CLEANUP:-}" && -e "${FAKE_SLOW_CLEANUP}/hanging" && ! -e "${FAKE_SLOW_CLEANUP}/started" ]] \
    && [[ "$1 $2" == "image rm" || "$1 $2" == "rm -fv" || ( "$1" == compose && " $* " == *" down "* ) ]]; then
    date +%s%N > "${FAKE_SLOW_CLEANUP}/started"
    sleep "${FAKE_SLOW_SECONDS:-10}"
    date +%s%N > "${FAKE_SLOW_CLEANUP}/ended"
fi
# the rendered compose files of tests/production-config.py come from the real compose, which starts nothing
if [[ "$1" == compose && " $* " == *" config "* && -n "${FAKE_REAL_CONFIG:-}" ]]; then
    exec "${REAL_DOCKER}" "$@"
fi
# compose refuses a file whose required variable ${VAR:?message} is unset or empty
if [[ "$1" == compose ]]; then
    previous=""
    for argument in "$@"; do
        if [[ "${previous}" == -f && -f "${argument}" ]]; then
            for required in $(grep -o -E '\$\{[A-Za-z_0-9]+:\?' "${argument}"); do
                required="${required#\$\{}"
                required="${required%:\?}"
                if [[ -z "${!required:-}" ]]; then
                    echo "required variable ${required} is missing a value" >&2
                    exit 1
                fi
            done
        fi
        previous="${argument}"
    done
fi
# late: only once the stack was started, at the cleanup of the end
started() { grep -q -E '^compose .* up ' "${FAKE_DOCKER_LOG}"; }
# the volumes and networks of the stack, as listed by project label or by name;
# FAKE_VIA=label or name answers only that query, the other one lists nothing;
# substring is a volume or network of another owner that the name filter finds
# because docker matches it anywhere in a name
if [[ "$1 $2" == "volume ls" || "$1 $2" == "network ls" ]]; then
    if [[ "$1" == volume ]]; then mode="${FAKE_VOLUMES:-}" name="${COMPOSE_PROJECT_NAME:-x}_data"; else mode="${FAKE_NETWORKS:-}" name="${COMPOSE_PROJECT_NAME:-x}_default"; fi
    if [[ " $* " == *" label=com.docker.compose.project="* ]]; then query=label; else query=name; fi
    [[ -n "${FAKE_VIA:-}" && "${FAKE_VIA}" != "${query}" ]] && exit 0
    case "${mode}" in
        fail) exit 1 ;;
        own) echo "${name} ${FAKE_OWNER}" ;;
        foreign) echo "${name} ffffffff" ;;
        unlabelled) echo "${name} " ;;
        mixed) echo "${name} ${FAKE_OWNER}"; echo "${name}2 " ;;
        substring) [[ "${query}" == name ]] && echo "backup_${name} ffffffff" ;;
    esac
    exit 0
fi
# the containers of one run of tests/run-e2e.sh that its end looks for
if [[ "$1" == ps && " $* " == *"label=vscode.e2e-runner="* ]]; then
    case "${FAKE_RUNNER_LEFTOVER:-}" in
        fail) exit 1 ;;
        one) printf '%064d\n' 6 ;;
    esac
    exit 0
fi
# the Argon2 hash that is still being made when the case interrupts tests/run-e2e.sh
if [[ "$1" == run && " $* " == *" --entrypoint node "* && "${FAKE_HASH:-}" == hang ]]; then
    sleep 60
    exit 0
fi
# tests/run-oidc-e2e.sh: the test-runner of the run, which holds the picture of the editor
if [[ "$1" == ps && " $* " == *"label=vscode.e2e-run=oidc-"* ]]; then
    case "${FAKE_OIDC_RUNNER:-one}" in
        fail) exit 1 ;;
        one) printf '%064d\n' 4 ;;
    esac
    exit 0
fi
if [[ "$1" == cp ]]; then
    [[ "${FAKE_CP:-}" == fail ]] && exit 1
    echo "picture of ${2%%:*}" > "${@: -1}"
    exit 0
fi
# the container of vscode the browser talked to, and its image
if [[ "$1" == ps && " $* " == *" label=com.docker.compose.service=vscode "* ]]; then
    case "${FAKE_APP:-one}" in
        fail) exit 1 ;;
        one) printf '%064d\n' 2 ;;
    esac
    exit 0
fi
if [[ "$1" == inspect && " $* " == *" --format {{.Image}} "* ]]; then
    case "${FAKE_INSPECT:-}" in
        fail) echo "Error: No such object" >&2; exit 1 ;;
        short) echo "sha256:abc"; exit 0 ;;
    esac
    echo "sha256:$(printf '%064d' 3)"
    exit 0
fi
# the containers that a run of a refusal case left behind
if [[ "$1" == ps && " $* " == *"label=vscode.e2e-run="* ]]; then
    case "${FAKE_LEFTOVER:-}" in
        fail) exit 1 ;;
        one) printf '%064d\n' 5 ;;
        short) echo "0123456789ab" ;;
    esac
    exit 0
fi
if [[ "$1" == rm && "${FAKE_CONTAINER_RM:-}" == fail ]]; then
    echo "removal in progress" >&2
    exit 1
fi
# tests/production-config.py: the published admin port of the gateway is the
# local responder of the test
if [[ "$1" == port && -n "${FAKE_PORT_FILE:-}" ]]; then
    cat "${FAKE_PORT_FILE}"
    exit 0
fi
# tests/production-config.py: the gateway container is a new id, a name in use,
# or no id; a created container is recorded with its run label, and
# FAKE_RUN_HANG=created waits after the creation, before docker prints the id
if [[ "$1 $2" == "run -d" ]]; then
    case "${FAKE_CREATE:-}" in
        taken) echo "Conflict. The container name is already in use" >&2; exit 125 ;;
        noid) echo "WARNING: started"; exit 0 ;;
    esac
    run=$(grep -o -E 'vscode\.production-run=[0-9a-f]+' <<< "$*")
    printf '%s %064d\n' "${run#*=}" 9 >> "${FAKE_DOCKER_LOG}.created"
    [[ "${FAKE_RUN_HANG:-}" == created ]] && sleep 60
    printf '%064d\n' 9
    exit 0
fi
# tests/production-config.py: the containers created with the label of one run
if [[ "$1" == ps && " $* " == *" label=vscode.production-run="* ]]; then
    case "${FAKE_RUN_LEFTOVER:-}" in
        fail) echo "Cannot connect to the Docker daemon" >&2; exit 1 ;;
        short) echo "0123456789ab"; exit 0 ;;
    esac
    run=$(grep -o -E 'vscode\.production-run=[0-9a-f]+' <<< "$*")
    grep -E "^${run#*=} " "${FAKE_DOCKER_LOG}.created" | cut -d' ' -f2
    exit 0
fi
if [[ "$1" == ps ]]; then
    case "${FAKE_PS:-own}" in
        fail) exit 1 ;;
        own) echo "a1 ${FAKE_OWNER}" ;;
        foreign) echo "a1 ffffffff" ;;
        unlabelled) echo "a1 " ;;
        mixed) echo "a1 ${FAKE_OWNER}"; echo "a2 " ;;
    esac
    exit 0
fi
if [[ "$1" == compose && " $* " == *" down "* ]]; then
    case "${FAKE_DOWN:-}" in
        fail) exit 1 ;;
        second) [[ $(grep -c ' down ' "${FAKE_DOCKER_LOG}") -ge 2 ]] && exit 1 ;;
    esac
    exit 0
fi
if [[ "$1 $2" == "image ls" ]]; then
    case "${FAKE_LS:-}" in
        fail) exit 1 ;;
        late) started && exit 1 ;;
        absent) exit 0 ;;
    esac
    echo "0123456789ab"
    exit 0
fi
if [[ "$1 $2" == "image rm" ]]; then
    [[ "${FAKE_RM:-}" == late ]] && started && exit 1
    exit 0
fi
# the image under test refuses the settings of tests/run-e2e.sh, and its node makes the hash
if [[ "$1" == run ]]; then
    # FAKE_HASH=fail: a run that failed after it printed a plausible hash
    if [[ " $* " == *" --entrypoint node "* ]]; then
        echo '$argon2id$v=19$m=65536,t=3,p=4$fake'
        [[ "${FAKE_HASH:-}" == fail ]] && exit 1
        exit 0
    fi
    echo "vscode: set PASSWORD or HASHED_PASSWORD, there is no default password"
    for value in passwort NONE None; do echo "vscode: AUTH is password or none, not ${value}"; done
    echo "vscode: PORT is a number, not 8080 --auth none"
    exit 1
fi
# the stack as the runners see it
if [[ "$1" == compose && " $* " == *" up -d "* && "${FAKE_COMPOSE_FAIL:-}" == up ]]; then
    echo "Error response from daemon: the container vscode could not be started"
    exit 1
fi
if [[ "$1" == compose && " $* " == *" build "* && "${FAKE_BUILD:-}" == fail ]]; then
    exit 1
fi
if [[ "$1" == compose && " $* " == *" run "* && "${FAKE_TESTER:-}" == fail ]]; then
    exit 1
fi
# FAKE_LOGS=fail: compose logs printed the warning and failed all the same
if [[ "$1" == compose && " $* " == *" logs "* ]]; then
    echo "vscode: WARNING: AUTH=none, code-server asks for no password; this is safe only when port 8080 is reachable through a reverse proxy that signs the users in"
    [[ "${FAKE_LOGS:-}" == fail ]] && exit 1
fi
exit 0
FAKE
chmod +x "${WORK}/bin/docker"
export PATH="${WORK}/bin:${PATH}"
export FAKE_DOCKER_LOG="${WORK}/docker.log"
export FAKE_OWNER="${OWNER}"
export E2E_LOCK_DIR="${WORK}/locks"
export REAL_DOCKER
unset FAKE_PS FAKE_DOWN FAKE_LS FAKE_RM FAKE_BUILD FAKE_COMPOSE_FAIL FAKE_TESTER FAKE_LEFTOVER FAKE_CONTAINER_RM FAKE_CREATE FAKE_VOLUMES FAKE_NETWORKS \
    FAKE_RUNNER_LEFTOVER FAKE_HASH FAKE_VIA FAKE_RUN_LEFTOVER FAKE_RUN_HANG FAKE_LOGS FAKE_OIDC_RUNNER FAKE_CP FAKE_APP FAKE_INSPECT FAKE_MANIFEST
# the picture of the editor that a green run of tests/run-oidc-e2e.sh copies out
export SCREENSHOT_DIR="${WORK}/screenshots"
# the release lookup of tests/run-oidc-e2e.sh reads this answer instead of GitHub
printf '[{"tag_name": "version/2026.8.7", "draft": false, "prerelease": false}]\n' > "${WORK}/authentik-release.json"
export AUTHENTIK_RELEASES="file://${WORK}/authentik-release.json"

# a command of the fake log that changes a stack
_changed() { grep -q -E '^compose .* (down|up|run|build|create|rm|kill|start|restart|exec)( |$)' "${FAKE_DOCKER_LOG}"; }
# a command of the fake log that starts a stack
_started() { grep -q -E '^compose .* (up|run|build|create|start|exec)( |$)' "${FAKE_DOCKER_LOG}"; }
_downs() { grep -c -E '^compose .* down ' "${FAKE_DOCKER_LOG}"; }
_log() { tail -n 20 "${FAKE_DOCKER_LOG}"; }
_end() { tail -c 300 <<< "$1"; }

# _runner <runner>: a runner of tests/ with the FAKE_* settings of the caller; sets STATUS and OUTPUT
_runner() {
    : > "${FAKE_DOCKER_LOG}"
    OUTPUT=$(timeout "${LIMIT}" bash "${ROOT}/tests/$1" 2>&1)
    STATUS=$?
}

echo "==> Ownership contract: tests/stack.sh, tests/run-e2e.sh and tests/run-oidc-e2e.sh"

for runner in run-e2e.sh run-oidc-e2e.sh; do
    name="${runner%.sh}"
    stack="${STACK_OF[${runner}]}"

    # the runner keeps a stack it cannot list, or one with a container of another owner or of none
    for listing in fail foreign unlabelled mixed; do
        FAKE_PS="${listing}" _runner "${runner}"
        if [[ ${STATUS} -ne 0 ]] && ! _changed && [[ "${OUTPUT}" == *"could not be listed"* || "${OUTPUT}" == *"another owner"* ]]; then
            _pass "${name}_keeps_the_stack_on_a_${listing}_listing"
        else
            _fail "${name}_keeps_the_stack_on_a_${listing}_listing" "exit ${STATUS}: $(_end "${OUTPUT}"); $(_log)"
        fi
    done

    # a stack without containers whose volume or network belongs to another
    # owner, to none, to both, or cannot be listed, is kept: nothing removed,
    # run refused; found by the project label alone or by the name alone
    for kind in VOLUMES NETWORKS; do
        for via in label name; do
            for mode in foreign unlabelled mixed fail; do
                case_name="${name}_keeps_a_stack_with_a_${mode}_${kind,,}"
                case_name="${case_name%s}_by_${via}"
                : > "${FAKE_DOCKER_LOG}"
                OUTPUT=$(env FAKE_PS=none "FAKE_${kind}=${mode}" FAKE_VIA="${via}" timeout "${LIMIT}" bash "${ROOT}/tests/${runner}" 2>&1)
                STATUS=$?
                if [[ ${STATUS} -ne 0 ]] && ! _changed && [[ "${OUTPUT}" == *"could not be listed"* || "${OUTPUT}" == *"another owner, or of none"* ]]; then
                    _pass "${case_name}"
                else
                    _fail "${case_name}" "exit ${STATUS}: $(_end "${OUTPUT}"); $(_log)"
                fi
            done
        done
        # the name filter of docker also finds backup_<project>_… of another
        # owner, which is no part of the stack: the run removes its stack
        : > "${FAKE_DOCKER_LOG}"
        OUTPUT=$(env FAKE_PS=none "FAKE_${kind}=substring" timeout "${LIMIT}" bash "${ROOT}/tests/${runner}" 2>&1)
        STATUS=$?
        case_name="${kind,,}"
        case_name="${name}_ignores_a_${case_name%s}_that_only_contains_the_project_name"
        if [[ ${STATUS} -eq 0 && $(_downs) -eq 2 ]]; then
            _pass "${case_name}"
        else
            _fail "${case_name}" "exit ${STATUS}: $(_end "${OUTPUT}"); $(_log)"
        fi
    done
    FAKE_PS=none FAKE_VOLUMES=own FAKE_NETWORKS=own _runner "${runner}"
    if [[ ${STATUS} -eq 0 && $(_downs) -eq 2 ]] && grep -q -E "^network ls --filter name=${stack}-${OWNER}_ " "${FAKE_DOCKER_LOG}"; then
        _pass "${name}_removes_a_stack_of_own_volumes_and_networks"
    else
        _fail "${name}_removes_a_stack_of_own_volumes_and_networks" "exit ${STATUS}: $(_end "${OUTPUT}"); $(_log)"
    fi

    # a removal that fails at the start stops the run before it starts the stack
    FAKE_DOWN=fail _runner "${runner}"
    if [[ ${STATUS} -ne 0 && $(_downs) -eq 1 && "${OUTPUT}" == *"nothing starts"* ]] && ! _started; then
        _pass "${name}_does_not_start_after_a_failed_removal"
    else
        _fail "${name}_does_not_start_after_a_failed_removal" "exit ${STATUS}: $(_end "${OUTPUT}"); $(_log)"
    fi

    # a stack that does not start runs no test: the message and the output of compose, no run, exec or logs
    FAKE_COMPOSE_FAIL=up _runner "${runner}"
    if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"FAIL: the stack did not start, so no test runs"* && "${OUTPUT}" == *"the container vscode could not be started"* ]] \
        && ! grep -q -E '^compose .* (run|exec|logs) ' "${FAKE_DOCKER_LOG}"; then
        _pass "${name}_runs_no_test_when_the_stack_does_not_start"
    else
        _fail "${name}_runs_no_test_when_the_stack_does_not_start" "exit ${STATUS}: $(_end "${OUTPUT}"); $(_log)"
    fi

    # a green run removes its stack at the start and at the end, and its images
    # after it; the image under test has the tag of the stack and the checkout
    _runner "${runner}"
    REMOVED=yes
    for image in ${IMAGES_OF[${runner}]}; do
        tag="${stack}:${image}-${OWNER}"
        grep -q -F "image ls --quiet --filter reference=${tag} " "${FAKE_DOCKER_LOG}" && grep -q -F "image rm ${tag} " "${FAKE_DOCKER_LOG}" || REMOVED=""
    done
    if [[ ${STATUS} -eq 0 && $(_downs) -eq 2 && -n "${REMOVED}" ]] && ! grep -q -F "mwaeckerlin/vscode" "${FAKE_DOCKER_LOG}" \
        && grep -q -E "^compose .* down --volumes --remove-orphans \[project=${stack}-${OWNER}\]" "${FAKE_DOCKER_LOG}"; then
        _pass "${name}_green_run_removes_its_stack_and_its_images"
    else
        _fail "${name}_green_run_removes_its_stack_and_its_images" "exit ${STATUS}: $(_end "${OUTPUT}"); $(_log)"
    fi
    FAKE_DOWN=second _runner "${runner}"
    if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"could not be removed"* ]]; then
        _pass "${name}_green_run_fails_when_the_final_removal_fails"
    else
        _fail "${name}_green_run_fails_when_the_final_removal_fails" "exit ${STATUS}: $(_end "${OUTPUT}")"
    fi
    for setting in FAKE_RM FAKE_LS; do
        export "${setting}=late"
        _runner "${runner}"
        unset "${setting}"
        if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"could not be removed"* ]]; then
            _pass "${name}_green_run_fails_when_${setting#FAKE_}_of_an_image_fails"
        else
            _fail "${name}_green_run_fails_when_${setting#FAKE_}_of_an_image_fails" "exit ${STATUS}: $(_end "${OUTPUT}")"
        fi
    done
    FAKE_TESTER=fail FAKE_DOWN=second _runner "${runner}"
    if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"could not be removed"* ]]; then
        _pass "${name}_red_run_stays_red_when_the_final_removal_fails"
    else
        _fail "${name}_red_run_stays_red_when_the_final_removal_fails" "exit ${STATUS}: $(_end "${OUTPUT}")"
    fi

    # the lock of the stack is held: the runner touches nothing
    mkdir -p "${E2E_LOCK_DIR}"
    exec 8> "${E2E_LOCK_DIR}/vscode-e2e-${stack}-${OWNER}.lock"
    flock -n 8
    _runner "${runner}"
    if [[ ${STATUS} -ne 0 && ! -s "${FAKE_DOCKER_LOG}" && "${OUTPUT}" == *"another command of the stack ${stack}"* ]]; then
        _pass "${name}_changes_nothing_while_the_lock_is_held"
    else
        _fail "${name}_changes_nothing_while_the_lock_is_held" "exit ${STATUS}: $(_end "${OUTPUT}"); $(_log)"
    fi
    exec 8>&-
done

# a refusal case whose docker client timeout ended leaves a container: it is
# found by the owner and the label of that run alone and removed by its id; a
# listing or removal that fails, or a listing without an id, is a failure
FAKE_LEFTOVER=one _runner run-e2e.sh
RUNS=$(grep -o -E '^run --rm .*vscode\.e2e-run=[^ ]+' "${FAKE_DOCKER_LOG}" | grep -o -E 'vscode\.e2e-run=[^ ]+' | sort -u | wc -l)
REFUSALS=$(grep -c -E '^run --rm .*vscode\.e2e-run=' "${FAKE_DOCKER_LOG}")
LISTINGS=$(grep -c -E "^ps -a --no-trunc --quiet --filter label=vscode.e2e-owner=${OWNER} --filter label=vscode.e2e-run=" "${FAKE_DOCKER_LOG}")
REMOVALS=$(grep -c -E "^rm -fv $(printf '%064d' 5) " "${FAKE_DOCKER_LOG}")
# six refusal cases and the run that makes the Argon2 hash
if [[ ${STATUS} -eq 0 && ${REFUSALS} -eq 7 && ${RUNS} -eq ${REFUSALS} && ${LISTINGS} -eq 7 && ${REMOVALS} -eq 7 ]] \
    && ! grep -q -E '^rm ' <(grep -v -E "^rm -fv $(printf '%064d' 5) " "${FAKE_DOCKER_LOG}") \
    && ! grep -q -E '^run .*--name ' "${FAKE_DOCKER_LOG}"; then
    _pass "refusal_leftovers_are_found_by_owner_and_run_and_removed_by_id"
else
    _fail "refusal_leftovers_are_found_by_owner_and_run_and_removed_by_id" "exit ${STATUS}, ${REFUSALS} refusals with ${RUNS} run labels, ${LISTINGS} listings, ${REMOVALS} removals; $(_log)"
fi
for entry in "FAKE_LEFTOVER=fail:could not be listed" "FAKE_LEFTOVER=short:which is no container id" "FAKE_LEFTOVER=one FAKE_CONTAINER_RM=fail:could not be removed"; do
    : > "${FAKE_DOCKER_LOG}"
    OUTPUT=$(env ${entry%%:*} timeout "${LIMIT}" bash "${ROOT}/tests/run-e2e.sh" 2>&1)
    STATUS=$?
    name="refusal_leftover_${entry%%:*}"
    name="${name//[^A-Za-z0-9_]/_}"
    if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"_cleanup: "*"${entry#*:}"* ]]; then
        _pass "${name}_fails_the_run"
    else
        _fail "${name}_fails_the_run" "exit ${STATUS}: $(_end "${OUTPUT}")"
    fi
done

# tests/run-oidc-e2e.sh: a green run copies the picture of the editor out of its
# test-runner, found by the owner and the label of the run, writes its record
# with the image id, the sha256 of the test and the commit, and removes the
# test-runner by its id; a run without the picture is red
RUNNER_ID=$(printf '%064d' 4)
_runner run-oidc-e2e.sh
RECORD="${SCREENSHOT_DIR}/vscode-editor.json"
if [[ ${STATUS} -eq 0 && -s "${SCREENSHOT_DIR}/vscode-editor.png" ]] \
    && grep -q -E "^compose .* run --label vscode\.e2e-run=oidc-[0-9]+ test-runner pytest " "${FAKE_DOCKER_LOG}" \
    && grep -q -E "^ps -a --no-trunc --quiet --filter label=vscode\.e2e-owner=${OWNER} --filter label=vscode\.e2e-run=oidc-[0-9]+ " "${FAKE_DOCKER_LOG}" \
    && grep -q -E "^cp ${RUNNER_ID}:/tmp/screenshots/vscode-editor\.png " "${FAKE_DOCKER_LOG}" \
    && grep -q -E "^rm -fv ${RUNNER_ID} " "${FAKE_DOCKER_LOG}" \
    && jq -e --arg test "$(sha256sum "${ROOT}/tests/e2e-oidc/runner/test_oidc.py" | cut -d' ' -f1)" --arg commit "$(git -C "${ROOT}" rev-parse HEAD)" \
        --arg image "vscode-e2e-oidc:vscode-${OWNER}" --arg id "sha256:$(printf '%064d' 3)" --arg app "$(printf '%064d' 2)" \
        '.current == true and .reasons == [] and .test_sha256 == $test and .commit == $commit and .image_reference == $image
         and .image_id == $id and .container_id == $app and .inputs_combined_at_start == .inputs_combined_at_end
         and (.inputs | has("tests/e2e-oidc/runner/test_oidc.py")) and .viewport == {"width": 1280, "height": 800}' "${RECORD}" > /dev/null \
    && grep -q -E "^ps -a --no-trunc --quiet --filter label=vscode\.e2e-owner=${OWNER} --filter label=com\.docker\.compose\.project=vscode-e2e-oidc-${OWNER} --filter label=com\.docker\.compose\.service=vscode " "${FAKE_DOCKER_LOG}"; then
    _pass "run-oidc-e2e_green_run_copies_the_picture_of_the_editor_with_its_record_and_removes_its_runner"
else
    _fail "run-oidc-e2e_green_run_copies_the_picture_of_the_editor_with_its_record_and_removes_its_runner" "exit ${STATUS}: $(_end "${OUTPUT}"); $(cat "${RECORD}" 2>&1); $(grep -E '^(ps|cp|rm|image) ' "${FAKE_DOCKER_LOG}")"
fi
# the same green run names the release it read, looks its image up on ghcr before the build, and builds with it
MANIFEST_LINE=$(grep -n -m 1 -F "manifest inspect ghcr.io/goauthentik/server:2026.8.7 " "${FAKE_DOCKER_LOG}" | cut -d: -f1)
BUILD_LINE=$(grep -n -m 1 -E "^compose .* build " "${FAKE_DOCKER_LOG}" | cut -d: -f1)
if [[ ${STATUS} -eq 0 && "${OUTPUT}" == *"==> Authentik 2026.8.7, the newest release"* && -n "${MANIFEST_LINE}" && -n "${BUILD_LINE}" \
    && ${MANIFEST_LINE} -lt ${BUILD_LINE} && $(grep -c -E "^manifest " "${FAKE_DOCKER_LOG}") -eq 1 \
    && $(grep -c -x "env of the build: AUTHENTIK_VERSION=2026.8.7" "${FAKE_DOCKER_LOG}") -ge 1 \
    && $(grep -c "^env of the build: " "${FAKE_DOCKER_LOG}") -eq $(grep -c -x "env of the build: AUTHENTIK_VERSION=2026.8.7" "${FAKE_DOCKER_LOG}") ]]; then
    _pass "run-oidc-e2e_green_run_builds_the_newest_authentik_release_after_its_image_was_found"
else
    _fail "run-oidc-e2e_green_run_builds_the_newest_authentik_release_after_its_image_was_found" "exit ${STATUS}: $(_end "${OUTPUT}"); $(grep -E '^(manifest|compose .* build|env of the build)' "${FAKE_DOCKER_LOG}")"
fi
# a release whose image ghcr does not hold yet, or a lookup that fails, stops the run before the build
for entry in "missing:release 2026.8.7 has no image on ghcr yet" "fail:could not be looked up on ghcr: Get"; do
    : > "${FAKE_DOCKER_LOG}"
    OUTPUT=$(env FAKE_MANIFEST="${entry%%:*}" timeout "${LIMIT}" bash "${ROOT}/tests/run-oidc-e2e.sh" 2>&1)
    STATUS=$?
    name="run-oidc-e2e_FAKE_MANIFEST_${entry%%:*}_stops_before_the_build"
    if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"${entry#*:}"* ]] && grep -q -E "^manifest inspect " "${FAKE_DOCKER_LOG}" \
        && ! grep -q -E "^compose .* (build|up|run) " "${FAKE_DOCKER_LOG}"; then
        _pass "${name}"
    else
        _fail "${name}" "exit ${STATUS}: $(_end "${OUTPUT}"); $(_log)"
    fi
done
for entry in "FAKE_CP=fail:could not be copied out" "FAKE_OIDC_RUNNER=none:left no test-runner" "FAKE_OIDC_RUNNER=fail:could not be listed"; do
    : > "${FAKE_DOCKER_LOG}"
    OUTPUT=$(env "${entry%%:*}" timeout "${LIMIT}" bash "${ROOT}/tests/run-oidc-e2e.sh" 2>&1)
    STATUS=$?
    name="run-oidc-e2e_${entry%%:*}"
    name="${name//[^A-Za-z0-9_-]/_}_is_red"
    if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"${entry#*:}"* && ! -e "${SCREENSHOT_DIR}/vscode-editor.json" ]]; then
        _pass "${name}"
    else
        _fail "${name}" "exit ${STATUS}: $(_end "${OUTPUT}")"
    fi
done
# a container of vscode that cannot be listed, or an image that cannot be
# inspected, leaves the picture with a record that is not current, and is red
for entry in "FAKE_APP=fail:the container of vscode could not be listed" "FAKE_INSPECT=fail:docker inspect of the container"; do
    : > "${FAKE_DOCKER_LOG}"
    OUTPUT=$(env "${entry%%:*}" timeout "${LIMIT}" bash "${ROOT}/tests/run-oidc-e2e.sh" 2>&1)
    STATUS=$?
    name="run-oidc-e2e_${entry%%:*}"
    name="${name//[^A-Za-z0-9_-]/_}_leaves_a_picture_that_is_not_current_and_is_red"
    if [[ ${STATUS} -ne 0 && -s "${SCREENSHOT_DIR}/vscode-editor.png" ]] \
        && jq -e --arg reason "${entry#*:}" '.current == false and any(.reasons[]; contains($reason))' "${RECORD}" > /dev/null; then
        _pass "${name}"
    else
        _fail "${name}" "exit ${STATUS}: $(_end "${OUTPUT}"); $(cat "${RECORD}" 2>&1)"
    fi
done
# a red test run copies nothing and removes its test-runner all the same
FAKE_TESTER=fail _runner run-oidc-e2e.sh
if [[ ${STATUS} -ne 0 && ! -e "${SCREENSHOT_DIR}/vscode-editor.png" ]] && ! grep -q -E '^cp ' "${FAKE_DOCKER_LOG}" \
    && grep -q -E "^rm -fv ${RUNNER_ID} " "${FAKE_DOCKER_LOG}"; then
    _pass "run-oidc-e2e_red_tests_copy_no_picture_and_remove_their_runner"
else
    _fail "run-oidc-e2e_red_tests_copy_no_picture_and_remove_their_runner" "exit ${STATUS}: $(_end "${OUTPUT}"); $(grep -E '^(cp|rm) ' "${FAKE_DOCKER_LOG}")"
fi
# a release lookup on a file that does not exist, or with a tag that names no
# version, stops the run before any docker call and names the address it asked
printf '[{"tag_name": "version/latest", "draft": false, "prerelease": false}]\n' > "${WORK}/authentik-release-no-version.json"
for entry in "a_missing_file:${WORK}/authentik-release-missing.json" "no_version:${WORK}/authentik-release-no-version.json"; do
    : > "${FAKE_DOCKER_LOG}"
    OUTPUT=$(env AUTHENTIK_RELEASES="file://${entry#*:}" timeout "${LIMIT}" bash "${ROOT}/tests/run-oidc-e2e.sh" 2>&1)
    STATUS=$?
    name="run-oidc-e2e_release_lookup_with_${entry%%:*}_stops_before_docker"
    if [[ ${STATUS} -ne 0 && ! -s "${FAKE_DOCKER_LOG}" && "${OUTPUT}" == *"file://${entry#*:}"* ]]; then
        _pass "${name}"
    else
        _fail "${name}" "exit ${STATUS}: $(_end "${OUTPUT}"); $(_log)"
    fi
done
# tests/authentik-release.py against a server on 127.0.0.1 that records the headers it receives (tests/authentik-release-test.py)
if CASES=$(timeout "${LIMIT}" python3 "${ROOT}/tests/authentik-release-test.py" --list 2>&1) && [[ -n "${CASES}" ]]; then
    for case in ${CASES}; do
        if OUTPUT=$(timeout "${LIMIT}" python3 "${ROOT}/tests/authentik-release-test.py" "${case}" 2>&1); then
            _pass "authentik-release_${case}"
        else
            _fail "authentik-release_${case}" "$(_end "${OUTPUT}")"
        fi
    done
else
    _fail "authentik-release_cases_are_listed" "$(_end "${CASES}")"
fi

# tests/screenshot-provenance.py on a repository of its own, with the fake
# docker: a record is current only with unchanged inputs, a container id of 64
# hex digits and an image id of sha256: and 64 hex digits; two edits of one
# changed file give two records; secrets are never read
PROVENANCE="${ROOT}/tests/screenshot-provenance.py"
SOURCE="${WORK}/provenance-source"
mkdir -p "${SOURCE}"
git -C "${SOURCE}" init -q
printf 'one\n' > "${SOURCE}/app.txt"
printf 'the test\n' > "${SOURCE}/test.py"
git -C "${SOURCE}" add app.txt test.py
git -C "${SOURCE}" -c user.name=probe -c user.email=probe@example.invalid commit -q -m probe
printf 'TOKEN=probe\n' > "${SOURCE}/.env"
printf 'png\n' > "${WORK}/frame.png"
FRAME="${WORK}/frame.json"
APP_ID=$(printf '%064d' 2)
_inputs() { (cd "${SOURCE}" && python3 "${PROVENANCE}" inputs "$1"); }
# _record <inputs> <container> [<failure>…]: the record of frame.png; sets RESULT
_record() {
    (cd "${SOURCE}" && python3 "${PROVENANCE}" record "${WORK}/frame.png" "$1" probe:reference "$2" test.py "${@:3}") > /dev/null
    RESULT=$?
}
printf 'two\n' > "${SOURCE}/app.txt"
_inputs "${WORK}/start-1.json"
_record "${WORK}/start-1.json" "${APP_ID}"
if [[ ${RESULT} -eq 0 ]] && jq -e --arg app "${APP_ID}" --arg id "sha256:$(printf '%064d' 3)" --arg two "$(sha256sum "${SOURCE}/app.txt" | cut -d' ' -f1)" \
        '.current == true and .reasons == [] and .container_id == $app and .image_id == $id and .image_reference == "probe:reference"
         and .inputs["app.txt"] == $two and (.inputs | has(".env") | not) and .inputs_changed == []' "${FRAME}" > /dev/null; then
    _pass "provenance_green_record_is_current"
else
    _fail "provenance_green_record_is_current" "exit ${RESULT}: $(cat "${FRAME}" 2>&1)"
fi
STATUS_BEFORE=$(git -C "${SOURCE}" status --porcelain)
printf 'twO\n' > "${SOURCE}/app.txt"
_inputs "${WORK}/start-2.json"
if [[ "$(git -C "${SOURCE}" status --porcelain)" == "${STATUS_BEFORE}" ]] \
    && jq -e -n --slurpfile one "${WORK}/start-1.json" --slurpfile two "${WORK}/start-2.json" \
        '$one[0].combined != $two[0].combined and $one[0].files["app.txt"] != $two[0].files["app.txt"]' > /dev/null; then
    _pass "provenance_a_byte_changed_in_a_changed_file_gives_another_record"
else
    _fail "provenance_a_byte_changed_in_a_changed_file_gives_another_record" "$(cat "${WORK}/start-1.json" "${WORK}/start-2.json" 2>&1)"
fi
_inputs "${WORK}/start-3.json"
printf 'three\n' > "${SOURCE}/app.txt"
_record "${WORK}/start-3.json" "${APP_ID}"
if [[ ${RESULT} -ne 0 && -s "${WORK}/frame.png" ]] \
    && jq -e '.current == false and .inputs_changed == ["app.txt"] and any(.reasons[]; contains("the inputs changed during the run"))' "${FRAME}" > /dev/null; then
    _pass "provenance_inputs_changed_during_the_run_are_not_current_and_red"
else
    _fail "provenance_inputs_changed_during_the_run_are_not_current_and_red" "exit ${RESULT}: $(cat "${FRAME}" 2>&1)"
fi
_inputs "${WORK}/start-4.json"
for entry in "fail:docker inspect of the container" "short:which is no sha256: id"; do
    FAKE_INSPECT="${entry%%:*}" _record "${WORK}/start-4.json" "${APP_ID}"
    if [[ ${RESULT} -ne 0 ]] && jq -e --arg reason "${entry#*:}" '.current == false and .image_id == null and any(.reasons[]; contains($reason))' "${FRAME}" > /dev/null; then
        _pass "provenance_image_inspect_${entry%%:*}_is_not_current_and_red"
    else
        _fail "provenance_image_inspect_${entry%%:*}_is_not_current_and_red" "exit ${RESULT}: $(cat "${FRAME}" 2>&1)"
    fi
done
_record "${WORK}/start-4.json" "0123456789ab"
if [[ ${RESULT} -ne 0 ]] && jq -e '.current == false and .container_id == null and .image_id == null' "${FRAME}" > /dev/null; then
    _pass "provenance_short_container_id_is_rejected"
else
    _fail "provenance_short_container_id_is_rejected" "exit ${RESULT}: $(cat "${FRAME}" 2>&1)"
fi
_record "${WORK}/start-4.json" "${APP_ID}" "the container could not be listed"
if [[ ${RESULT} -ne 0 ]] && jq -e '.current == false and .reasons == ["the container could not be listed"]' "${FRAME}" > /dev/null; then
    _pass "provenance_failed_observation_of_the_runner_is_not_current_and_red"
else
    _fail "provenance_failed_observation_of_the_runner_is_not_current_and_red" "exit ${RESULT}: $(cat "${FRAME}" 2>&1)"
fi
# the browser and the viewport of a record: a phone frame names 400x800 and the
# browser its caller gives, a record without them names 1280x800 and chromium,
# and a missing or invalid value is refused with exit 2 and no record
_record "${WORK}/start-4.json" "${APP_ID}" --viewport 400x800 --browser firefox
if [[ ${RESULT} -eq 0 ]] && jq -e '.current == true and .viewport == {"width": 400, "height": 800} and .browser == "firefox"' "${FRAME}" > /dev/null; then
    _pass "provenance_phone_frame_records_its_viewport_and_browser"
else
    _fail "provenance_phone_frame_records_its_viewport_and_browser" "exit ${RESULT}: $(cat "${FRAME}" 2>&1)"
fi
_record "${WORK}/start-4.json" "${APP_ID}"
if [[ ${RESULT} -eq 0 ]] && jq -e '.viewport == {"width": 1280, "height": 800} and .browser == "chromium"' "${FRAME}" > /dev/null; then
    _pass "provenance_record_without_viewport_and_browser_names_1280x800_and_chromium"
else
    _fail "provenance_record_without_viewport_and_browser_names_1280x800_and_chromium" "exit ${RESULT}: $(cat "${FRAME}" 2>&1)"
fi
for entry in "viewport_with_a_colon:--viewport 400:800" "viewport_of_width_zero:--viewport 0x800" "viewport_without_its_value:--viewport" \
    "unknown_browser:--browser safari" "browser_without_its_value:--browser --viewport 400x800"; do
    rm -f "${FRAME}"
    # shellcheck disable=SC2086 # the options of the entry are words of their own
    _record "${WORK}/start-4.json" "${APP_ID}" ${entry#*:}
    if [[ ${RESULT} -eq 2 && ! -e "${FRAME}" ]]; then
        _pass "provenance_${entry%%:*}_is_refused"
    else
        _fail "provenance_${entry%%:*}_is_refused" "exit ${RESULT}: $(cat "${FRAME}" 2>&1)"
    fi
done
# the hash and the warning count only where the command that printed them ended
# with 0: a hash run or a compose logs that failed after a plausible output is red
_runner run-e2e.sh
if [[ ${STATUS} -eq 0 && "${OUTPUT}" == *"PASS  open_warns_in_the_log"* && "${OUTPUT}" != *"FAIL  hash_for_the_test"* ]]; then
    _pass "run-e2e_takes_the_hash_and_the_warning_of_commands_that_succeeded"
else
    _fail "run-e2e_takes_the_hash_and_the_warning_of_commands_that_succeeded" "exit ${STATUS}: $(grep -E 'hash_for_the_test|open_warns' <<< "${OUTPUT}")"
fi
for entry in "FAKE_HASH=fail:hash_for_the_test: docker run ended with 1" "FAKE_LOGS=fail:open_warns_in_the_log: docker compose logs ended with 1"; do
    : > "${FAKE_DOCKER_LOG}"
    OUTPUT=$(env "${entry%%:*}" timeout "${LIMIT}" bash "${ROOT}/tests/run-e2e.sh" 2>&1)
    STATUS=$?
    if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"FAIL  ${entry#*:}"* ]]; then
        _pass "run-e2e_${entry%%=*}_fail_with_a_plausible_output_is_red"
    else
        _fail "run-e2e_${entry%%=*}_fail_with_a_plausible_output_is_red" "exit ${STATUS}: $(grep -E 'hash_for_the_test|open_warns' <<< "${OUTPUT}")"
    fi
done

# tests/production-config.py creates its gateway container without a name and
# with both labels, and uses and removes it by the id docker run printed; a
# create that fails or prints no id removes nothing, a removal that fails fails
# it. The admin API of the gateway is a local responder with the answers the
# script expects of Kong, so the readiness loop of the script ends at once.
mkdir -p "${WORK}/kong/routes"
echo '{}' > "${WORK}/kong/status"
echo '{"hosts":["code.example.org"]}' > "${WORK}/kong/routes/vscode"
echo '{"hosts":["code.example.org"]}' > "${WORK}/kong/routes/acme-dummy"
echo '{"data":[{"name":"acme","config":{"domains":["code.example.org"],"account_email":"ops@example.org"}}]}' > "${WORK}/kong/plugins"
cat > "${WORK}/responder.py" << 'RESPONDER'
import functools, http.server, signal, sys
# ends by itself after ten minutes, also when the test that started it is killed
signal.alarm(600)
class Quiet(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *args):
        pass
server = http.server.HTTPServer(("127.0.0.1", 0), functools.partial(Quiet, directory=sys.argv[1]))
with open(sys.argv[2] + ".tmp", "w") as port:
    port.write(f"127.0.0.1:{server.server_address[1]}\n")
__import__("os").replace(sys.argv[2] + ".tmp", sys.argv[2])
server.serve_forever()
RESPONDER
python3 "${WORK}/responder.py" "${WORK}/kong" "${WORK}/port" &
RESPONDER=$!
trap 'kill "${RESPONDER}" 2> /dev/null; rm -rf "${WORK}"' EXIT
# the responder writes its port once it listens; at most 10 s on a loaded machine
for _ in $(seq 1 100); do
    [[ -s "${WORK}/port" ]] && break
    sleep 0.1
done
export FAKE_PORT_FILE="${WORK}/port"
# every case starts with a container of another invocation, which no run removes
_production_reset() {
    : > "${FAKE_DOCKER_LOG}"
    printf 'feedfacefeedfacefeedfacefeedface %064d\n' 7 > "${FAKE_DOCKER_LOG}.created"
}
_production() {
    _production_reset
    OUTPUT=$(cd "${ROOT}" && FAKE_REAL_CONFIG=1 timeout "${LIMIT}" python3 "${ROOT}/tests/production-config.py" 2>&1)
    STATUS=$?
}
# the label vscode.production-run of the created container was the one the
# removal listed, and only the container of this run was removed
_listed_its_run() {
    local run
    run=$(grep -o -E '^run -d .*--label vscode\.production-run=[0-9a-f]{32} ' "${FAKE_DOCKER_LOG}" | grep -o -E '[0-9a-f]{32} $')
    [[ -n "${run}" ]] && grep -q -E "^ps -a --no-trunc --quiet --filter label=vscode\.production-run=${run% } " "${FAKE_DOCKER_LOG}" \
        && ! grep -q -E "^rm .*$(printf '%064d' 7)" "${FAKE_DOCKER_LOG}"
}
ID=$(printf '%064d' 9)
_production
if [[ ${STATUS} -eq 0 && "${OUTPUT}" == *"PASS  acme_account_email"* ]] \
    && grep -q -E "^run -d --label claude.machine-run=${PACTA_LOCK_HOLDER_MACHINE:-} --label vscode.e2e-owner=${OWNER} --label vscode.production-run=[0-9a-f]{32} " "${FAKE_DOCKER_LOG}" \
    && ! grep -q -E '^(run|rm|port|logs) .*vscode-production-config-test' "${FAKE_DOCKER_LOG}" && ! grep -q -E '^run .*--name ' "${FAKE_DOCKER_LOG}" \
    && grep -q -E "^port ${ID} 8001 " "${FAKE_DOCKER_LOG}" && _listed_its_run \
    && [[ "$(grep -E '^rm ' "${FAKE_DOCKER_LOG}" | cut -d' ' -f1-3)" == "rm -fv ${ID}" ]]; then
    _pass "production_config_addresses_its_container_by_the_id_it_created"
else
    _fail "production_config_addresses_its_container_by_the_id_it_created" "exit ${STATUS}: $(_end "${OUTPUT}"); $(grep -E '^(run|rm|port|logs|ps) ' "${FAKE_DOCKER_LOG}")"
fi
# the listing by the run label fails or prints a line that is no id: the run
# fails, and the container whose id docker run printed is removed all the same
for mode in fail short; do
    FAKE_RUN_LEFTOVER="${mode}" _production
    if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"FAIL  containers_listed: "* && "${OUTPUT}" == *"PASS  acme_account_email"* ]] \
        && [[ "$(grep -E '^rm ' "${FAKE_DOCKER_LOG}" | cut -d' ' -f1-3)" == "rm -fv ${ID}" ]]; then
        _pass "production_config_fails_when_the_listing_of_its_run_is_${mode}"
    else
        _fail "production_config_fails_when_the_listing_of_its_run_is_${mode}" "exit ${STATUS}: $(_end "${OUTPUT}"); $(grep -E '^(rm|ps) ' "${FAKE_DOCKER_LOG}")"
    fi
done
# interrupted after docker run created the container and before it printed its
# id: the cleanup finds the container by the label of its run and removes it;
# the four renders of the real compose before docker run take some seconds, the
# fake docker run waits 60 s after the creation, and the signal comes at 20 s
_production_reset
OUTPUT=$(cd "${ROOT}" && FAKE_RUN_HANG=created FAKE_REAL_CONFIG=1 timeout --preserve-status -s TERM 20 python3 "${ROOT}/tests/production-config.py" 2>&1)
STATUS=$?
if [[ ${STATUS} -ne 0 ]] && ! grep -q -E '^port ' "${FAKE_DOCKER_LOG}" && _listed_its_run \
    && [[ "$(grep -E '^rm ' "${FAKE_DOCKER_LOG}" | cut -d' ' -f1-3)" == "rm -fv ${ID}" ]]; then
    _pass "production_config_interrupted_before_the_id_removes_its_container_by_its_run_label_and_exits_${STATUS}"
else
    _fail "production_config_interrupted_before_the_id_removes_its_container_by_its_run_label" "exit ${STATUS}: $(_end "${OUTPUT}"); $(grep -E '^(rm|ps|port) ' "${FAKE_DOCKER_LOG}"); created: $(cat "${FAKE_DOCKER_LOG}.created")"
fi
for mode in taken noid; do
    FAKE_CREATE="${mode}" _production
    if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"FAIL  gateway_starts"* ]] && ! grep -q -E '^rm ' "${FAKE_DOCKER_LOG}"; then
        _pass "production_config_removes_nothing_after_a_${mode}_create"
    else
        _fail "production_config_removes_nothing_after_a_${mode}_create" "exit ${STATUS}: $(_end "${OUTPUT}"); $(grep -E '^rm ' "${FAKE_DOCKER_LOG}")"
    fi
done
FAKE_CONTAINER_RM=fail _production
if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"FAIL  container_removed: the container ${ID} could not be removed"* ]]; then
    _pass "production_config_fails_when_its_container_cannot_be_removed"
else
    _fail "production_config_fails_when_its_container_cannot_be_removed" "exit ${STATUS}: $(_end "${OUTPUT}")"
fi
# interrupted while it waits for the gateway (no responder answers here): the
# signal handler ends the script through its cleanup, which removes the
# container by its id; 20 s covers the four renders of the real compose before
# the gateway starts, also on a loaded machine, and is far below the 90 s it
# would wait
_production_reset
OUTPUT=$(cd "${ROOT}" && env -u FAKE_PORT_FILE FAKE_REAL_CONFIG=1 timeout --preserve-status -s TERM 20 python3 "${ROOT}/tests/production-config.py" 2>&1)
STATUS=$?
if [[ ${STATUS} -ne 0 ]] && [[ "$(grep -E '^rm ' "${FAKE_DOCKER_LOG}" | cut -d' ' -f1-3)" == "rm -fv ${ID}" ]]; then
    _pass "production_config_interrupted_removes_its_container_and_exits_${STATUS}"
else
    _fail "production_config_interrupted_removes_its_container" "exit ${STATUS}: $(_end "${OUTPUT}"); $(grep -E '^(run|rm) ' "${FAKE_DOCKER_LOG}")"
fi

# tests/run-e2e.sh interrupted while the Argon2 hash is made: its end finds the
# containers of the run by the owner and the run label and removes them by id,
# keeps the status of the interruption, and removes the stack; a removal that
# fails there turns a green run red
: > "${FAKE_DOCKER_LOG}"
OUTPUT=$(FAKE_HASH=hang FAKE_RUNNER_LEFTOVER=one timeout --preserve-status -s TERM 10 bash "${ROOT}/tests/run-e2e.sh" password 2>&1)
STATUS=$?
if [[ ${STATUS} -eq 143 ]] && grep -q -E "^ps -a --no-trunc --quiet --filter label=vscode.e2e-owner=${OWNER} --filter label=vscode.e2e-runner=${OWNER}-" "${FAKE_DOCKER_LOG}" \
    && grep -q -E "^rm -fv $(printf '%064d' 6) " "${FAKE_DOCKER_LOG}" && [[ $(_downs) -eq 2 ]]; then
    _pass "run-e2e_interrupted_during_the_hash_removes_its_containers_and_stack_and_exits_143"
else
    _fail "run-e2e_interrupted_during_the_hash_removes_its_containers_and_stack_and_exits_143" "exit ${STATUS}: $(_end "${OUTPUT}"); $(_log)"
fi
for setting in FAKE_RUNNER_LEFTOVER=fail "FAKE_RUNNER_LEFTOVER=one FAKE_CONTAINER_RM=fail"; do
    : > "${FAKE_DOCKER_LOG}"
    OUTPUT=$(env ${setting} timeout "${LIMIT}" bash "${ROOT}/tests/run-e2e.sh" 2>&1)
    STATUS=$?
    name="run-e2e_green_run_fails_when_${setting// /_}"
    name="${name//[^A-Za-z0-9_-]/_}"
    if [[ ${STATUS} -eq 1 && "${OUTPUT}" == *"FAIL  the containers of this run could not be removed"* ]]; then
        _pass "${name}"
    else
        _fail "${name}" "exit ${STATUS}: $(_end "${OUTPUT}")"
    fi
done

# the rendered stacks: every service carries the owner label and the label of
# the machine queue, none names the published mwaeckerlin/vscode, and every
# service runs unprivileged. An explicit user decides alone and is neither 0,
# 0:<group>, root nor root:<group>; only a service without one inherits the
# USER of the final stage of its Dockerfile, inline or from the repository,
# which is not root either; the image under test without a user is the one
# exception, it runs the Docker daemon as root, privileged, as
# tests/e2e/docker-compose.yml explains.
# _final_user <Dockerfile>: the USER of its final stage, empty where that stage
# sets none or the file cannot be read
_final_user() {
    local line user=""
    while IFS= read -r line; do
        if [[ "${line}" =~ ^[[:space:]]*FROM[[:space:]] ]]; then
            user=""
        elif [[ "${line}" =~ ^[[:space:]]*USER[[:space:]]+([^[:space:]]+) ]]; then
            user="${BASH_REMATCH[1]}"
        fi
    done < "$1"
    printf '%s' "${user}"
}
# _root <user>: the user is root, by name or by id, with any group
_root() { [[ "$1" == root || "$1" == root:* || "$1" == 0 || "$1" == 0:* ]]; }
# _measured: prints what the rendered stack on stdin breaks of the contract,
# one finding per line; fails when a measurement of its JSON fails, so a
# missing or broken jq counts as no measurement and never as no finding
_measured() {
    local rendered findings unlabelled finding user
    rendered=$(cat)
    if ! findings=$(jq -r --arg owner "${OWNER}" '
        def root: . == "root" or . == "0" or startswith("0:") or startswith("root:");
        def final_user: split("\n") | ((map(test("^\\s*FROM\\s"; "i")) | indices(true) | last) // -1) as $from
            | .[($from + 1):] | map(capture("^\\s*USER\\s+(?<u>\\S+)"; "i").u // empty) | last // "";
        .services | to_entries[] | .key as $name | .value |
        (if .labels["claude.machine-run"] != "probe-run" or .labels["vscode.e2e-owner"] != $owner then "\($name): without both labels" else empty end),
        (if ((.image // "") | startswith("mwaeckerlin/vscode")) then "\($name): names \(.image)" else empty end),
        (if .user != null then
            (if ((.user | tostring) as $u | $u != "" and ($u | root | not)) then empty else "\($name): user «\(.user)» is root" end)
         elif .image == "probe:vscode" then empty
         elif .build.dockerfile_inline != null then
            ((.build.dockerfile_inline | final_user) as $u
             | if $u != "" and ($u | root | not) then empty else "\($name): the final stage of its inline Dockerfile has USER «\($u)»" end)
         elif .build.context != null then "build:\(.build.context)/\(.build.dockerfile // "Dockerfile")"
         else "\($name): runs \(.image) without a user of its own" end)' <<< "${rendered}"); then
        echo "the services could not be measured"
        return 1
    fi
    # every volume and network, the default ones included, carries both labels
    if ! unlabelled=$(jq -r --arg owner "${OWNER}" '["volumes", "networks"][] as $kind | .[$kind] // {} | to_entries[]
            | select(.value.labels["vscode.e2e-owner"] != $owner or .value.labels["claude.machine-run"] != "probe-run") | "\($kind)/\(.key): without both labels"' <<< "${rendered}"); then
        echo "the volumes and networks could not be measured"
        return 1
    fi
    [[ -z "${unlabelled}" ]] || echo "${unlabelled}"
    # a service without a user built from a Dockerfile of the repository
    while IFS= read -r finding; do
        [[ -z "${finding}" ]] && continue
        if [[ "${finding}" == build:* ]]; then
            user=$(_final_user "${finding#build:}" 2> /dev/null)
            if [[ -z "${user}" ]] || _root "${user}"; then
                echo "${finding#build:}: the final stage has USER «${user}»"
            fi
        else
            echo "${finding}"
        fi
    done <<< "${findings}"
}
# _rendered <file>: _measured on the stack of the file as compose renders it
_rendered() {
    local rendered
    if ! rendered=$(env E2E_OWNER="${OWNER}" E2E_IMAGE_VSCODE=probe:vscode E2E_IMAGE_TESTER=probe:tester E2E_IMAGE_AUTHENTIK=probe:authentik \
            E2E_IMAGE_RUNNER=probe:runner PACTA_LOCK_HOLDER_MACHINE=probe-run VS_AUTHENTIK_ADMIN_PASSWORD=probe VS_OIDC_CLIENT_SECRET=probe \
            VS_USER_PASSWORD=probe AUTHENTIK_VERSION=probe "${REAL_DOCKER}" compose -f "${ROOT}/$1" --profile tester --profile runner config --format json 2> /dev/null); then
        echo "docker compose config failed on $1"
        return 1
    fi
    _measured <<< "${rendered}"
}
for file in tests/e2e/docker-compose.yml tests/e2e-oidc/docker-compose.yml; do
    name="${file//\//_}"
    if ! FINDINGS=$(_rendered "${file}"); then
        _fail "${name}_services_carry_both_labels_name_no_published_tag_and_run_unprivileged" "${FINDINGS}"
    elif [[ -n "${FINDINGS}" ]]; then
        _fail "${name}_services_carry_both_labels_name_no_published_tag_and_run_unprivileged" "$(paste -sd ';' <<< "${FINDINGS}")"
    else
        _pass "${name}_services_carry_both_labels_name_no_published_tag_and_run_unprivileged"
    fi
done
# a jq that fails without output is no measurement: the contract fails
mkdir -p "${WORK}/broken-jq"
printf '#!/usr/bin/env bash\nexit 5\n' > "${WORK}/broken-jq/jq"
chmod +x "${WORK}/broken-jq/jq"
if FINDINGS=$(PATH="${WORK}/broken-jq:${PATH}" _rendered tests/e2e/docker-compose.yml); then
    _fail "rendered_contract_fails_when_jq_fails" "the contract passed with «${FINDINGS}»"
else
    _pass "rendered_contract_fails_when_jq_fails"
fi
# the user rule on rendered stacks of one service: helper Dockerfiles whose final
# stage runs as 1000:1000, ends with USER root after USER app, or sets no USER
# in its final stage after an earlier stage set one
mkdir -p "${WORK}/helper" "${WORK}/helper-late-root" "${WORK}/helper-stages"
printf 'FROM alpine\nUSER 1000:1000\n' > "${WORK}/helper/Dockerfile"
printf 'FROM alpine\nUSER app\nRUN true\nUSER root\n' > "${WORK}/helper-late-root/Dockerfile"
printf 'FROM alpine AS build\nUSER app\nFROM alpine\nRUN true\n' > "${WORK}/helper-stages/Dockerfile"
_fixture() {
    jq -n --arg owner "${OWNER}" --argjson service "$1" '{services: {probe: ($service + {labels: {"claude.machine-run": "probe-run", "vscode.e2e-owner": $owner}})}}'
}
for entry in \
    "red|explicit_0:0_over_a_non_root_helper|{\"image\":\"probe:helper\",\"user\":\"0:0\",\"build\":{\"context\":\"${WORK}/helper\"}}" \
    "red|explicit_root_on_the_image_under_test|{\"image\":\"probe:vscode\",\"user\":\"root\"}" \
    "red|inline_USER_root:100|{\"image\":\"probe:helper\",\"build\":{\"context\":\"${WORK}/helper\",\"dockerfile_inline\":\"FROM alpine\\nUSER root:100\\n\"}}" \
    "red|inline_later_final_USER_root|{\"image\":\"probe:helper\",\"build\":{\"context\":\"${WORK}/helper\",\"dockerfile_inline\":\"FROM alpine\\nUSER app\\nUSER root\\n\"}}" \
    "red|Dockerfile_later_final_USER_root|{\"image\":\"probe:helper\",\"build\":{\"context\":\"${WORK}/helper-late-root\"}}" \
    "red|Dockerfile_final_stage_without_USER|{\"image\":\"probe:helper\",\"build\":{\"context\":\"${WORK}/helper-stages\"}}" \
    "red|foreign_image_without_user|{\"image\":\"alpine\"}" \
    "green|explicit_non_root_user|{\"image\":\"alpine\",\"user\":\"1000:1000\"}" \
    "green|explicit_non_root_user_over_a_root_helper|{\"image\":\"probe:helper\",\"user\":\"app\",\"build\":{\"context\":\"${WORK}/helper-late-root\"}}" \
    "green|inherited_non_root_Dockerfile_USER|{\"image\":\"probe:helper\",\"build\":{\"context\":\"${WORK}/helper\"}}" \
    "green|inherited_non_root_inline_USER|{\"image\":\"probe:helper\",\"build\":{\"context\":\"${WORK}/helper\",\"dockerfile_inline\":\"FROM alpine\\nUSER app\\n\"}}" \
    "green|image_under_test_without_user|{\"image\":\"probe:vscode\"}"; do
    IFS='|' read -r expected name service <<< "${entry}"
    name="user_rule_${name//:/_}_is_${expected}"
    if ! FINDINGS=$(_fixture "${service}" | _measured); then
        _fail "${name}" "no measurement: ${FINDINGS}"
    elif [[ ( "${expected}" == red && -n "${FINDINGS}" ) || ( "${expected}" == green && -z "${FINDINGS}" ) ]]; then
        _pass "${name}"
    else
        _fail "${name}" "findings «${FINDINGS}»"
    fi
done

# _second_signal <name> <hang words> [--no-lock] <command>…: TERM reaches the
# command at SIGNAL_FIRST (5 s) while the fake call with the hang words waits
# (FAKE_HANG_SECONDS, 8 s), and its whole process group at SIGNAL_SECOND (12 s)
# while the first removal after that call runs (FAKE_SLOW_SECONDS, 10 s);
# FAKE_HANG and FAKE_SLOW_CLEANUP of the fake. The inner timeout, with
# --foreground, sends the first TERM to the command alone; the outer one owns
# the group and sends the second, as a timeout that has signalled its group
# passes no further signal on. The margins cover a slow start of the command on
# a loaded machine. The case passes when the second TERM changed nothing: the
# removal ran when it came, the lock of the command is held during the removal
# (not checked with --no-lock, for a command without a lock), the removal ends,
# the command ends with 143 after it, and the lock is free afterwards
_second_signal() {
    local name="$1" hang="$2" marks="${WORK}/signal-$1" locks="${WORK}/signal-locks-$1" pid status lock held="" start ended=no
    local first="${SIGNAL_FIRST:-5}" second="${SIGNAL_SECOND:-12}" locking=yes
    shift 2
    if [[ "${1:-}" == --no-lock ]]; then
        locking=""
        shift
    fi
    mkdir -p "${marks}" "${locks}"
    : > "${FAKE_DOCKER_LOG}"
    start=$(date +%s%N)
    (cd "${ROOT}" && exec env FAKE_HANG="${hang}" FAKE_SLOW_CLEANUP="${marks}" E2E_LOCK_DIR="${locks}" \
        timeout --preserve-status -s TERM "${second}" timeout --foreground --preserve-status -s TERM "${first}" "$@") > "${marks}/output" 2>&1 &
    pid=$!
    for _ in $(seq 1 $(( second * 10 ))); do
        [[ -e "${marks}/started" ]] && break
        sleep 0.1
    done
    lock=$(printf '%s\n' "${locks}"/*.lock)
    if [[ -z "${locking}" ]]; then
        held=unchecked
    elif [[ -e "${marks}/started" && ! -e "${marks}/ended" ]] && ! flock -n "${lock}" true; then
        held=yes
    fi
    wait "${pid}"
    status=$?
    [[ -e "${marks}/ended" ]] && ended=yes
    if [[ -n "${held}" && "${ended}" == yes && ${status} -eq 143 ]] \
        && (( $(< "${marks}/started") - start < second * 1000000000 && $(< "${marks}/ended") - start > second * 1000000000 )) \
        && { [[ -z "${locking}" ]] || flock -n "${lock}" true; }; then
        _pass "${name}_ends_its_cleanup_and_keeps_the_lock_through_a_second_signal"
    else
        _fail "${name}_ends_its_cleanup_and_keeps_the_lock_through_a_second_signal" \
            "exit ${status}, lock held during the removal: ${held:-no}, removal ended: ${ended}; $(tail -c 300 "${marks}/output")"
    fi
}
# the audit while its image is built, run-e2e.sh while the Argon2 hash is made
# and with a container of the run left, and run-oidc-e2e.sh while its tests run
_second_signal audit "--build-context" bash tests/audit.sh
_second_signal run-e2e "--entrypoint node" env FAKE_RUNNER_LEFTOVER=one bash tests/run-e2e.sh password
_second_signal run-oidc-e2e "test-runner" bash tests/run-oidc-e2e.sh
# tests/production-config.py while it asks for the port of its gateway; it holds
# no lock, and its four renders of the real compose come first, so its signals
# come later
FAKE_HANG_SECONDS=30 FAKE_SLOW_SECONDS=25 SIGNAL_FIRST=20 SIGNAL_SECOND=35 \
    _second_signal production-config "port" --no-lock env FAKE_REAL_CONFIG=1 python3 tests/production-config.py

echo ""
echo "==> Ownership contract results: ${PASS} passed, ${FAIL} failed"
if [[ ${FAIL} -gt 0 ]]; then
    echo "==> Failed contracts: ${FAILED_NAMES[*]}"
    exit 1
fi
