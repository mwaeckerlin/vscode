- 2026-12-14 **1.0.12**
    - The OIDC test, the login test, the check of the production configuration and the lookup of the Authentik release close every HTTP answer they read with Python's urllib. On `python:slim`, now Python 3.15, an answer left open is reported as a warning, and the suite counts a warning as an error, so the Chromium case of 1.0.11 failed in its setup on both architectures.

- 2026-12-14 **1.0.11**
    - The test images take the current Python and Playwright releases: the OIDC runner is built on `python:slim` with Playwright, Chromium and Firefox installed by pip and `playwright install`, in place of `mcr.microsoft.com/playwright/python:v1.60.0-noble` with `playwright==1.60.0`, and the tester of the login test runs on `python:slim` in place of `python:3.12-slim`. The OIDC runner and the audit image set `PIP_ROOT_USER_ACTION=ignore`, so their build prints no warning about pip running as root.

- 2026-12-14 **1.0.10**
    - The OIDC test suite signs in through the newest Authentik release; it used the 2026.8 releases before. Before every run it reads the releases of Authentik from GitHub and takes the highest version that is published and not a pre-release. A run that cannot read the release stops before it starts anything, with a message that names the cause, and a run whose release has no image on ghcr yet stops before the build. A token in `GITHUB_TOKEN` or `GH_TOKEN` raises the rate limit of the GitHub API and goes over https to `api.github.com` only.

- 2026-12-10 **1.0.9**
    - The build image carries Node.js 26 and the current code-server declares `node: 24` in its engines. The current npm ignores `NPM_CONFIG_NODE_VERSION` (`Unknown env config "node-version"`), so a plain `npm install -g code-server` still installed code-server 4.3.0, whose postinstall script stops with `code-server currently requires node v14`. The build stage installs `code-server@latest`, which npm resolves to the current release whatever Node.js the image carries, and the unused `NPM_CONFIG_NODE_VERSION` is removed. The postinstall script of that release compares the major version of the running Node.js with 24 and accepts another major version in `FORCE_NODE_VERSION`, so the install sets that variable to the major version of the installed Node.js. The earlier `FORCE_NODE_VERSION=false` was no major version.

- 2026-12-08 **1.0.8**
    - The build stage set `FORCE_NODE_VERSION=false`. The postinstall script of code-server reads that variable as the Node.js version to build against, so it printed `Overriding required Node.js version to vfalse` and stopped with `sh: false: out of range`. The variable is removed.

- 2026-12-04 **1.0.7**
    - The build image carries Node.js 26, and the current code-server declares `node: 24` in its engines, so npm installed the 2022 release code-server 4.3.0, whose postinstall fails. The build stage tells npm to check the engines against Node.js 24 (`NPM_CONFIG_NODE_VERSION`), so the current code-server is installed again.

- 2026-12-04 **1.0.6**
    - Fix the hourly scheduled build: the current npm blocks install scripts of global packages, so `argon2` was installed without its native module and code-server stopped at start with «Cannot find module './lib/binding/napi-v3/argon2.node'». The build stage names the packages whose install scripts must run (`NPM_CONFIG_ALLOW_SCRIPTS`).

- 2026-12-03 **1.0.5**
    - The editor and OIDC tests build private checkout images and check ownership before removing containers, idle volumes or networks. Failed discovery or cleanup fails the run while preserving its original failure status.
    - Interrupted password probes and production-gateway checks clean up only their own containers. Hashes and log warnings require successful producing commands.
    - The guide separates workspace use, administration (including the production gateway) and development, and explains the existing privileged-container trade-off.
    - Tests: the sign-in test saves a picture of the signed-in editor with a record of the image, the test and the sources it shows; a picture whose sources changed during the run is marked as not current and fails the test.
    - Tests: `npm run test:audit` checks the Python packages of the browser tests with pip-audit and keeps the report.
    - Tests: a second interruption no longer stops the removal of the test containers, images and the production-gateway container, and another test run of the same checkout is refused until that removal has ended.

- 2026-12-01 **1.0.4**
    - The first published image with the changes of 1.0.3: the build of 1.0.3 stopped at a test and published no image

- 2026-12-01 **1.0.3**
    - Sign-in at an OpenID Connect identity provider such as Authentik: with `AUTH=none` the editor asks for no password and is meant to run behind `mwaeckerlin/reverse-proxy` with `OIDC_AUTH`, which signs the users in; the log warns at every start that the port must then be reachable through the reverse proxy alone. Without `AUTH` the password login stays as it was, and another value stops the container with a message
    - A `PORT` with anything else than digits stops the container with a message that names it; before, every word of it reached code-server as an argument of its own
    - `docker-compose.yaml` publishes the editor on `127.0.0.1:8080` of the host, no longer on every address; `BIND_ADDRESS` names another host address and `PORT` another host port, and `AUTH` reaches the container
    - In the sample production stack, the service that gives write access to the volume runs once and is not restarted after it ends
    - A push cancels the running build of an earlier commit of the same branch, so the newest commit is built at once; a build started by hand runs to its end
    - The sample production stack gives write access to the volume with the headless `mwaeckerlin/allow-write-access`, like `docker-compose.yaml`; before, it ran a shell on the build-only base image
    - `docker compose` and `docker stack deploy` read the sample production stack without the warning about the obsolete attribute `version`
    - The commands in the README can be copied as they stand, without a `$ ` prompt

- 2026-10-22 **1.0.2**
    - The sample production stack takes the public host name from `VSCODE_HOSTNAME` and the Let's Encrypt e-mail address from `ACME_EMAIL`; nothing has to be edited or mounted, and `docker compose` stops and names the variable while either is missing

- 2026-10-02 **1.0.1**
    - Security: there is no default password any more; the repository carried one in a `.env` file, and every installation that kept the defaults used it. The container now refuses to start without `PASSWORD` or `HASHED_PASSWORD`; whoever used the old default must set a new password
    - The volume gets write access through the headless `mwaeckerlin/allow-write-access`
    - The image is published for amd64 and arm64 under one tag, built and published automatically on every change and every week

- 2026-05-22 **1.0.0**
    - Visual Studio Code in the browser (code-server) with password login, the user home in a volume, and a rootless docker daemon inside the container
