# pip-audit for tests/audit.sh: the requirements of the browser suite of
# tests/e2e-oidc, which pip resolves at the build of its test-runner. The audit
# runs when a container of this image starts, so its advisories are those of
# that moment; it runs as an unprivileged user.
FROM python:slim
RUN pip install --no-cache-dir pip-audit
RUN useradd --create-home auditor
USER auditor
WORKDIR /audit
COPY --from=runner requirements.txt browser.txt
