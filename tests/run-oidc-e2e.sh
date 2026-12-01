#!/usr/bin/env bash
# Run the OIDC e2e suite: Authentik with its database, an oauth2-proxy,
# mwaeckerlin/reverse-proxy with OIDC_AUTH and mwaeckerlin/vscode with
# AUTH=none; Playwright signs in through Authentik in Chromium and Firefox.
# mwaeckerlin/vscode is the image `npm run build` made; mwaeckerlin/reverse-proxy
# is the local image, or the one of Docker Hub where none is local. Every
# secret of the stack is generated here for this run only.
# Usage: bash tests/run-oidc-e2e.sh [pytest-args...]
set -euo pipefail

COMPOSE="tests/e2e-oidc/docker-compose.yml"
cd "$(dirname "$0")/.."

VS_AUTHENTIK_SECRET_KEY=$(openssl rand -hex 32)
VS_AUTHENTIK_DB_PASSWORD=$(openssl rand -hex 24)
VS_AUTHENTIK_ADMIN_PASSWORD=$(openssl rand -hex 24)
VS_OIDC_CLIENT_SECRET=$(openssl rand -hex 32)
# the oauth2-proxy takes a cookie secret of exactly 16, 24 or 32 bytes
VS_OIDC_COOKIE_SECRET=$(openssl rand -hex 16)
VS_USER_PASSWORD=$(openssl rand -hex 16)
export VS_AUTHENTIK_SECRET_KEY VS_AUTHENTIK_DB_PASSWORD VS_AUTHENTIK_ADMIN_PASSWORD VS_OIDC_CLIENT_SECRET \
    VS_OIDC_COOKIE_SECRET VS_USER_PASSWORD

cleanup() {
    docker compose -f "$COMPOSE" --profile runner down -v --remove-orphans 2>/dev/null || true
}
trap cleanup EXIT

echo "==> Clean start (removing stale volumes/containers)..."
cleanup

echo "==> Building test stack..."
docker compose -f "$COMPOSE" --profile runner build --quiet

echo "==> Starting Authentik, oauth2-proxy, reverse proxy and vscode..."
docker compose -f "$COMPOSE" up -d --remove-orphans

echo "==> Running tests..."
EXIT=0
docker compose -f "$COMPOSE" run --rm test-runner pytest -v --tb=short "$@" || EXIT=$?

if [[ $EXIT -ne 0 ]]; then
    echo "==> Collecting logs on failure..."
    docker compose -f "$COMPOSE" logs --tail 80 vscode reverse-proxy oauth2-proxy code 2>&1
fi

exit $EXIT
