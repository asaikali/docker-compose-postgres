![Java CI with Maven](https://github.com/asaikali/docker-compose-postgres/workflows/Java%20CI%20with%20Maven/badge.svg)

# Frictionless Local Postgres with Docker Compose

## Quick start

You need Docker with Compose. Run `docker compose config --quiet` from the
repository root to check that Compose can read [`compose.yaml`](compose.yaml),
including its inline configuration files.

For the optional Spring Boot sample and its tests, run `mise install` to install
the JDK and `jq` specified in [`mise.toml`](mise.toml). The Maven Wrapper
downloads Maven for you.

With mise, [each checkout gets its own Compose project](#compose-projects-by-checkout).
Use the same environment for startup and shutdown. Outside a mise-activated
shell, prefix the Compose commands below with `mise exec --` to use that project.

Compose binds both PostgreSQL and pgAdmin to `127.0.0.1` for local development.
Keep pgAdmin local because it provides administrator access to PostgreSQL without a login.

To choose a different [administrator login](#overriding-administrator-credentials-with-mise),
set it before the first startup. If you already have a database volume, see
[existing volumes](#existing-volumes) before changing credentials.

1. From the repository root, run `docker compose up -d --wait` to start PostgreSQL
   and pgAdmin and wait until both are ready.
2. Open [pgAdmin](http://127.0.0.1:15433) and expand **Servers → Docker Compose → Databases**.
   You should see `demo1` and `demo2` alongside the default `postgres` database.
3. Optionally, run `./mvnw spring-boot:run` and open [the sample API](http://127.0.0.1:8080/).
4. When you're done, stop the application and run `docker compose down` to remove the
   containers while keeping both data volumes.

The [optional mise tasks](#using-mise) manage PostgreSQL and pgAdmin and let you
build and run the demo API. To start the whole stack with one command or give
each worktree its own local HTTPS URL, see [mise and Pitchfork](mise-and-pitchfork.md).

Check out my blog [adibsaikali.com](https://adibsaikali.com) for a nice directory of other samples
and technical posts. Full details of how the sample works below.

## Configuration

Compose supplies the defaults below. Export overrides in your shell or put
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

When upgrading, stop the API and the old database daemon before switching
versions. Update any local overrides to the names above and run
`mise daemons start api`. Keep the same PostgreSQL credentials for
[existing volumes](#existing-volumes).

## Overview

PostgreSQL is a very powerful open source database that is available everywhere from
laptops to cloud providers. I have been using postgres for decades starting
in 1998. There are two distinct ways that I use postgres on my dev workstation.

* ephemeral mode to execute automated tests
* persistent mode during development and manual testing

For integration tests I use [Testcontainers](https://www.testcontainers.org/) to launch
a fresh PostgreSQL container for each Spring test application context. Tests that share
the context also share the database.

As I write code and manually interact with the application I am working on I want to inspect the
PostgreSQL database the application is talking to. For many years I got away with installing
PostgreSQL on my dev machine. Every time a new developer joins the project they have to
install PostgreSQL on their workstation, then run a script to create the development database.
If the developer is working on two different applications that use different versions of PostgreSQL
then local workstation setup gets more complicated. Docker compose can significantly reduce local
development environment setup friction.

This repo provides a frictionless Docker Compose configuration for pgAdmin and PostgreSQL
with pre-configured connectivity and passwords. The sections below explain how each part
of the configuration works.

## Docker Compose Configuration

### Architecture

[PgAdmin 4](https://www.pgadmin.org/) is the graphical interface for working with Postgres, it is
a single page JavaScript web application with a python backend.  The diagram below shows the
relationship between the various applications, containers, virtual machines running on a typical
Docker desktop installed on MacOS or Windows.

![Overview](diagrams/overview.svg)

On a Linux workstation there is no need for a virtual machine since the docker daemon can run
natively. The port numbers on the diagram are the same for Docker on Linux.

### PostgreSQL Container

The `postgres` service in [`compose.yaml`](compose.yaml) runs PostgreSQL with pgvector.

```yaml
services:
  postgres:
    image: "${PG_IMAGE:-pgvector/pgvector:pg19}"
    shm_size: "${PG_SHM_SIZE:-256mb}"
    environment:
      POSTGRES_USER: "${PG_USER:-postgres}"
      POSTGRES_PASSWORD: "${PG_PASSWORD:-password}"
      # POSTGRES_DB can create a single database on first startup.
      # The SQL below creates both databases with their own owners instead.
      # POSTGRES_DB: "demo1"
    ports:
      - "127.0.0.1:${PG_PORT:-15432}:5432"
    volumes:
      - postgres:/var/lib/postgresql
    configs:
      - source: postgres_init
        target: /docker-entrypoint-initdb.d/docker_postgres_init.sql
    healthcheck:
      test: ["CMD-SHELL", 'pg_isready -h 127.0.0.1 -U "$${POSTGRES_USER}" -d postgres']
      interval: 5s
      timeout: 3s
      retries: 12
    restart: unless-stopped
```

#### pgvector

This repo uses the [pgvector](https://github.com/pgvector/pgvector) image
specified in [`compose.yaml`](compose.yaml). The pgvector image
is built on top of the official PostgreSQL image — it's fully compatible with the same
environment variables, init scripts, and volume mounts — but includes the pgvector extension
pre-installed. pgvector adds vector similarity search to PostgreSQL, which is useful for
AI/ML applications that work with embeddings.

The [initialization script](#inline-config-files) connects to `demo2` before
enabling the extension. The sample API uses `demo1`, which has no vector extension.

Compose and [Testcontainers](#testcontainers) both read `PG_IMAGE` and
independently default to `pgvector/pgvector:pg19`. Export `PG_IMAGE` in
your shell or set it under `[env]` in `mise.local.toml` for your checkout.
For example, to select a specific pgvector release for PostgreSQL 19, use
`PG_IMAGE = "pgvector/pgvector:1.0.0-pg19"`.

To use standard PostgreSQL with a **new data volume**, set `PG_IMAGE` to
`postgres:19` and remove the last two lines of `configs.postgres_init.content`
(`\connect demo2` and `CREATE EXTENSION vector;`). Keep the users and databases.
The standard image lacks pgvector, so `CREATE EXTENSION vector;` would fail during
initialization. If an existing database uses vector data, keep the pgvector image
until you've migrated that data.

#### Shared Memory (`shm_size`)

In this Linux container, PostgreSQL uses anonymous `mmap` for its main shared memory
region, including `shared_buffers`. It uses POSIX dynamic shared memory for work
such as parallel queries. Those allocations can exhaust `/dev/shm` and cause
`could not resize shared memory segment: No space left on device` even when the
database volume has free space.

The default `PG_SHM_SIZE` of `256mb` raises Docker's default `/dev/shm` limit from 64 MiB to 256 MiB
without reserving that memory up front. See the
[PostgreSQL memory settings](https://www.postgresql.org/docs/current/runtime-config-resource.html)
for the distinction between `shared_memory_type` and `dynamic_shared_memory_type`.

#### Database Credentials

[`compose.yaml`](compose.yaml) defaults `PG_USER` to `postgres`
and `PG_PASSWORD` to `password` for both standalone and mise
daemon runs. Compose passes the values to PostgreSQL as `POSTGRES_USER` and
`POSTGRES_PASSWORD` and uses them to populate pgAdmin's
[server definition and password file](#inline-config-files).
To override them, export both variables in your shell or
[set them in `mise.local.toml`](#overriding-administrator-credentials-with-mise).

The [PostgreSQL image](https://github.com/docker-library/docs/blob/master/postgres/README.md)
creates the administrator when it initializes an empty data directory.
pgAdmin and the administrative mise tasks use this login. The API and Flyway
use the separate `demo1` login created by the [SQL script](#inline-config-files).

| Database | User | Local password | Purpose |
| --- | --- | --- | --- |
| `postgres` | `postgres` | `password` | Administration |
| `demo1` | `demo1` | `demo1` | Spring Boot API and Flyway |
| `demo2` | `demo2` | `demo2` | pgvector example |

These example passwords are for local development only. The output of
`docker compose config` includes the resolved password, so avoid sharing it. See
[overriding administrator credentials](#overriding-administrator-credentials-with-mise)
to choose a different login for your checkout.

#### Port Mapping

Compose publishes PostgreSQL on `127.0.0.1:15432` so only applications on the
workstation can connect through the published port. Using `15432` avoids conflicts
with a local PostgreSQL installation on `5432`. Set `PG_PORT` to
change the host port.

```yaml
ports:
  - "127.0.0.1:${PG_PORT:-15432}:5432"
```

Open pgAdmin at [http://127.0.0.1:15433](http://127.0.0.1:15433).
Set `PG_ADMIN_PORT` to change the host port while keeping the loopback binding.
pgAdmin connects directly to `postgres:5432` over the Compose network.
If you use mise, [override the host ports in `mise.local.toml`](#overriding-host-ports-with-mise).

#### Creating Databases

For a single database, you can set `POSTGRES_DB` and let the PostgreSQL image
create it on first startup. If you omit it, the image defaults to the name
of `POSTGRES_USER`. With a custom administrator name, the image also creates a
database with that name. The health check, pgAdmin and mise tasks continue to
use the built-in `postgres` database for administration.

This project leaves `POSTGRES_DB` unset and creates both application databases
in [one SQL script](#inline-config-files). Compose mounts it in the image's
initialization directory.

```yaml
configs:
  - source: postgres_init
    target: /docker-entrypoint-initdb.d/docker_postgres_init.sql
```

The script creates two login roles without superuser privileges. Each
`CREATE DATABASE ... OWNER ...` assigns the database to its matching role.
To add another service, repeat the `CREATE USER` and `CREATE DATABASE` pair.
Use `\connect` to select the database before installing any extensions.

##### Existing volumes

The image runs initialization scripts only when the data directory is empty.
Restarting or recreating a container with an existing volume skips these scripts.
Changing the administrator settings in mise or Compose updates the credentials
pgAdmin tries to use. It does not rename a PostgreSQL role or reset its password.
For an existing volume, update the login in PostgreSQL as well. For a password
change, run `mise pg:psql` with the current settings, enter `\password`, and
then update your local settings and run `mise pg:start`.

A volume created with the previous setup may lack the `demo1` login the API
now uses, even if the PostgreSQL health check passes.

To keep existing data, back it up and migrate the roles and ownership in place.
Create the missing logins and transfer ownership of each database to its matching
role. Existing tables retain their owners, so also transfer the `quotes` and
`flyway_schema_history` tables in `demo1` if they were created by `postgres`.

> [!WARNING]
> For disposable data, `mise pg:clean` followed by `mise pg:start` initializes
> a fresh environment. Cleanup **deletes PostgreSQL data and pgAdmin settings**.
> `docker compose down -v` also removes the volumes. Use `docker compose down`
> to keep them.

#### How the PostgreSQL Health Check Works

Docker runs [`pg_isready`](https://www.postgresql.org/docs/current/app-pg-isready.html)
inside the PostgreSQL container every five seconds. This utility comes with
PostgreSQL and checks whether the server is accepting connections.

```yaml
test: ["CMD-SHELL", 'pg_isready -h 127.0.0.1 -U "$${POSTGRES_USER}" -d postgres']
```

[`CMD-SHELL`](https://docs.docker.com/reference/compose-file/workload-spec#healthcheck)
tells Docker to run the command through the container's shell (`/bin/sh`).
The [double dollar sign](https://docs.docker.com/reference/compose-file/interpolation/)
leaves `$${POSTGRES_USER}` for the container's shell to expand. The check
targets the administrative `postgres` database. With the default user it runs

```sh
pg_isready -h 127.0.0.1 -U postgres -d postgres
```

`-U` specifies the user and `-d` specifies the database. The check passes when
`pg_isready` exits with code `0`, meaning the server is accepting connections.
It can report readiness even with incorrect credentials, so a passing check
doesn't guarantee that an application can sign in or run a query.

The pgAdmin health check uses `CMD` to run `wget` directly because all its
arguments are fixed.

##### Why the PostgreSQL Health Check Uses TCP

When the data directory is empty, the [PostgreSQL image's startup script](https://github.com/docker-library/postgres/blob/master/docker-entrypoint.sh)
starts a temporary server that accepts connections only through a Unix domain
socket. The initialization script creates the roles and databases on that
server and enables `vector` in `demo2`. The image then stops the temporary
server and starts PostgreSQL with TCP connections enabled.

Without `-h`, `pg_isready` would use the local socket in this container and
could report success while the SQL was still running. The health check uses
`-h 127.0.0.1` to test TCP inside the container, so `pg:start` waits for the
server that applications will connect to.

### pgAdmin Container

The `pgadmin` service connects to PostgreSQL over the [Compose network](#network).

```yaml
services:
  pgadmin:
    image: "${PG_ADMIN_IMAGE:-dpage/pgadmin4:latest}"
    environment:
      PGADMIN_DEFAULT_EMAIL: "${PG_ADMIN_EMAIL:-admin@example.com}"
      PGADMIN_DEFAULT_PASSWORD: "${PG_ADMIN_PASSWORD:-admin}"
      PGADMIN_CONFIG_SERVER_MODE: "False"
      PGADMIN_CONFIG_MASTER_PASSWORD_REQUIRED: "False"
      PGADMIN_REPLACE_SERVERS_ON_STARTUP: "True"
      PGADMIN_CONFIG_CONSOLE_LOG_LEVEL: 30
      GUNICORN_ACCESS_LOGFILE: "/dev/null"
    ports:
      - "127.0.0.1:${PG_ADMIN_PORT:-15433}:80"
    volumes:
      - pgadmin:/var/lib/pgadmin
    configs:
      - source: pgadmin_servers
        target: /pgadmin4/servers.json
      - source: pgadmin_passfile
        target: /tmp/pgpassfile
        uid: "5050"
        mode: 0600
    healthcheck:
      test: ["CMD", "wget", "-q", "-O", "/dev/null", "http://127.0.0.1/misc/ping"]
      interval: 5s
      timeout: 3s
      retries: 12
    restart: unless-stopped
```

Set `PG_ADMIN_IMAGE` to pin a release. The default is `dpage/pgadmin4:latest`.
The `dpage` namespace belongs to Dave Page, the lead developer and
maintainer of the pgAdmin project — this is the official container image for pgAdmin.

#### Password File

Compose mounts the [`pgadmin_passfile` config](#inline-config-files) at
`/tmp/pgpassfile`. The `PassFile` field in `servers.json` tells pgAdmin where
to find it. With the default credentials, the file contains one line.

```text
postgres:5432:*:postgres:password
```

The fields are host, port, database, username and password. The `*` matches
every database on `postgres:5432`. See the [credential limitations](#overriding-administrator-credentials-with-mise)
before choosing a custom login.

The [pgAdmin container](https://www.pgadmin.org/docs/pgadmin4/latest/container_deployment.html)
runs as user ID `5050`. The mount sets `uid: "5050"` and `mode: 0600` so only
that user can read the file. On Unix, PostgreSQL clients ignore a
[password file](https://www.postgresql.org/docs/current/libpq-pgpass.html)
if other users have access. To check the permissions in a running container,
run `docker compose exec pgadmin stat -c '%u %a' /tmp/pgpassfile`. Expect
`5050 600`.

#### Environment

We set `PGADMIN_CONFIG_SERVER_MODE: "False"` to run pgAdmin in desktop mode,
which skips the web login. Server mode requires users to sign in. Desktop mode
doesn't restrict network access. Docker's [port mappings](#port-mapping) determine
which host interfaces accept connections.

Even though pgAdmin is running in desktop mode we still need to set up an admin
username and password using the environment variables below.

```yaml
environment:
  PGADMIN_DEFAULT_EMAIL: "${PG_ADMIN_EMAIL:-admin@example.com}"
  PGADMIN_DEFAULT_PASSWORD: "${PG_ADMIN_PASSWORD:-admin}"
```

The pgAdmin [master password](https://www.pgadmin.org/docs/pgadmin4/latest/master_password.html)
protects saved server passwords when an operating system password store is unavailable.
We disable that prompt with `PGADMIN_CONFIG_MASTER_PASSWORD_REQUIRED: "False"`.
PostgreSQL still requires a password for the network connection. We supply it
through a password file.

#### Server Configuration

You can define a database connection through the pgAdmin interface.

<img src="diagrams/pgAdminConnect.png" width="400" height="500" title="PgAdmin">

Compose substitutes `${PG_USER:-postgres}` directly into the
[`pgadmin_servers` JSON](#inline-config-files) and mounts it at
`/pgadmin4/servers.json`. The `PassFile` field points to `/tmp/pgpassfile`,
so the password stays out of the server definition.

The [pgAdmin container](https://www.pgadmin.org/docs/pgadmin4/latest/container_deployment.html)
reloads the server definition on every start because
`PGADMIN_REPLACE_SERVERS_ON_STARTUP` is `"True"`. The `pgadmin` volume
preserves other settings across restarts.

### Volumes, Configs, and Network

```yaml
volumes:
  postgres:
  pgadmin:
```

The `postgres` volume stores the databases and the `pgadmin` volume stores
pgAdmin settings. Both survive container removal with `docker compose down`.

Compose mounts `postgres` at `/var/lib/postgresql`. The
[PostgreSQL image](https://github.com/docker-library/docs/blob/master/postgres/README.md#pgdata)
sets `PGDATA` to `/var/lib/postgresql/<major>/docker`, where `<major>` is
the PostgreSQL major version.

#### Inline Config Files

The `content` field in the top-level `configs` section lets you define small
configuration files directly in `compose.yaml`. Compose mounts the content as
a read-only file inside the container at the path specified by `target`.

```yaml
configs:
  postgres_init:
    content: |
      -- Standard PostgreSQL database for the sample API
      CREATE USER demo1 WITH PASSWORD 'demo1';
      CREATE DATABASE demo1 OWNER demo1;

      -- PostgreSQL database with vector support
      CREATE USER demo2 WITH PASSWORD 'demo2';
      CREATE DATABASE demo2 OWNER demo2;

      \connect demo2
      CREATE EXTENSION vector;
  pgadmin_passfile:
    content: |
      postgres:5432:*:${PG_USER:-postgres}:${PG_PASSWORD:-password}
  pgadmin_servers:
    content: |
      {
        "Servers": {
          "1": {
            "Name": "Docker Compose",
            "Group": "Servers",
            "Port": 5432,
            "Username": "${PG_USER:-postgres}",
            "Host": "postgres",
            "SSLMode": "prefer",
            "MaintenanceDB": "postgres",
            "PassFile": "/tmp/pgpassfile"
          }
        }
      }
```

The `postgres_init` script runs as the administrator. `\connect demo2` switches
databases and keeps the same user, so the administrator installs `vector`.
The `pgadmin_servers` config tells pgAdmin to connect to the administrative
`postgres` database using the [password file](#password-file) supplied by
`pgadmin_passfile`.

#### Network

Compose creates a network named `<project>_default` and registers each service
in DNS. Within that network, pgAdmin always reaches PostgreSQL at `postgres:5432`.
By default, Compose derives the [project name](https://docs.docker.com/compose/how-tos/project-name/)
from the directory containing `compose.yaml`. With mise, the
[project name includes a hash of the checkout path](#compose-projects-by-checkout).

## Using mise

Mise reads [`mise.toml`](mise.toml) to select tools, set checkout-specific
names and ports, and run [tasks](.mise/tasks). For example, `mise pg:start`
starts the containers in the background and exits once they're ready.

For long-running processes, mise uses **Pitchfork** as a supervisor.
`mise daemons start api` starts PostgreSQL and pgAdmin, waits for PostgreSQL,
then starts Spring Boot. The [mise and Pitchfork guide](mise-and-pitchfork.md)
explains how the pieces fit together, how to install Pitchfork and how to
[enable local HTTPS](mise-and-pitchfork.md#optional-local-https).

### Prerequisites

| Tool | When you need it |
| --- | --- |
| mise and a POSIX shell (`sh`) | All tasks. On Windows, use WSL with Docker Desktop integration enabled. |
| [Pitchfork](mise-and-pitchfork.md#install-the-tools) | The `mise daemons` workflow. The `pg:*` and `api:*` tasks work independently. |
| Docker with Compose | All `pg:*` tasks. Integration tests only need Docker. For `pg:clean`, check that `docker compose volumes --help` lists the `--quiet` option. |
| `jq` | `pg:clean`, `pg:fix` and `pg:start` declare it as a task dependency, so mise supplies it even when you copy only the PostgreSQL tasks and libraries. |
| `lsof` (optional) | Identify local processes listening on busy ports. |
| Bash inside the PostgreSQL container | Format the connection details printed by `pg:status` and `pg:start`. The supplied image includes Bash. |
| JDK | Only the demo API tasks. Run `mise install` to use the JDK from [`mise.toml`](mise.toml). |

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

**Host ports are separate.** Mise offsets ports for linked worktrees.
Two ordinary clones still request the same default ports. To run both at
once, [override the host ports](#overriding-host-ports-with-mise) in one clone.

See [Per-checkout resource naming](per-checkout-resource-naming.md) for the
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

### PostgreSQL and pgAdmin

Use the [mise tasks](.mise/tasks/pg) to manage just `postgres` and `pgadmin`
when your Compose project includes other services.

On WSL, `pg:admin` uses `wslview` or
`explorer.exe` to open the Windows browser, falling back to `xdg-open`.

| Command | Effect |
| --- | --- |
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
The task reports database and pgAdmin health without waiting. It shows the JDBC URL and
`psql` command when PostgreSQL is healthy and the browser URL when pgAdmin is
healthy. A successful `pg:start` prints the same details. A stopped or starting
service appears as `not ready`. If Docker cannot report health or a healthy
service has no usable published port, `pg:status` exits with an error.

`pg:admin` checks pgAdmin's health and published port before opening your
browser. If pgAdmin is still starting, the task exits immediately and asks
you to retry in a few seconds.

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

### Running Compose as a mise daemon

The `pg` daemon runs PostgreSQL and pgAdmin together. Once you've
[set up Pitchfork](mise-and-pitchfork.md#install-the-tools), run these
commands from the checkout you want to use.

```sh
mise daemons start pg
mise pg:status
mise pg:admin
mise daemons stop pg
```

The daemon runs `docker compose up` in the foreground under Pitchfork. Use
`mise pg:status` to see when both services are healthy. Stopping the
daemon keeps the data volumes. The existing `mise pg:start` and `mise pg:stop`
tasks still work independently for detached Compose runs.

The main checkout uses PostgreSQL on `127.0.0.1:15432` and pgAdmin on
`127.0.0.1:15433`. In a linked Git worktree, mise shifts both ports by twice
the worktree slot, keeping each pair together. The daemon uses the same
[checkout-specific Compose project](#compose-projects-by-checkout) as the
`pg:*` tasks. The demo API inherits the PostgreSQL port
when launched with `mise api:start` or the `api` daemon.

### Running the API as a mise daemon

`mise daemons start api` starts `pg` first, waits for PostgreSQL to accept
TCP connections, then runs `./mvnw spring-boot:run`. The API is ready when
`/actuator/health` succeeds. It uses port `8080` in the main checkout and
a worktree-specific `API_PORT` in linked worktrees.

```sh
mise daemons start api
mise exec -- sh -c 'curl -fsS "http://127.0.0.1:$API_PORT/quotes/4"'
mise daemons stop api
mise daemons stop pg
```

### Overriding host ports with mise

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

### Overriding administrator credentials with mise

Before starting the database for the first time, add your overrides to
the `[env]` section of `mise.local.toml` in the repository root. Git ignores
this file.

```toml
[env]
PG_USER = "local_admin"
PG_PASSWORD = "local-only-example"
```

Choose credentials that work with both formats.

- **Username** — Use a simple role name with letters, digits and underscores.
  Reserve `demo1` and `demo2` for the application roles. Compose inserts the
  username into JSON without escaping double quotes, backslashes or control
  characters.
- **Username and password** — Use single-line values without colons (`:`) or
  backslashes (`\`). The [password file format](https://www.postgresql.org/docs/current/libpq-pgpass.html)
  requires escaping those characters, and Compose inserts the values as given.
- **Dollar signs in mise** — [mise expands environment references](https://mise.jdx.dev/environments/).
  Write `$$` for a literal dollar sign before a variable name.

If you already have PostgreSQL data, follow the
[existing volume instructions](#existing-volumes) before changing the credentials.
Run `mise daemons start pg` or `mise pg:start` to start both services. Once
pgAdmin is healthy, run `mise pg:admin` to open it.
The PostgreSQL administrator login is separate from pgAdmin's own
`PG_ADMIN_EMAIL` and `PG_ADMIN_PASSWORD` settings.

Use the same environment whenever you run `docker compose up`. Outside an
activated shell, run `mise exec -- docker compose up -d --wait` to load your
overrides. Otherwise Compose can recreate pgAdmin with the default login
while the database volume retains your custom login.

### Resolving port conflicts

If a port is busy, run `mise pg:fix`. The task uses `jq` supplied by mise to
read the requested ports from the resolved Compose configuration, including
any overrides in `mise.local.toml`.

The task checks the configuration first. If PostgreSQL and pgAdmin request
the same TCP port on overlapping host addresses, choose different values for
`PG_PORT` and `PG_ADMIN_PORT`. If a mapping is missing, check
the service name and container port in [`pg:fix`](.mise/tasks/pg/fix) against
`compose.yaml`.
Either error stops the scan before the task offers to stop any containers.

- **Docker containers** — The task shows each conflicting container and its
  ports. Type `y` or `yes` to stop that container, or press Enter to skip it.
  It ignores this project's `postgres` and `pgadmin` containers.
- **Local processes** — For ports Docker hasn't claimed, the task uses `lsof`
  to show the command, PID, and user of each visible listener. It never offers
  to stop local processes. If `lsof` is unavailable, the task warns you and
  skips this check. If `lsof` reports an inspection error, the task fails.

Without an interactive terminal, the task only reports conflicts. After freeing
the ports or choosing different ones, run `mise pg:start` again.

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

### Reusing the tasks

Copy `.mise/lib/` and the task directories you need into the same relative
locations in your project. For example, a project using only PostgreSQL and
pgAdmin needs the following files.

```text
compose.yaml
.mise/
  lib/docker.sh
  lib/terminal.sh
  tasks/pg/
```

Keep the task scripts executable and run them through mise. You can omit
this repository's `mise.toml` when copying just the PostgreSQL tasks. Mise sets
`MISE_PROJECT_ROOT` to the project directory, so tasks at any depth can load
the same libraries. The `:?` stops the script if the variable is unset or empty.

Use the POSIX shell's `.` command to load the helpers in the current shell.
For example, this task shows the service status and opens pgAdmin when ready.

```sh
#!/bin/sh
set -eu
. "${MISE_PROJECT_ROOT:?}/.mise/lib/terminal.sh"
. "${MISE_PROJECT_ROOT:?}/.mise/lib/docker.sh"

show_status postgres pgadmin
port=$(ready_port pgadmin 80) || die "pgAdmin is not ready."
open_browser "http://127.0.0.1:$port"
```

[`terminal.sh`](.mise/lib/terminal.sh) handles terminal titles, coloured messages,
confirmation prompts and opening URLs. Set `NO_COLOR=1` to disable colours.
Redirected output automatically uses plain text.

[`docker.sh`](.mise/lib/docker.sh) provides read-only Compose helpers. Pass the
service name from your Compose file and the port **inside** the container.
`published_port` returns the current host port. Use `ready_port` when the
service must also pass its health check.

Add `#MISE tools={jq="latest"}` to tasks that use `project_volumes` or the
port conflict helpers. Use `check_port` to diagnose a failed port mapping
during startup. For a full conflict scan, pass
service and container port pairs to `configured_ports`, e.g. `configured_ports cache:6379`.
See [`pg:fix`](.mise/tasks/pg/fix) for how to combine `conflicting_containers`
and `local_listeners` while keeping prompts and container shutdown in the task.

Keep the service and volume keys `postgres` and `pgadmin` and include both
health checks so `pg:start` and `pg:status` can detect readiness.
`pg:clean` calls `project_volumes postgres pgadmin` to find the current project's
volumes by their keys in the top-level `volumes` section. The helper checks
the resolved volume names and Compose labels, so it works even after `pg:stop`.
Other services, their volumes, and the network stay in place.

#### Adapting the tasks to another service

Copy the tasks you need into a new directory such as `.mise/tasks/redis/`.
Keep the shared libraries unchanged. Use this checklist to adapt the scripts
and their `#MISE` descriptions to your Compose file.

| What to change | PostgreSQL | Redis example |
| --- | --- | --- |
| Task namespace and command hints | `pg` | `redis` |
| Compose service name | `postgres` | `cache` |
| Container port passed to the helpers | `5432` | `6379` |
| Host port override in Compose and `check_port` | `PG_PORT` | `REDIS_PORT` |
| Volume key passed to `project_volumes` | `postgres` | `cache_data` |
| Health check in Compose | `pg_isready` | `redis-cli ping` |
| Interactive client inside the container | `psql` | `redis-cli` |

For a mapping like `127.0.0.1:26379:6379`, use `configured_ports cache:6379`.
The helper reads the host port from Compose. Remove the pgAdmin references
for a single service and replace the PostgreSQL connection details in `status`.
The `start` task runs `.mise/tasks/pg/status` directly, so update that path
to `.mise/tasks/redis/status` too.

Before running `clean`, check the confirmation text, the service names passed
to `docker compose rm` and the volume keys passed to `project_volumes`.
Only include volumes dedicated to the service you intend to remove.

## Spring Boot Application

The sample Spring Boot application serves quotes from PostgreSQL through a REST API.
[`QuoteRepository`](src/main/java/com/example/demo/QuoteRepository.java) uses Spring
Framework's `JdbcClient` to run SQL queries and map each row to a
[`Quote`](src/main/java/com/example/demo/Quote.java) record.

Run `mise pg:start` followed by `mise api:start`, or run `docker compose up -d --wait`
followed by `./mvnw spring-boot:run` from the same shell. Try the endpoints in
[`MessageController`](src/main/java/com/example/demo/MessageController.java).

| Request | Response |
| --- | --- |
| [`GET /`](http://127.0.0.1:8080/) | A random quote. |
| [`GET /quotes`](http://127.0.0.1:8080/quotes) | All quotes. |
| `GET /quotes/{id}` | The quote with that ID, or HTTP 404 if it doesn't exist. |

For example, [`GET /quotes/4`](http://127.0.0.1:8080/quotes/4) returns this seeded quote.

```json
{
    "author": "Vincent Lombardi",
    "id": 4,
    "quote": "Success demands singleness of purpose"
}
```

### Connecting to PostgreSQL

The API and Flyway connect as `demo1`, the owner of the `demo1` database, using
[`application.yml`](src/main/resources/application.yml).

```yaml
spring:
  datasource:
    url: "jdbc:postgresql://127.0.0.1:${PG_PORT:15432}/demo1"
    username: demo1
    password: demo1
```

Compose and the API read `PG_PORT` from the environment. Both use
`15432` when it is unset. If you [change the port](#overriding-host-ports-with-mise),
run `mise pg:start` to apply the new mapping, then restart the API.
When launching the API from an IDE,
set the same port in the run configuration if the IDE doesn't inherit your shell
environment.

The API connects to an existing database. For a variant where Spring Boot
manages the containers, see the [appendix](#appendix).

### Flyway

The sample application uses [Flyway DB](https://flywaydb.org/) to manage the database schema.
You can find the DDL in the file `src/main/resources/db/migration/V1__create_quotes_table.sql`.

### Testcontainers

With Docker running, use `./mvnw test` to run the integration tests or
`./mvnw clean verify` for a clean build including the tests. You can leave the Compose
services stopped. [Testcontainers](https://www.testcontainers.org/) starts a separate
PostgreSQL container. Flyway creates the schema and seeds five quotes. The tests
check that the repository can list the quotes, look up an ID, handle a missing ID,
and select a random quote.

[`TestDatabaseConfig`](src/test/java/com/example/demo/TestDatabaseConfig.java)
declares a PostgreSQL container as a Spring bean using the
[Testcontainers 2.x PostgreSQL module](https://java.testcontainers.org/modules/databases/postgres/).

```java
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.test.context.TestConfiguration;
import org.springframework.boot.testcontainers.service.connection.ServiceConnection;
import org.springframework.context.annotation.Bean;
import org.testcontainers.postgresql.PostgreSQLContainer;

@TestConfiguration(proxyBeanMethods = false)
class TestDatabaseConfig {

    @Bean
    @ServiceConnection
    PostgreSQLContainer postgres(@Value("${PG_IMAGE:pgvector/pgvector:pg19}") String image) {
        return new PostgreSQLContainer(image);
    }
}
```

[`DemoApplicationTests`](src/test/java/com/example/demo/DemoApplicationTests.java)
imports the configuration with `@Import(TestDatabaseConfig.class)`.
[Spring Boot](https://docs.spring.io/spring-boot/reference/testing/testcontainers.html)
starts the container before the beans that depend on it and stops it when the
test application context closes. Tests that reuse a cached context share its data.

`@ServiceConnection` supplies the container's JDBC URL and credentials. These
take precedence over the development datasource. Testcontainers assigns a
free host port, so tests can run alongside the API. Flyway runs against the
test database. The Compose volumes and database initialization script are
specific to local development.

Run `mise api:build` to test with the image selected by `PG_IMAGE`.
If the variable is unset, Testcontainers uses the fallback in
`TestDatabaseConfig.java`. The [CI workflow](.github/workflows/maven.yml)
also uses this fallback unless you supply an override.

## Appendix

### Optional Spring Boot Docker Compose support

If you want [Spring Boot to start Compose services](https://docs.spring.io/spring-boot/reference/features/dev-services.html)
when the API starts, add this dependency to your application's `pom.xml`.

```xml
<dependency>
    <groupId>org.springframework.boot</groupId>
    <artifactId>spring-boot-docker-compose</artifactId>
    <scope>runtime</scope>
    <optional>true</optional>
</dependency>
```

For this pgvector setup, keep the explicit `demo1` datasource in `application.yml`.
Adding `org.springframework.boot.service-connection: postgres` would make Spring
Boot use the container's administrative credentials and default database in
preference to the application's settings.

To exclude pgAdmin from Spring Boot's readiness checks, add this label to the
existing pgAdmin service in `compose.yaml`.

```yaml
services:
  pgadmin:
    labels:
      org.springframework.boot.ignore: true
```

Start with the services stopped and run `./mvnw spring-boot:run` directly.
Spring Boot starts the services. By default, it stops services it started when
the application exits. If you ran `mise pg:start` first, Spring Boot reuses
the running services and leaves them running.
