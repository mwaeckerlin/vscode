# Architecture of mwaeckerlin/vscode

| Entry | Value |
| --- | --- |
| Reader | Administrators who run the image, developers who change it |
| Subject | The image `mwaeckerlin/vscode`, its sample stacks and its build |
| Basis | [FEATURES.md](FEATURES.md), [TESTS.md](TESTS.md), `Dockerfile`, `docker-compose.yaml`, `production.yaml` |
| Date | 2026-12-01 |

The structure follows [arc42](https://arc42.org/). Every external product is named by its function and mapped to its supplier in section 12.2.

## 1. Introduction and Goals

### 1.1 Requirements Overview

The image runs a [Browser IDE](#browser-ide) with a [container engine](#container-engine) of its own inside the container. The user story, from the administrator who starts it to the developer who works in it:

1. The administrator sets `PASSWORD` or `HASHED_PASSWORD`; without either the container stops with a message (F3). Behind the [reverse proxy](#reverse-proxy) he sets `AUTH=none` instead (F8).
2. He starts the stack; the service `fix-access` gives the unprivileged user write access to the volume `/code` (F5).
3. The developer opens port 8080 and logs in with the password (F1, F2), or opens the host of the [reverse proxy](#reverse-proxy) and signs in at the [identity provider](#identity-provider) (F8).
4. He edits his projects in `/code` and builds and runs containers through the socket of the [container engine](#container-engine) inside the container (F4).
5. In production the [API gateway](#api-gateway) of `production.yaml` serves the editor over HTTPS with a certificate of the [certificate authority](#certificate-authority), configured from `VSCODE_HOSTNAME` and `ACME_EMAIL` (F7).

![vscode user story](vscode-user-story.svg)

<details>
<summary>PlantUML source</summary>

```plantuml
@startuml vscode-user-story
hide empty description
state "Password set" as password
state "AUTH=none behind the reverse proxy" as open
state "Container refuses to start" as refused
state "Stack started" as started
state "Login page" as login
state "Identity provider sign-in" as idp
state "Editor" as editor
state "Containers inside" as inside
[*] --> password
[*] --> open
[*] --> refused : no PASSWORD,\nno HASHED_PASSWORD
[*] --> refused : AUTH not password or none,\nPORT not a number
password --> started : npm start
open --> idp : browse to the host\nof the reverse proxy
started --> login : browse to port 8080
login --> login : wrong password
login --> editor : right password
idp --> editor : signed in, member\nof an allowed group
editor --> inside : docker build, docker run
refused --> [*]
@enduml
```

</details>

### 1.2 Quality Goals

| # | Goal | Measured by |
| --- | --- | --- |
| 1 | No installation runs with a known password | the container refuses to start without a password (F3) |
| 2 | Use a separate engine without mounting the host's Docker socket | the inner [container engine](#container-engine) and its configured socket (F4); the outer container's host rights remain a deployment risk |
| 3 | Every setting comes from the environment | no file has to be edited or mounted, also in production (F7) |
| 4 | The same image on amd64 and arm64 | the published manifest lists both architectures (F6) |

### 1.3 Stakeholders

| Who | Expects |
| --- | --- |
| Administrator | one compose file, a password, and a stack that starts |
| Developer | an editor in the browser and a container engine for his projects |
| Maintainer | a build that runs unattended and publishes both architectures |

## 2. Architecture Constraints

| Constraint | Consequence |
| --- | --- |
| Images of the family come from `mwaeckerlin/…` | build stage on `mwaeckerlin/nodejs-build`, runtime on `mwaeckerlin/dockindock` |
| The [Browser IDE](#browser-ide) needs a shell and the [container engine](#container-engine) needs extended rights | the image is not [headless](#headless) and runs `privileged`; `privileged` stands as an open point in [TODO.md](TODO.md) |
| Operator settings are environment variables | `AUTH`, `PASSWORD`, `HASHED_PASSWORD`, `PORT`, `VSCODE_HOSTNAME`, `ACME_EMAIL` |
| The [Browser IDE](#browser-ide) signs in with a password or not at all and speaks no OpenID Connect | the sign-in at the [identity provider](#identity-provider) happens in the [reverse proxy](#reverse-proxy), and the editor behind it runs with `AUTH=none` |
| Images are built and published by the [shared workflow](#shared-workflow) | the caller `.github/workflows/docker.yml` holds no build logic |

## 3. Context and Scope

### 3.1 Business Context

![vscode context](vscode-context.svg)

<details>
<summary>PlantUML source</summary>

```plantuml
@startuml vscode-context
left to right direction
actor "Developer" as dev
actor "Administrator" as admin
node "mwaeckerlin/vscode" as vscode
node "[[#api-gateway API gateway]]" as gateway
node "[[#certificate-authority Certificate authority]]" as ca
node "[[#image-registry Image registry]]" as registry
node "[[#reverse-proxy Reverse proxy]]" as rproxy
node "[[#identity-provider Identity provider]]" as idp
dev --> gateway : HTTPS
gateway --> vscode : HTTP 8080
gateway --> ca : ACME
dev --> rproxy : HTTPS
rproxy --> idp : OIDC
rproxy --> vscode : HTTP 8080,\nAUTH=none
admin --> vscode : PASSWORD or AUTH,\nvolume /code
vscode --> registry : pull images for the projects
@enduml
```

</details>

| Partner | Exchanged |
| --- | --- |
| Developer | editor session over HTTP, behind the [API gateway](#api-gateway) or the [reverse proxy](#reverse-proxy) over HTTPS |
| Administrator | password or `AUTH=none`, volume, host name and e-mail address of the gateway |
| [Reverse proxy](#reverse-proxy) | the requests of signed-in developers, to the editor with `AUTH=none` |
| [Identity provider](#identity-provider) | the sign-in of the developer, through the oauth2-proxy of the reverse proxy |
| [Certificate authority](#certificate-authority) | the certificate for `VSCODE_HOSTNAME` |
| [Image registry](#image-registry) | images the developer pulls inside the container |

### 3.2 Technical Context

| Interface | Protocol | Default |
| --- | --- | --- |
| Editor | HTTP | port 8080, `PORT` |
| [Container engine](#container-engine) inside | Unix socket | `unix:///docker/docker.sock` |
| [API gateway](#api-gateway) | HTTP 80, HTTPS 443, admin API 8001 | `production.yaml` |
| [Reverse proxy](#reverse-proxy) | HTTP 80, HTTPS 443, OIDC through its oauth2-proxy | the example in the README, `AUTH=none` |

## 4. Solution Strategy

| Goal | Answer |
| --- | --- |
| No known password | the start command stops when `AUTH` is `password` and `PASSWORD` and `HASHED_PASSWORD` are both empty |
| Sign-in at the identity provider | the [reverse proxy](#reverse-proxy) signs in with `OIDC_AUTH`, the start command passes `--auth none` with `AUTH=none` and warns in the log |
| Separate Docker API | a rootless [container engine](#container-engine) starts inside the container, and `DOCKER_HOST` points at its socket |
| Configuration from the environment | the gateway configuration stands in `KONG_DECLARATIVE_CONFIG_STRING` with `${VSCODE_HOSTNAME:?…}` and `${ACME_EMAIL:?…}` |
| Both architectures | the [shared workflow](#shared-workflow) builds on a native runner per architecture |

## 5. Building Block View

### 5.1 Whitebox Overall System

![vscode building blocks](vscode-building-blocks.svg)

<details>
<summary>PlantUML source</summary>

```plantuml
@startuml vscode-building-blocks
package "mwaeckerlin" {
  package "vscode" {
    component "[[#browser-ide Browser IDE]]" as ide
    component "[[#container-engine Container engine]], rootless" as engine
    component "Start command" as start
  }
  package "fix-access" {
    [mwaeckerlin/allow-write-access] as access
  }
  database "volume /code" as code
}
package "API gateway" {
  component "[[#api-gateway gateway]]" as gateway
}
package "Key-value store" {
  component "[[#key-value-store certificates]]" as store
}
start --> engine : starts in the background
start --> ide : starts in front
ide --> code
access --> code : owner somebody
gateway --> ide
gateway --> store
@enduml
```

</details>

| Block | Responsibility |
| --- | --- |
| Start command | checks `PORT` and `AUTH`, refuses to start when `PORT` is not a number, refuses to start without a password when it is `password` and with any value other than `password` or `none`, warns when it is `none`, starts the [container engine](#container-engine) and then the [Browser IDE](#browser-ide) with `--auth` set to `AUTH` |
| [Browser IDE](#browser-ide) | the editor on port 8080, configuration in `/code/.config` |
| [Container engine](#container-engine) | rootless daemon in `/docker`, socket `/docker/docker.sock` |
| `fix-access` | gives the user `somebody` write access to the volume `/code` |
| Gateway with [key-value store](#key-value-store) | HTTPS, certificate and its storage in `production.yaml` |

## 6. Runtime View

### 6.1 Start and Login

![vscode start](vscode-start.svg)

<details>
<summary>PlantUML source</summary>

```plantuml
@startuml vscode-start
participant "fix-access" as access
participant "Start command" as start
participant "[[#container-engine Container engine]]" as engine
participant "[[#browser-ide Browser IDE]]" as ide
actor Developer
access -> access : owner of /code
start -> start : PORT, AUTH, PASSWORD, HASHED_PASSWORD?
alt PORT not a number, AUTH password without a password, or another AUTH than password or none
  start -> start : message, exit 1
else AUTH password with a password, or AUTH none
  start -> start : warning when AUTH is none
  start -> engine : dockerd-rootless.sh &
  start -> ide : exec, port 8080, --auth AUTH
  Developer -> ide : login, or nothing behind the reverse proxy
  ide -> Developer : editor
  Developer -> engine : docker info, build, run
end
@enduml
```

</details>

## 7. Deployment View

### 7.1 Sample Stacks

| File | Services | Use |
| --- | --- | --- |
| `docker-compose.yaml` | `vscode`, `fix-access` | a local stack; port 8080 on `127.0.0.1` of the host, `BIND_ADDRESS` and `PORT` choose another address and port |
| `production.yaml` | `vscode`, `fix-access`, `redis`, `gateway` | a stack for the [container orchestrator](#container-orchestrator), HTTPS through the [API gateway](#api-gateway), encrypted overlay networks `redis-kong` and `ingress-vscode` |

### 7.2 Build and Publishing

The [shared workflow](#shared-workflow) of `mwaeckerlin/scratch` builds the image on every push to `master`, on a schedule when a parent image changed, and once a week. It runs `npm test` per architecture and publishes `latest`, `YYYYMMDD`, `<version>` and `<version>-YYYYMMDD` to the [image registry](#image-registry).

## 8. Cross-cutting Concepts

### 8.1 Security

- There is no default password; the repository once carried one, and every installation that kept it used it.
- The host's Docker socket is not mounted. `DOCKER_HOST` points at the inner [container engine](#container-engine). This separates the configured Docker API; it does not remove the outer container's privileged host rights.
- `privileged: true` gives the container the rights of the host; it is the price of the container engine inside.
- With `AUTH=none` the editor asks for no password, so whoever reaches port 8080 gets it, with a shell and the container engine; the [reverse proxy](#reverse-proxy) in front must be the only way to the port, and the start command warns about it in the log. Every admitted user works in the same editor and the same `/code`, so the allowed group holds only the people who share the workspace.

### 8.2 Configuration

All settings are environment variables; `kong.yaml` holds the same gateway configuration as a file for a gateway that loads one.

### 8.3 Tests

`npm test` runs the documentation contract, Compose contract, runner ownership contract, login/Docker E2E suite, sign-in at a real [identity provider](#identity-provider) through the [reverse proxy](#reverse-proxy), and the production-gateway contract. The E2E and OIDC runners build the current product source directly under checkout-private image tags. [TESTS.md](TESTS.md) maps their checks to the features.

### 8.4 Test ownership

Each E2E stack has a checkout-derived project, private image tags and a lock held through cleanup. Services, volumes and networks carry checkout-owner and queue labels. Removal requires successful discovery and matching ownership, including independent project-label and exact project-prefix queries for volumes and networks. Foreign or unlabelled resources remain. Cleanup failures fail successful runs and preserve an earlier failure status.

Standalone refusal and hash probes carry run labels and are removed by checked IDs. The production contract uses an invocation-specific label to recover its container after interruption before the ID is returned. Controlled cases exercise successful cleanup, discovery/removal failures, interrupted probes, actual command statuses and the precedence of explicit Compose users. The existing privileged product-image exception remains separate from helper-user checks.

## 9. Architecture Decisions

| # | Decision | Reason | Cost |
| --- | --- | --- | --- |
| 9.1 | A [container engine](#container-engine) inside the container | a separate daemon without mounting the host's Docker socket | `privileged`, a shell in the image |
| 9.2 | Password required, no default | no installation with a known password | one variable to set before the first start |
| 9.3 | Gateway configuration in an environment variable | nothing is edited or mounted | a long line in `production.yaml` |
| 9.4 | Write access through `mwaeckerlin/allow-write-access` | the same [headless](#headless) helper in both stacks | one more service |
| 9.5 | Sign-in at the [identity provider](#identity-provider) in the [reverse proxy](#reverse-proxy), the editor with `AUTH=none` | the [Browser IDE](#browser-ide) speaks no OpenID Connect, so the forward authentication of the reverse proxy is the way left | the port of the editor must be reachable through the reverse proxy alone |

## 10. Quality Requirements

### 10.1 Quality Scenarios

| # | Stimulus | Expected reaction | Test |
| --- | --- | --- | --- |
| 10.1.1 | the container starts without a password | it stops and names the two variables | `refuses_to_start_without_password` |
| 10.1.2 | a wrong password is entered | no session | `plain_wrong_password_refused` |
| 10.1.3 | `docker info` inside the container | the inner engine answers | `docker_daemon_inside` |
| 10.1.4 | `production.yaml` without `VSCODE_HOSTNAME` | `docker compose` stops and names it | `requires_vscode_hostname` |
| 10.1.5 | the container starts with `AUTH=none` | the log warns that the port must be reachable through the reverse proxy alone | `open_warns_in_the_log` |
| 10.1.6 | a developer without a session opens the editor through the reverse proxy | sign-in at the identity provider, then the editor without its login; a user outside the allowed group gets 403 | `test_only_signed_in_members_reach_the_editor` |

## 11. Risks and Technical Debt

### 11.1 Risks

| Risk | Effect | What reduces it |
| --- | --- | --- |
| `privileged: true` | a break out of the container is a break into the host | an isolating runtime or a virtual machine; open point in [TODO.md](TODO.md) |
| `AUTH=none` with a published port of the editor | everybody who reaches the port gets the editor, a shell and the container engine | the warning in the log and in the README; no port on the `vscode` service, a network shared with the reverse proxy alone |
| The admin API of the [API gateway](#api-gateway) is published on port 8001 of every address in `production.yaml` | whoever reaches the host reconfigures the gateway | binding it to the loopback address; open decision |

### 11.2 Technical Debt

- The image is not [headless](#headless), because the rootless [container engine](#container-engine) and the [Browser IDE](#browser-ide) need a shell.
- `production.yaml` runs the [key-value store](#key-value-store) from the image `redis` and the gateway from `kong/kong-gateway`, both outside the family.

## 12. Glossary

### 12.1 Terms

| Term | Meaning |
| --- | --- |
| <a id="headless"></a>Headless | an image without a shell, without busybox and without perl |
| <a id="shared-workflow"></a>Shared workflow | `mwaeckerlin/scratch/.github/workflows/docker-image.yml`, called by `.github/workflows/docker.yml` of every image repository of the family, running on the [CI service](#ci-service) |

### 12.2 Logical Designations

<table>
<thead><tr><th>Logical designation</th><th>Description</th><th>Company in the UK</th><th>Company in Switzerland</th></tr></thead>
<tbody>
<tr><td><a id="browser-ide"></a>Browser IDE</td><td>code-server, the editor served in the browser</td><td colspan="2">Coder Technologies, Inc.</td></tr>
<tr><td><a id="container-engine"></a>Container engine</td><td>Docker Engine, rootless inside the image and on the host</td><td colspan="2">Docker, Inc.</td></tr>
<tr><td><a id="container-orchestrator"></a>Container orchestrator</td><td>Docker Swarm, which runs <code>production.yaml</code></td><td colspan="2">Docker, Inc.</td></tr>
<tr><td><a id="api-gateway"></a>API gateway</td><td>Kong Gateway, HTTPS in front of the editor</td><td colspan="2">Kong Inc.</td></tr>
<tr><td><a id="certificate-authority"></a>Certificate authority</td><td>Let's Encrypt, reached through the acme plugin of the gateway</td><td colspan="2">Internet Security Research Group</td></tr>
<tr><td><a id="key-value-store"></a>Key-value store</td><td>Redis, where the gateway keeps its certificates</td><td colspan="2">Redis Ltd.</td></tr>
<tr><td><a id="image-registry"></a>Image registry</td><td>Docker Hub, where the image is published</td><td colspan="2">Docker, Inc.</td></tr>
<tr><td><a id="ci-service"></a>CI service</td><td>GitHub Actions, which runs the shared workflow</td><td colspan="2">GitHub, Inc.</td></tr>
<tr><td><a id="reverse-proxy"></a>Reverse proxy</td><td><code>mwaeckerlin/reverse-proxy</code> with <code>OIDC_AUTH</code> and the oauth2-proxy it asks for every request</td><td colspan="2">mwaeckerlin; oauth2-proxy by the OAuth2 Proxy project</td></tr>
<tr><td><a id="identity-provider"></a>Identity provider</td><td>Authentik, where the developer signs in with OpenID Connect</td><td colspan="2">Authentik Security Inc.</td></tr>
</tbody>
</table>
