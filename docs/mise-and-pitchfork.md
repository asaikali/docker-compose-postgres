# Running the demo with mise and Pitchfork

You can run a feature branch alongside the main checkout and call
`/quotes/4` on each one. Each API connects to its own PostgreSQL data.
With the optional HTTPS proxy, you can bookmark each API by name instead
of remembering which port belongs to which checkout.

If you only need PostgreSQL and pgAdmin, the [Docker Compose quick start](../README.md#quick-start)
works on its own. For the full stack, [install the tools](#install-the-tools)
and [start the API](#start-the-stack).

## How the pieces fit together

[Mise](https://mise.jdx.dev/daemons.html) reads [`mise.toml`](../mise.toml),
selects the JDK and `jq`, assigns ports and tells
[Pitchfork](https://pitchfork.jdx.dev/) which processes to run.
A single Pitchfork supervisor manages background processes for multiple
projects on your machine. Each checkout has its own pair of daemons.

```mermaid
flowchart TD
    M["mise daemons start api"] --> S["Pitchfork supervisor"]
    S -->|starts first| PG["pg daemon · docker compose up"]
    S -->|after PostgreSQL is ready| API["api daemon · Spring Boot"]
    PG --> DB["PostgreSQL container"]
    PG --> ADMIN["pgAdmin container"]
    ADMIN -->|"postgres:5432"| DB
    API -->|PG_PORT| DB
    Client["Browser or curl"] -->|HTTP on API_PORT| API
    Client -->|optional HTTPS| Proxy["Pitchfork proxy"]
    Proxy -->|HTTP on API_PORT| API
```

The `pg` daemon keeps `docker compose up` attached to the supervisor.
[Compose](../compose.yaml) manages the containers, network and volumes. The
`api` daemon runs `./mvnw spring-boot:run` on the host. Its `depends = ["pg"]`
makes it wait for `pg_isready` over TCP. Pitchfork checks the API at
`/actuator/health`. pgAdmin can still be starting when the API is ready.

For a foreground debugging session, use [`mise pg:start` and `mise api:start`](../README.md#demo-api)
instead. Both workflows use the same containers and ports in a checkout.
Stop one workflow before starting the other.

## Install the tools

Start Docker and [install and activate mise](https://mise.jdx.dev/getting-started.html)
in your shell. Use a mise release that supports
[named daemon ports](https://mise.jdx.dev/daemons/worktrees.html#named-ports-on-custom-daemons).
This project enables the experimental daemon feature in `mise.toml`.

From the repository root, review `mise.toml` before trusting it. Install
Pitchfork once for your user so its CLI is available across projects.
`mise install` installs this project's tools.

```sh
docker compose version
mise trust
mise use -g pitchfork
mise install
pitchfork --version
```

If Pitchfork is already on your `PATH`, skip `mise use -g pitchfork`.
The proxy is optional. Start with a direct connection to the API.

## Start the stack

```sh
mise daemons start api
mise daemons ls
mise pg:status
mise exec -- sh -c 'curl -fsS "http://127.0.0.1:$API_PORT/quotes/4"'
```

The response should contain “Success demands singleness of purpose” from
[the seed data](../src/main/resources/db/migration/V1__create_quotes_table.sql).
The single quotes let the shell started by `mise exec` expand the
checkout's `API_PORT`.
To open pgAdmin once it's healthy, run `mise pg:admin`.

| Service | Main checkout | How it connects |
| --- | --- | --- |
| Spring Boot | `127.0.0.1:8080` | [Spring Boot](../src/main/resources/application.yml) listens on `API_PORT` and connects to PostgreSQL on `PG_PORT`. |
| PostgreSQL | `127.0.0.1:15432` | Compose maps `PG_PORT` to container port `5432`. |
| pgAdmin | `127.0.0.1:15433` | Compose maps `PG_ADMIN_PORT` to container port `80`. pgAdmin reaches PostgreSQL over the Compose network. |

Run `mise daemons stop` in this checkout to stop the stack and keep its volumes.

## What changes in a worktree

- **Processes.** Mise derives the daemon namespace from the directory and
  its path. Use `api` and `pg` in every checkout. `mise daemons ls` shows the
  full IDs for the current project. `pitchfork list` shows all projects.
- **Ports.** Mise offsets the API port in a linked worktree. A stride of two
  keeps the PostgreSQL and pgAdmin ports together. Check `mise pg:status`
  for the actual values. Independent clones can still need
  [port overrides](#overriding-host-ports-with-mise).
- **Data.** The [checkout hash](per-checkout-resource-naming.md) in
  `COMPOSE_PROJECT_NAME` gives each checkout its own Compose resources.
  Switching branches in place preserves the data.

Follow the [linked worktree walkthrough](../README.md#working-in-a-linked-git-worktree)
to create and remove a checkout, including the choice to keep or delete its data.

## Overriding host ports with mise

Mise exports `PG_PORT` and `PG_ADMIN_PORT` from `port` and `ports.admin`
in `[daemons.pg]`. Compose, the API and the mise tasks use these values directly.
To pin the ports in one checkout, copy the full daemon definition into
`mise.local.toml` next to `mise.toml` and replace the automatic ports as shown.
Git ignores this file.

```toml
[daemons.pg]
run = "exec docker compose up"
ready_cmd = "docker compose exec -T postgres pg_isready -h 127.0.0.1 -U demo1 -d demo1"
proxy = false
port = 25434
ports.admin = 25435
```

If both clones run the API, copy `[daemons.api]` from `mise.toml` into
the same local file and change its `port` to an unused value such as `8081`.
For a one-off foreground override, use `SERVER_PORT=8081 mise api:start`.
Keep `SERVER_PORT` unset for the daemon so its health check uses the same
port as Spring Boot.

Stop running daemons before editing the ports, then start them again.
For detached runs, use `mise pg:start` to apply the changes.

In a mise-activated shell, scripts and `docker compose up` also inherit these
values. The `pg:status` and `pg:admin` tasks use `docker compose port` to look up
the ports the running containers actually use.

## Optional local HTTPS

Pitchfork can route a stable hostname to the API's assigned HTTP port. Only
the API uses the proxy here. The `pg` daemon sets `proxy = false`, so keep
using the direct PostgreSQL and pgAdmin ports.

### Configure the proxy once per machine

These commands set user-wide defaults in `~/.config/pitchfork/config.toml`.
The example uses an unprivileged HTTPS listener on port `8443`. Check existing
proxy settings first if you already use Pitchfork for another project.

```sh
pitchfork settings set proxy.enable true --global
pitchfork settings set proxy.https true --global
pitchfork settings set proxy.port 8443 --global
pitchfork proxy setup --dry-run
```

Review the plan before proceeding. On macOS the standard setup installs a
local certificate authority in your login keychain, configures DNS for
`*.localhost` and adds a firewall rule redirecting port `443` to `8443`.
Some steps require administrator approval. The supervisor runs as your user.

If a VPN or another service uses port `443`, consider the
[browser proxy option](https://pitchfork.jdx.dev/guides/port-management#browser-setup-with-pac).
Preview it with `pitchfork proxy setup --pac --dry-run`. It changes automatic
proxy settings and trusts the local certificate authority while avoiding
DNS changes and port redirects. Only clients that honor those settings use it.

Choose **one** setup method. For standard setup, run `pitchfork proxy setup`.
For the browser option, run `pitchfork proxy setup --pac`. Once setup finishes,
restart the shared supervisor when it's safe to interrupt other projects.
Skip the stop command if the supervisor is already stopped.

```sh
pitchfork supervisor stop
pitchfork supervisor start
pitchfork proxy doctor
```

See [Pitchfork's local proxy setup](https://pitchfork.jdx.dev/guides/port-management#local-proxy-setup)
for Linux instructions and platform-specific requirements.

### Register each checkout for on-demand startup

With the proxy running, run these commands inside each checkout. Repeat
registration after changing a daemon definition.

```sh
mise daemons register
mise daemons urls
```

Registration makes the daemons available without starting them. Open the
API URL from `mise daemons urls` and append `/quotes/4`. The first request
can start PostgreSQL, pgAdmin and the API. These examples use a main
directory named `docker-compose-postgres` and a worktree named `feature-123`.

| Checkout | API request |
| --- | --- |
| Main | `https://api.docker-compose-postgres.localhost:8443/quotes/4` |
| Linked worktree | `https://api.feature-123.docker-compose-postgres.localhost:8443/quotes/4` |

With the standard port redirect in place, you can omit `:8443`. Mise can
[show URLs even when the proxy is disabled](https://mise.jdx.dev/daemons/worktrees.html#stable-urls-per-worktree).
Use `pitchfork proxy status` to check what the supervisor is serving.

### Undo the proxy setup

Preview and reverse the system changes with `pitchfork proxy setup --undo --dry-run`
and `pitchfork proxy setup --undo`. Restore your previous proxy settings.
If you enabled the proxy just for this project, run
`pitchfork settings set proxy.enable false --global` and restart the supervisor.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| The API does not start | Run `mise daemons logs pg` and `mise daemons logs api`. Check the dependency first. |
| A port is busy | Check `mise daemons ls` and `mise pg:status`. Run [`mise pg:doctor`](../README.md#resolving-port-conflicts) to check database ports without stopping anything. |
| The direct API request works but HTTPS fails | Run `pitchfork proxy doctor`, check `pitchfork proxy status` and confirm the checkout is registered. |
| Old entries appear in `pitchfork list` | `pitchfork clean` clears stopped and failed records. An `available` daemon still has a definition. Use `pitchfork config list` to find its project and [preview cleanup](../README.md#working-in-a-linked-git-worktree) for removed worktrees. |
