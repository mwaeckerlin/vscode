# Visual Studio Code in the browser

Run code-server with persistent project files and a rootless Docker daemon inside its container. Work on your projects from a browser, with password login or sign-in through an OIDC reverse proxy. The image is published for `linux/amd64` and `linux/arm64`.

- [Users](#users): open the editor and use the workspace.
- [Administration](#administration): install, configure and protect access.
- [Development](#development): build the image and run its tests.

## Users

Open the address supplied by the administrator. The local stack uses <http://localhost:8080>. Sign in with its password, or through the configured identity provider. Projects and editor settings are kept in `/code`, and the integrated terminal can use the container's Docker daemon. Users admitted to one instance share its workspace, SSH keys, shell and Docker daemon.

## Administration

### Installation

The supplied commands require Docker Compose and npm. The password-generation example also uses `pwgen`.

There is no default password: set one first, in a file `.env` beside `docker-compose.yaml` (git ignores it) or in the environment:

```bash
echo "PASSWORD=$(pwgen -s 24 1)" > .env
```

Start it in the foreground, with the logs on the terminal:

```bash
npm start
```

Start it in the background:

```bash
npm run start:daemon
```

Stop it:

```bash
npm stop
```

Open <http://localhost:8080>, enter the password and start working in Visual Studio Code.

### Configuration

Variables:

- `AUTH`: how code-server signs the users in, `password` (default) or `none`; `none` is only for an editor behind a reverse proxy that signs the users in, see [Sign-in through OIDC](#sign-in-through-oidc). Another value stops the container with a message that names it.
- `PASSWORD`: define a password
- `HASHED_PASSWORD`: define a password in hashed format, use `echo -n "a password" | npx argon2-cli -e` to hash a password
- `PORT`: the port code-server listens on inside the container, default `8080`; a value with anything else than digits stops the container with a message that names it. `docker-compose.yaml` does not pass `PORT` into the container and takes it as the host port instead, default `8080`.
- `BIND_ADDRESS`: the host address `docker-compose.yaml` publishes the editor on, default `127.0.0.1`, so only the host itself reaches it; `0.0.0.0` publishes it on every address of the host.

With `AUTH=password`, one of `PASSWORD` and `HASHED_PASSWORD` is required; without either the container refuses to start. With `AUTH=none` both are ignored.

Versions before 1.0.1 shipped a `.env` with a published password. Whoever runs an installation that kept it must set a new password.

Volumes:

- `/code`: user home, use it for your projects, configuration is in `/code/.config`
- `/docker`: everything related to docker - you may store this permanently, if you want local docker containers to survive a container recreation

SSH-Keys:

- `/code/.ssh`: copy SSH keys into this path

### Sign-in through OIDC

code-server signs users in with a password or not at all (`--auth password` or `--auth none`) and speaks no OpenID Connect. To sign in at an identity provider such as Authentik instead, put [mwaeckerlin/reverse-proxy](https://github.com/mwaeckerlin/reverse-proxy#oidc-authentication) with `OIDC_AUTH` in front of the editor and start the editor with `AUTH=none`: the reverse proxy sends every visitor without a session to the identity provider through an oauth2-proxy, and passes only signed-in users, of the group `developers` in the example below, to the editor, which then asks for no password.

**Warning:** with `AUTH=none` everybody who reaches port 8080 of the container gets the editor, and with it a shell and the docker daemon inside. This is safe only when the port is reachable through the reverse proxy alone: publish no port of the `vscode` service, and put it on a network it shares with the reverse proxy and nothing else. The container prints this warning to its log at every start with `AUTH=none`.

Every user the reverse proxy admits works in the same editor: the same `/code` with its `.ssh` keys and configuration, the same shell and the same docker daemon. Put only the people who share this workspace into the allowed group, and give every other person a container of his own, with a group of its own.

```yaml
services:
  reverse-proxy:
    image: mwaeckerlin/reverse-proxy
    ports:
      - "${BIND_ADDRESS:+${BIND_ADDRESS:-}:}80:8080"
      - "${BIND_ADDRESS:+${BIND_ADDRESS:-}:}443:8443"
    environment:
      FORWARD: |-
        code.example.com vscode:8080
      OIDC_AUTH: |-
        code.example.com oauth2-proxy:4180 developers
    networks:
      - proxy-oauth2
      - proxy-vscode

  oauth2-proxy:
    image: quay.io/oauth2-proxy/oauth2-proxy
    environment:
      OAUTH2_PROXY_PROVIDER: oidc
      OAUTH2_PROXY_OIDC_ISSUER_URL: https://auth.example.com/application/o/vscode/
      OAUTH2_PROXY_CLIENT_ID: vscode
      OAUTH2_PROXY_CLIENT_SECRET_FILE: /run/secrets/oidc_client_secret
      OAUTH2_PROXY_COOKIE_SECRET_FILE: /run/secrets/oidc_cookie_secret
      OAUTH2_PROXY_HTTP_ADDRESS: 0.0.0.0:4180
      OAUTH2_PROXY_REVERSE_PROXY: "true"
      OAUTH2_PROXY_SET_XAUTHREQUEST: "true"
      OAUTH2_PROXY_UPSTREAMS: static://202
      OAUTH2_PROXY_EMAIL_DOMAINS: "*"
      OAUTH2_PROXY_SCOPE: openid email profile
      OAUTH2_PROXY_CODE_CHALLENGE_METHOD: S256
      OAUTH2_PROXY_SKIP_PROVIDER_BUTTON: "true"
      OAUTH2_PROXY_SESSION_COOKIE_MINIMAL: "true"
      OAUTH2_PROXY_COOKIE_SAMESITE: lax
      OAUTH2_PROXY_INSECURE_OIDC_ALLOW_UNVERIFIED_EMAIL: "true"
      OAUTH2_PROXY_WHITELIST_DOMAINS: auth.example.com
    secrets:
      - oidc_client_secret
      - oidc_cookie_secret
    networks:
      - proxy-oauth2

  vscode:
    image: mwaeckerlin/vscode
    privileged: true
    environment:
      AUTH: none
    volumes:
      - code:/code
    networks:
      - proxy-vscode
    depends_on:
      - fix-access

  fix-access:
    image: mwaeckerlin/allow-write-access
    volumes:
      - code:/app/code

secrets:
  oidc_client_secret:
    file: secrets/oidc_client_secret
  oidc_cookie_secret:
    file: secrets/oidc_cookie_secret
volumes:
  code:
networks:
  proxy-oauth2:
  proxy-vscode:
```

In Authentik, create an OAuth2/OpenID provider with the client id `vscode`, the redirect URI `https://code.example.com/oauth2/callback` and an application with the slug `vscode`, and store its client secret and a cookie secret in `secrets/`, as the README of mwaeckerlin/reverse-proxy describes in [Authentik and oauth2-proxy](https://github.com/mwaeckerlin/reverse-proxy#authentik-and-oauth2-proxy); the user must be a member of the group `developers`. The reverse proxy needs its certificate as in its README, because the session cookie of the oauth2-proxy is sent over HTTPS only. The oauth2-proxy settings follow that guide. `OAUTH2_PROXY_COOKIE_SAMESITE: lax` limits cross-site cookie transmission while permitting top-level navigation with safe HTTP methods.

To sign out, open `https://code.example.com/oauth2/sign_out?rd=https://auth.example.com/application/o/vscode/end-session/`: the oauth2-proxy ends its session and sends the browser on to Authentik, which ends the Authentik session as well. The host of `rd` must be listed in `OAUTH2_PROXY_WHITELIST_DOMAINS`.

Serve the editor on the default port of its scheme, 443 for HTTPS. code-server accepts the WebSocket of the editor only when the host and port of the browser's `Origin` header equal those of the `X-Forwarded-Host` header, or of the `Host` header without it, and mwaeckerlin/reverse-proxy sends both headers with the host name alone, without the port. On another public port, such as `8443`, the editor loads and cannot connect; there, add the public host and port to the code-server setting `trusted-origins` in `/code/.config/config.yaml`:

```yaml
trusted-origins:
  - code.example.com:8443
```

### Docker privileges

The image includes a rootless Docker daemon and uses its own socket. It does not mount the host's `/var/run/docker.sock`.

The inner daemon requires `--privileged` in the supplied setup. Without it, the editor can run but its Docker daemon cannot. A privileged container has extensive host rights; using an inner daemon does not provide host isolation. See the existing deployment risk in [TODO.md](TODO.md).

The optional `/docker` volume can retain the inner daemon's data across container recreation. It also contains the Docker toolchain, so an existing volume can retain older binaries after an image update. The `/code` volume retains projects and editor settings.

### GitHub SSH Key

Use a dedicated SSH key with access to GitHub and no access to your servers. Create one for this purpose if needed.

The SSH key must have no passphrase.

Copy the key into the workspace volume and make it accessible only to its owner, `somebody`, inside the container:

```bash
docker compose exec vscode /bin/mkdir /code/.ssh
docker compose exec vscode /bin/chmod go= /code/.ssh
docker compose cp ~/.ssh/ssh-id-gateway vscode:/code/.ssh/
docker compose exec -u root vscode /bin/chown -R somebody /code/.ssh
```

#### Docker Swarm configuration

The Swarm example mounts an existing SSH key as a configuration file so the editor can clone GitHub repositories over SSH. The example uses `~/.ssh/ssh-id-gateway` on the deployment host.

In `docker-compose.yaml`, add the `ssh-key` configuration to the `vscode` service:

```yaml
services:
  vscode:
    configs:
      - source: ssh-key
        target: /code/.ssh/ssh-id-gateway
```

Define its source file in the top-level `configs` section:

```yaml
configs:
  ssh-key:
    file: ~/.ssh/ssh-id-gateway
```

Deploy this example with Docker Swarm.

### Production gateway

In a production environment, you must use `https` so that the password is not sent unencrypted over the network.

The sample uses Kong as its gateway, obtains a certificate from Let's Encrypt and stores certificates in Redis.

See `production.yaml`. It needs two variables, for example in `.env`, and refuses to start without them:

- `VSCODE_HOSTNAME`: the public host name, without path and without protocol, e.g. only `example.com`, not `https://example.com/`
- `ACME_EMAIL`: the e-mail address to register at Let's Encrypt

Both reach the Kong configuration in `KONG_DECLARATIVE_CONFIG_STRING`; no file has to be edited or mounted. `kong.yaml` holds the same configuration as a file, for a gateway that loads it with `KONG_DECLARATIVE_CONFIG`.

To test the configuration, replace `HOSTNAME` by your public host name and run:

```bash
curl http://localhost:8001/acme -d host=HOSTNAME -d test_http_challenge_flow=true
```

To get a certificate, replace `HOSTNAME` by your public host name and run:

```bash
curl http://localhost:8001/acme -d host=HOSTNAME
```

The sample publishes Kong's administrative API on port 8001. It controls gateway configuration, so access must be restricted to administrators.

## Development

### Builds and tests

```bash
npm run build
npm test
```

`npm run build` builds the normal product image. `npm test` runs the documentation contract, Compose contract, runner ownership checks, password/authentication/Docker E2E suite, OIDC browser suite and production gateway contract, in that order. [FEATURES.md](FEATURES.md) lists the product functions; [TESTS.md](TESTS.md) maps their checks.

The login suite covers refusal without a password, plain and hashed passwords, `AUTH=none` with its warning, and the inner Docker daemon. Select its `password`, `auth` or `docker` groups, for example:

```bash
npm run test:e2e -- auth
```

The OIDC suite uses a real Authentik, `mwaeckerlin/reverse-proxy` and oauth2-proxy; before every run it reads the newest Authentik release from `api.github.com` and builds the Authentik image of that release from `ghcr.io`, and a token in `GITHUB_TOKEN` or `GH_TOKEN` raises the rate limit of the GitHub API. Playwright signs in with Chromium and Firefox and reaches the editor without a second login. The reverse-proxy image comes from the local image store or Docker Hub; the suite generates its own credentials. The production contract starts Kong with the actual sample configuration and checks its routes and ACME settings.

### Test ownership

The E2E and OIDC runners build directly under private tags derived from their stack and checkout. A checkout lock covers each stack through cleanup. Containers, volumes and networks carry ownership and queue labels. Before removing a stack, the helper requires successful container discovery and both project-label and exact project-prefix discovery for volumes and networks. Foreign or missing owner labels and failed discovery preserve the resources and fail the run. An unrelated name containing the project name is excluded from the prefix results.

Cleanup removes owned test stacks, volumes and private images. A cleanup failure fails an otherwise successful run; an existing failure keeps its status. Standalone password-refusal and hash probes have run labels and are removed by checked container IDs, including after interruption. The production gateway probe uses a separate identity for each invocation and discovers its containers by that identity when interruption occurs before Docker returns an ID. A second INT or TERM during cleanup is ignored, so the removal ends and the lock is released only after it.

`npm run test:ownership` exercises these paths with controlled Docker responses and rendered Compose configurations. It also checks command-status observations and helper users. An explicit Compose `user:` takes precedence over the image user; the product image retains its existing privileged-container exception. The contract's control cases do not replace the real E2E and OIDC suites.

The OIDC suite saves a picture of the signed-in editor in `build/screenshots/vscode-editor.png` with a record beside it: the image and container the browser talked to, the test and the hashes of every source file before and after the run. A record whose sources changed during the run is marked as not current and fails the run.

### Dependency audit

```bash
npm run test:audit
```

The audit checks the Python packages of the OIDC browser suite with pip-audit in an unprivileged container and keeps the JSON report, the messages and the exit status in `build/audit/`. It runs apart from `npm test` and needs `jq` on the host. A reported vulnerability or a package pip-audit skipped fails it.

### Architecture and publishing

[ARCHITECTURE.md](ARCHITECTURE.md) describes startup, authentication, deployment and the existing host-rights trade-off. The reusable workflow of [mwaeckerlin/scratch](https://github.com/mwaeckerlin/scratch#publishing-on-docker-hub) builds, tests and publishes both architectures.
