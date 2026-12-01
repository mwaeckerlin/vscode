# Changelog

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
