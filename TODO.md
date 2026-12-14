# Open Tasks

One line per task, newest on top: date, status, who asked. An entry is removed when the task is implemented, entered in [FEATURES.md](FEATURES.md), tested green and entered in [TESTS.md](TESTS.md).

## Maintainer orders

Nothing open.

## Follow-up work

- 2026-12-14, open, priority 1, release review of development/coder: the tests pin `mcr.microsoft.com/playwright/python:v1.60.0-noble` with `playwright==1.60.0` in `tests/e2e-oidc/runner/` and `python:3.12-slim` in `tests/e2e/docker-compose.yml`; unpin them, resolving the Playwright image and the pip version of `playwright` together so both name the same release

## Open points for the maintainer

- 2026-11-30, open, found by review: the container runs `privileged: true` for the docker daemon inside (F4), in `docker-compose.yaml`, `production.yaml`, the README examples and the e2e stack, without a written decision on the host rights it grants; the alternatives are an isolating runtime such as `sysbox-runc` or no docker daemon inside.
