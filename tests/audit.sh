#!/usr/bin/env bash
# Audit of the Python packages of the browser suite of tests/e2e-oidc with
# pip-audit in a throwaway container: tests/e2e-oidc/runner/requirements.txt,
# as pip resolves it at the time of the audit. The image of vscode carries no
# Python package of its own. build/audit/ keeps the complete JSON report, the
# messages and the exit status. The audit image has a tag of this checkout and
# is removed at the end with its containers, also after INT or TERM; a removal
# that fails turns a passed audit red, a failed audit keeps its status.
# Usage: npm run test:audit
set -uo pipefail
cd "$(dirname "$0")/.."
source tests/stack.sh

AUDIT_IMAGE="vscode-audit:${E2E_OWNER}"
OUT=build/audit
RUN="audit-$$"
LABELS=(--label "claude.machine-run=${PACTA_LOCK_HOLDER_MACHINE:-}" --label "${E2E_LABEL}=${E2E_OWNER}" --label "vscode.e2e-run=${RUN}")

# containers_down: removes the containers of this audit, found by the owner and
# the label of the run alone, by their ids; a listing that fails, a line that is
# no id and a removal that fails all fail
containers_down() {
    local listing id
    listing=$(docker ps -a --no-trunc --quiet --filter "label=${E2E_LABEL}=${E2E_OWNER}" --filter "label=vscode.e2e-run=${RUN}") || return 1
    for id in ${listing}; do
        [[ "${id}" =~ ^[0-9a-f]{64}$ ]] || return 1
        docker rm -fv "${id}" > /dev/null || return 1
    done
}
finish() {
    local status="$1"
    # no second run of finish, and a further INT or TERM neither ends the
    # cleanup nor frees the lock before it ended
    trap - EXIT
    trap '' INT TERM
    if ! containers_down; then
        echo "==> Audit results: the containers of the audit ${RUN} could not be removed" >&2
        [[ ${status} -ne 0 ]] || status=1
    fi
    if ! images_down "${AUDIT_IMAGE}"; then
        echo "==> Audit results: the audit image ${AUDIT_IMAGE} could not be removed" >&2
        [[ ${status} -ne 0 ]] || status=1
    fi
    exit "${status}"
}

stack_lock audit
trap 'finish $?' EXIT
trap 'finish 130' INT
trap 'finish 143' TERM

mkdir -p "${OUT}"
rm -f "${OUT}"/*.json "${OUT}"/*.log "${OUT}"/*.status
echo "==> Audit: pip-audit over tests/e2e-oidc/runner/requirements.txt"
if ! docker build --quiet --build-context runner=tests/e2e-oidc/runner -f tests/audit/Dockerfile -t "${AUDIT_IMAGE}" tests/audit > /dev/null; then
    echo "==> Audit results: the audit image could not be built"
    exit 1
fi
docker run --rm "${LABELS[@]}" "${AUDIT_IMAGE}" pip-audit --format json --progress-spinner off -r browser.txt \
    > "${OUT}/browser.json" 2> "${OUT}/browser.log"
STATUS=$?
echo "${STATUS}" > "${OUT}/browser.status"
# pip-audit ends with 1 where it found a vulnerability; a report counts only when it is JSON
if ! jq -e '.dependencies | type == "array"' "${OUT}/browser.json" > /dev/null 2>&1; then
    echo "  FAIL  browser: no report, pip-audit ended with ${STATUS}: $(tail -c 400 "${OUT}/browser.log")"
    exit 1
elif [[ ${STATUS} -ne 0 ]]; then
    echo "  FAIL  browser: $(jq -r '[.dependencies[] | select(.vulns | length > 0) | "\(.name) \(.version): \([.vulns[].id] | join(","))"] | join("; ")' "${OUT}/browser.json")"
    exit 1
fi
# a package pip-audit skipped, such as one it could not find, was not audited
if ! SKIPPED=$(jq -r '[.dependencies[] | select(has("skip_reason")) | "\(.name): \(.skip_reason)"] | join("; ")' "${OUT}/browser.json"); then
    echo "  FAIL  browser: the report could not be read"
    exit 1
elif [[ -n "${SKIPPED}" ]]; then
    echo "  FAIL  browser: not audited: ${SKIPPED}"
    exit 1
fi
echo "  PASS  browser: $(jq '.dependencies | length' "${OUT}/browser.json") packages without a known vulnerability"
echo "==> Audit results in ${OUT}/"
