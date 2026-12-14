#!/usr/bin/env bash
# Run the OIDC e2e suite: Authentik with its database, an oauth2-proxy,
# mwaeckerlin/reverse-proxy with OIDC_AUTH and mwaeckerlin/vscode with
# AUTH=none; Playwright signs in through Authentik in Chromium and Firefox.
# The image under test is built here under the tag of this checkout
# (tests/stack.sh); mwaeckerlin/reverse-proxy is the local image, or the one of
# Docker Hub where none is local. Every secret of the stack is generated here
# for this run only.
# Usage: bash tests/run-oidc-e2e.sh [pytest-args...]
set -euo pipefail

COMPOSE="tests/e2e-oidc/docker-compose.yml"
cd "$(dirname "$0")/.."
AUTHENTIK_VERSION=$(python3 tests/authentik-release.py)
export AUTHENTIK_VERSION
echo "==> Authentik ${AUTHENTIK_VERSION}, the newest release"
# where a green run leaves the picture of the signed-in editor and its record
SCREENSHOT_DIR="${SCREENSHOT_DIR:-build/screenshots}"
# the project, the images and the lock of this checkout (tests/stack.sh)
source tests/stack.sh
stack_use vscode-e2e-oidc vscode authentik runner
STACK_COMPOSE=(docker compose -f "$COMPOSE" --profile runner)

VS_AUTHENTIK_SECRET_KEY=$(openssl rand -hex 32)
VS_AUTHENTIK_DB_PASSWORD=$(openssl rand -hex 24)
VS_AUTHENTIK_ADMIN_PASSWORD=$(openssl rand -hex 24)
VS_OIDC_CLIENT_SECRET=$(openssl rand -hex 32)
# the oauth2-proxy takes a cookie secret of exactly 16, 24 or 32 bytes
VS_OIDC_COOKIE_SECRET=$(openssl rand -hex 16)
VS_USER_PASSWORD=$(openssl rand -hex 16)
export VS_AUTHENTIK_SECRET_KEY VS_AUTHENTIK_DB_PASSWORD VS_AUTHENTIK_ADMIN_PASSWORD VS_OIDC_CLIENT_SECRET \
    VS_OIDC_COOKIE_SECRET VS_USER_PASSWORD

echo "==> Clean start (removing what an earlier run of this checkout left)..."
stack_start
# the stack and its images are removed at the end, also when the run failed; a
# removal that fails fails a successful run
trap stack_exit EXIT

# the inputs of the picture of the editor, before the build: the record of the
# picture compares them with those at the end
mkdir -p "${SCREENSHOT_DIR}"
rm -f "${SCREENSHOT_DIR}/vscode-editor.inputs.json"
python3 tests/screenshot-provenance.py inputs "${SCREENSHOT_DIR}/vscode-editor.inputs.json" \
    || echo "FAIL  the inputs of the picture of the editor could not be hashed"

# Authentik pushes the image of a release some time after it publishes the release
AUTHENTIK_IMAGE="ghcr.io/goauthentik/server:${AUTHENTIK_VERSION}"
if ! MANIFEST=$(docker manifest inspect "${AUTHENTIK_IMAGE}" 2>&1 > /dev/null); then
    if [[ "${MANIFEST,,}" == *"manifest unknown"* || "${MANIFEST,,}" == *"no such manifest"* ]]; then
        echo "FAIL  release ${AUTHENTIK_VERSION} has no image on ghcr yet: ${AUTHENTIK_IMAGE} does not exist"
    else
        echo "FAIL  ${AUTHENTIK_IMAGE} could not be looked up on ghcr: ${MANIFEST}"
    fi
    exit 1
fi

echo "==> Building test stack..."
docker compose -f "$COMPOSE" --profile runner build --quiet

echo "==> Starting Authentik, oauth2-proxy, reverse proxy and vscode..."
if ! UP_LOG=$(docker compose -f "$COMPOSE" up -d --remove-orphans 2>&1); then
    echo "FAIL: the stack did not start, so no test runs"
    echo "${UP_LOG}"
    exit 1
fi

echo "==> Running tests..."
EXIT=0
# the test-runner stays after the tests so the picture of the editor can be
# copied out; it carries a label of this run and goes by its id
RUN_LABEL="vscode.e2e-run=oidc-$$"
rm -f "${SCREENSHOT_DIR}/vscode-editor.png" "${SCREENSHOT_DIR}/vscode-editor.json"
COPIED=""
docker compose -f "$COMPOSE" run --label "${RUN_LABEL}" test-runner pytest -v --tb=short "$@" || EXIT=$?
if ! RUNNERS=$(docker ps -a --no-trunc --quiet --filter "label=${E2E_LABEL}=${E2E_OWNER}" --filter "label=${RUN_LABEL}"); then
    echo "FAIL  the test-runner of this run could not be listed"
    EXIT=1
    RUNNERS=""
fi
for runner in ${RUNNERS}; do
    if [[ ! "${runner}" =~ ^[0-9a-f]{64}$ ]]; then
        echo "FAIL  the listing of the test-runner printed «${runner}», which is no container id"
        EXIT=1
        continue
    fi
    # the picture of a green run, with the container of vscode the browser
    # talked to, its image, the test and the inputs it shows
    if [[ $EXIT -eq 0 ]]; then
        mkdir -p "${SCREENSHOT_DIR}"
        if docker cp "${runner}:/tmp/screenshots/vscode-editor.png" "${SCREENSHOT_DIR}/vscode-editor.png" > /dev/null; then
            COPIED=yes
            OBSERVED=()
            if ! APP=$(docker ps -a --no-trunc --quiet --filter "label=${E2E_LABEL}=${E2E_OWNER}" \
                    --filter "label=com.docker.compose.project=${COMPOSE_PROJECT_NAME}" --filter "label=com.docker.compose.service=vscode"); then
                OBSERVED+=("the container of vscode could not be listed")
            elif [[ ! "${APP}" =~ ^[0-9a-f]{64}$ ]]; then
                OBSERVED+=("the listing of the container of vscode printed «${APP}», not one container id")
            fi
            python3 tests/screenshot-provenance.py record "${SCREENSHOT_DIR}/vscode-editor.png" "${SCREENSHOT_DIR}/vscode-editor.inputs.json" \
                "${E2E_IMAGE_VSCODE}" "${APP:-none}" tests/e2e-oidc/runner/test_oidc.py --viewport 1280x800 --browser chromium "${OBSERVED[@]}" || EXIT=1
        else
            echo "FAIL  the picture of the editor could not be copied out of the test-runner"
            EXIT=1
        fi
    fi
    docker rm -fv "${runner}" > /dev/null || EXIT=1
done
if [[ $EXIT -eq 0 && -z "${COPIED}" ]]; then
    echo "FAIL  the green run left no test-runner to copy the picture of the editor from"
    EXIT=1
fi

if [[ $EXIT -ne 0 ]]; then
    echo "==> Collecting logs on failure..."
    docker compose -f "$COMPOSE" logs --tail 80 authentik authentik-worker authentik-db vscode reverse-proxy oauth2-proxy code 2>&1
fi

exit $EXIT
