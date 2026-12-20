![Java CI with Maven](https://github.com/asaikali/docker-compose-postgres/workflows/Java%20CI%20with%20Maven/badge.svg)

# Frictionless Local Postgres with Docker Compose

Start PostgreSQL and pgAdmin with a single Compose file. PostgreSQL
starts with two application logins and pgvector in `demo2`. The pgAdmin
connection is preconfigured. The optional Spring Boot API uses `demo1`.

## Quick start

With Docker running, check the configuration and start both services from
the repository root. To choose your own [administrator credentials](#overriding-administrator-credentials-with-mise),
set them before the first start.

```sh
docker compose config --quiet
docker compose up -d --wait
```

Open [pgAdmin](http://127.0.0.1:15433) and expand **Servers → Docker Compose → Databases**.
You should see `postgres`, `demo1` and `demo2`. Keep pgAdmin on loopback because
it provides administrator access without a login.

| Database | User | Local password | Purpose |
| --- | --- | --- | --- |
| `postgres` | `postgres` | `password` | Administration |
| `demo1` | `demo1` | `demo1` | Spring Boot API and Flyway |
| `demo2` | `demo2` | `demo2` | pgvector examples |

To try the [sample API](docs/spring-boot-integration.md), use JDK 25
(`mise install` supplies it), run `./mvnw spring-boot:run` and open
[a seeded quote](http://127.0.0.1:8080/quotes/4). Stop the API with Ctrl+C.
Run `docker compose down` to remove the containers and keep both volumes.

**Use the same environment for startup and shutdown.** If you use mise,
[each checkout gets its own Compose project](#compose-projects-by-checkout).
Outside a mise-activated shell, prefix Compose commands with `mise exec --`
to select that project.

## Architecture

![Spring Boot and pgAdmin connecting to PostgreSQL](diagrams/overview.svg)

[`compose.yaml`](compose.yaml) publishes PostgreSQL on `127.0.0.1:15432`
and pgAdmin on `127.0.0.1:15433`. The API runs on the host. Inside the
Compose network, pgAdmin connects directly to `postgres:5432`.
Development data persists in named volumes. The [integration tests](docs/spring-boot-integration.md#testcontainers)
use their own temporary PostgreSQL container.

## Guides

| Guide | What it covers |
| --- | --- |
| [Docker Compose architecture](docs/docker-compose-architecture.md) | Database initialization, health checks, pgvector, pgAdmin and storage |
| [Mise and Pitchfork](docs/mise-and-pitchfork.md) | Starting the stack, on-demand startup and optional local HTTPS |
| [Per-checkout resource naming](docs/per-checkout-resource-naming.md) | The hash contract, collision probabilities and reference implementations |
| [Reusing mise tasks](docs/reusing-mise-tasks.md) | Copying the PostgreSQL tasks or adapting them to another service |
| [Spring Boot integration](docs/spring-boot-integration.md) | REST endpoints, Flyway, Testcontainers and optional Compose support |

For more samples and articles, visit [adibsaikali.com](https://adibsaikali.com).

## Configuration

The table shows defaults for Compose and the sample API. Export overrides in your shell or put
them in the `[env]` section of `mise.local.toml`. With mise, configure
[port overrides](#overriding-host-ports-with-mise) on the `pg` daemon so
Compose and the API use the same worktree ports.

| Setting | Standalone default | Purpose |
| --- | --- | --- |
| `PG_PORT` | `15432` | PostgreSQL host port |
| `PG_IMAGE` | `pgvector/pgvector:pg19` | PostgreSQL image for Compose and Testcontainers |
| `PG_USER` | `postgres` | PostgreSQL administrator |
| `PG_PASSWORD` | `password` | PostgreSQL administrator password used by pgAdmin to connect |
| `PG_SHM_SIZE` | `256mb` | PostgreSQL shared memory limit |
| `PG_ADMIN_PORT` | `15433` | pgAdmin host port |
| `PG_ADMIN_IMAGE` | `dpage/pgadmin4:latest` | pgAdmin image |
| `PG_ADMIN_EMAIL` | `admin@example.com` | pgAdmin account email |
| `PG_ADMIN_PASSWORD` | `admin` | pgAdmin account password |
| `API_PORT` | `8080` | Local Spring Boot HTTP port |

### Overriding host ports with mise

Mise assigns `PG_PORT`, `PG_ADMIN_PORT` and `API_PORT` from the daemon
definitions. To pin ports in one clone, copy the relevant definition into
`mise.local.toml` and [replace its automatic ports](docs/mise-and-pitchfork.md#overriding-host-ports-with-mise).
For a one-off foreground API run, use `SERVER_PORT=8081 mise api:start`.

### Overriding administrator credentials with mise

Set `PG_USER` and `PG_PASSWORD` under `[env]` in the ignored `mise.local.toml`.
Check the [credential format](docs/docker-compose-architecture.md#overriding-administrator-credentials-with-mise)
before the first start. Changing these settings won't reset a login in an
[existing volume](docs/docker-compose-architecture.md#existing-volumes).

## Using mise

Mise reads [`mise.toml`](mise.toml) to select tools, set checkout-specific
names and ports, and run [tasks](.mise/tasks). For example, `mise pg:start`
starts the containers in the background and exits once they're ready.

For long-running processes, mise uses **Pitchfork** as a supervisor.
`mise daemons start api` starts PostgreSQL and pgAdmin, waits for PostgreSQL,
then starts Spring Boot. The [mise and Pitchfork guide](docs/mise-and-pitchfork.md)
explains how the pieces fit together, how to install Pitchfork and how to
[enable local HTTPS](docs/mise-and-pitchfork.md#optional-local-https).

### Prerequisites

| Tool | When you need it |
| --- | --- |
| mise and a POSIX shell (`sh`) | All tasks. On Windows, use WSL with Docker Desktop integration enabled. |
| [Pitchfork](docs/mise-and-pitchfork.md#install-the-tools) | The `mise daemons` workflow. The `pg:*` and `api:*` tasks work independently. |
| Docker with Compose | All `pg:*` tasks. Integration tests only need Docker. For `pg:doctor` and `pg:clean`, check that `docker compose volumes --help` lists the `--quiet` option. |
| `jq` | `pg:doctor`, `pg:clean`, `pg:fix` and `pg:start` declare it as a task dependency, so mise supplies it even when you copy only the PostgreSQL tasks and libraries. |
| `lsof` (optional) | Identify local processes listening on busy ports. |
| Bash inside the PostgreSQL container | Format the connection details printed by `pg:status` and `pg:start`. The supplied image includes Bash. |
| JDK | Only the demo API tasks. Run `mise install` to use the JDK from [`mise.toml`](mise.toml). |

### PostgreSQL and pgAdmin

Run these [mise tasks](.mise/tasks/pg) from the project directory. Check the
environment, start the services and open a SQL shell.

```sh
mise pg:doctor
mise pg:start
mise pg:psql
```

In an interactive terminal, `pg:logs`, `pg:psql` and `api:start` include the
checkout hash in the tab title, for example `psql · p8baa7ad`. This helps
distinguish sessions when several worktrees are open.

On WSL, `pg:admin` uses `wslview` or
`explorer.exe` to open the Windows browser, falling back to `xdg-open`.

| Command | Effect |
| --- | --- |
| `mise pg:doctor` | Check Docker, Compose, existing volumes and host ports without changing anything. |
| `mise pg:start` | Start PostgreSQL and pgAdmin and wait until they're ready. |
| `mise pg:status` | Show the checkout, Compose project, service health and connection details. |
| `mise pg:fix` | Find port conflicts and offer to stop conflicting containers. |
| `mise pg:logs` | Follow PostgreSQL and pgAdmin logs. Press Ctrl+C to exit and leave the services running. |
| `mise pg:psql` | Run `psql` inside the PostgreSQL container. |
| `mise pg:admin` | Open pgAdmin in your default browser if it's healthy. |
| `mise pg:stop` | Stop PostgreSQL and pgAdmin without deleting data. |
| `mise pg:clean` | Ask before removing the containers and **deleting PostgreSQL data and pgAdmin settings**. |

`pg:start` starts only PostgreSQL and pgAdmin in the background and waits up to
60 seconds for both health checks to pass. PostgreSQL must accept TCP connections
and pgAdmin must respond to an HTTP request at `/misc/ping`. If startup fails,
run `mise pg:status` to check each service and `mise pg:logs` to investigate.

`pg:status` prints the checkout path, root hash and Compose project name.
The API URL shows the configured port even when the API is stopped.
When healthy, PostgreSQL shows its JDBC URL and `psql` command, and pgAdmin
shows its browser URL. The task exits with an error if Docker can't report
health or a healthy service has no usable published port.

The `pg:status` connection details and `pg:psql` default to the administrative
`postgres` database. Both tasks read `POSTGRES_USER` and `POSTGRES_PASSWORD`
from the running container. The `psql` command printed by `pg:start` and
`pg:status` includes the administrator password, so avoid sharing their output.

With PostgreSQL running, use `mise pg:psql` to open a SQL shell without
installing `psql` locally. Type `\q` to exit. Pass arguments after `--` to
select an application user and database or inspect the installed extensions.

```bash
mise pg:psql -- -U demo1 -d demo1 -c 'SELECT current_user, current_database();'
mise pg:psql -- -U demo2 -d demo2 -c '\dx'
```

Run `mise pg:psql --help` for task help or `mise pg:psql -- --help` for
the PostgreSQL client's options.

### Demo API

The [API tasks](.mise/tasks/api) use the project's Maven Wrapper.

| Command | Maven Wrapper goals | Effect |
| --- | --- | --- |
| `mise api:start` | `spring-boot:run` | Run the demo API in the foreground on this checkout's port. Press Ctrl+C to stop. |
| `mise api:build` | `verify` | Run the tests and package the executable JAR in `target/`. |
| `mise api:clean` | `clean` | Remove Maven build output from `target/`. |

Start PostgreSQL before launching the API. The API fails to start if it
cannot connect to the database.

```bash
mise pg:start
mise api:start
```

Spring Boot reads `API_PORT` from the environment and defaults to `8080`.
Mise assigns the same port to the foreground task and the API daemon in
each checkout. Run `mise exec -- printenv API_PORT` to see the port for
your worktree.

Ctrl+C stops the API and leaves PostgreSQL and pgAdmin running. Use
`mise pg:stop` when you're done with them.

### Running the CI checks locally

Start Docker and use a Compose version that supports `docker compose volumes --quiet`.
The checks use Git, Bash, curl and shasum. From the repository root, use mise
to install JDK 25 and jq and run the checks.

```sh
mise install
mise exec shellcheck -- shellcheck -x .mise/tasks/*/* .mise/lib/*.sh tests/compose.sh
mise exec -- docker compose config --quiet
mise exec -- ./mvnw -B package
mise exec -- tests/compose.sh
```

Maven runs the [Testcontainers tests](docs/spring-boot-integration.md#testcontainers)
and builds the API JAR. The [Compose test](tests/compose.sh) starts PostgreSQL
and pgAdmin in two temporary Git worktrees, checks database ownership and
pgvector, and runs the JAR against one worktree. It removes the other stack's
data and checks that the API still returns the expected quote. The script
cleans up its temporary projects on exit.

### Running the stack with Pitchfork

After [installing Pitchfork](docs/mise-and-pitchfork.md#install-the-tools),
use `mise daemons start pg` for PostgreSQL and pgAdmin or start the whole
stack with `api`. Use one workflow at a time in a checkout. Both the
foreground tasks and the daemons use the same ports and containers.

```sh
mise daemons start api
mise exec -- sh -c 'curl -fsS "http://127.0.0.1:$API_PORT/quotes/4"'
mise daemons stop
```

### Compose projects by checkout

[`mise.toml`](mise.toml) sets two variables for every checkout, including
ordinary clones, linked Git worktrees and copies without a `.git` directory.

```toml
[env]
PROJECT_ROOT_HASH = "p{{ config_root | canonicalize | hash(algorithm='sha256', len=7) }}"
COMPOSE_PROJECT_NAME = "docker-compose-postgres-{{ env.PROJECT_ROOT_HASH }}"
```

For example, `/workspace/docker-compose-postgres` gets the project name
`docker-compose-postgres-p8baa7ad`. Compose uses it to name the containers,
network and both data volumes. The databases inside PostgreSQL keep their
names, `demo1` and `demo2`. Switching branches keeps the same data. Moving
the checkout to a new path normally selects fresh volumes.

Check the active names and containers from any directory in the checkout.

```sh
mise exec -- env | grep -E '^(PROJECT_ROOT_HASH|COMPOSE_PROJECT_NAME)='
mise exec -- docker compose ps
```

**Host ports are separate.** In linked worktrees, mise shifts the API port by
the worktree slot and both database service ports by twice that slot.
This keeps PostgreSQL and pgAdmin on consecutive ports.
Two ordinary clones still request the same default ports. To run both at
once, [override the host ports](#overriding-host-ports-with-mise) in one clone.

See [Per-checkout resource naming](docs/per-checkout-resource-naming.md) for the
`PROJECT_ROOT_HASH` contract, design choices, collision probabilities and
reference implementations.

### Working in a linked Git worktree

From the main checkout, create a worktree and start the API with its database.
Mise gives each worktree its own daemon IDs and assigns its ports automatically.
Use the short names `pg` and `api` inside either checkout.

```sh
main_checkout=$(pwd -P)
git worktree add -b feature-123 ../feature-123
cd ../feature-123
mise daemons start api
mise daemons ls
mise daemons urls
mise pg:status
```

When you're done, commit your changes and stop the daemons from the worktree root.

```sh
mise daemons stop
```

**To discard the worktree's database and pgAdmin settings**, run `mise pg:clean`
now and check the project name before confirming. Skip that step to keep the
volumes. In the same shell, remove the containers, network and worktree.

```sh
mise exec -- docker compose down
cd "$main_checkout"
git worktree remove ../feature-123
mise daemons prune --dry-run
```

Check the preview before running `mise daemons prune`. It can delete daemon
state and data for other projects and worktrees you've removed. It leaves
Docker Compose volumes alone.

### Resolving port conflicts

Run `mise pg:doctor` before startup or while the stack is running.
It checks Docker and Compose, lists existing managed volumes and checks
both host ports. It treats this project's own containers as expected.
It exits nonzero on conflicts or failed checks. If `lsof` is unavailable
it warns and skips the local process check. It never stops a service.

For an interactive review, run `mise pg:fix`. It reads the same Compose
configuration, skips containers from this stack and asks before stopping
each conflicting container. Press Enter to leave the container running.
Local processes are only reported. Without a terminal the task reports all
conflicts without stopping anything.

If both services request the same address and port, [change one of the
ports](#overriding-host-ports-with-mise). After resolving a conflict,
run `mise pg:start` again.

### Cleaning up

Run `mise pg:stop` to keep your data. To remove both containers and
**permanently delete PostgreSQL data and pgAdmin settings**, run
`mise pg:clean`. Check the Compose project name in the prompt. Type `y` or
`yes` to confirm, or press Enter to cancel.
Cleanup leaves external volumes and volumes from earlier names in place.

Without an interactive terminal, `pg:clean` exits with an error before making
any changes unless you pass `--force`. Use this command to skip the prompt in
automation.

```bash
mise pg:clean --force
```
