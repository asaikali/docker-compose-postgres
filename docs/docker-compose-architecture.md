# Docker Compose architecture

## Overview

I've used PostgreSQL since 1998. These days I use two kinds of local database.
For automated tests, [Testcontainers](spring-boot-integration.md#testcontainers)
creates a fresh database for each Spring test application context. Tests that
share the same context share the database.

During development I want to inspect the rows my application writes and keep
them across restarts. Installing PostgreSQL directly on every developer's
machine used to mean repeating the setup for each new project and PostgreSQL
version. Here, [`compose.yaml`](../compose.yaml) specifies the images, creates
the databases and configures pgAdmin. Named volumes keep the data between runs.

## How the containers connect

[pgAdmin 4](https://www.pgadmin.org/) runs a Python backend in its own
container and serves the browser interface. The diagram shows how the host
reaches both containers through Docker Desktop on macOS or Windows.

![Overview](../diagrams/overview.svg)

On a Linux workstation there is no need for a virtual machine since the docker daemon can run
natively. The port numbers on the diagram are the same for Docker on Linux.

## PostgreSQL Container

The `postgres` service in [`compose.yaml`](../compose.yaml) runs PostgreSQL with pgvector.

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

### pgvector

This repo uses the [pgvector](https://github.com/pgvector/pgvector) image
specified in [`compose.yaml`](../compose.yaml). The pgvector image
is built on top of the official PostgreSQL image — it's fully compatible with the same
environment variables, init scripts, and volume mounts — but includes the pgvector extension
pre-installed. pgvector adds vector similarity search to PostgreSQL, which is useful for
AI/ML applications that work with embeddings.

The [initialization script](#inline-config-files) connects to `demo2` before
enabling the extension. The sample API uses `demo1`, which has no vector extension.

Compose and [Testcontainers](spring-boot-integration.md#testcontainers) both read `PG_IMAGE` and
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

### Shared Memory (`shm_size`)

In this Linux container, PostgreSQL uses anonymous `mmap` for its main shared memory
region, including `shared_buffers`. It uses POSIX dynamic shared memory for work
such as parallel queries. Those allocations can exhaust `/dev/shm` and cause
`could not resize shared memory segment: No space left on device` even when the
database volume has free space.

The default `PG_SHM_SIZE` of `256mb` raises Docker's default `/dev/shm` limit from 64 MiB to 256 MiB
without reserving that memory up front. See the
[PostgreSQL memory settings](https://www.postgresql.org/docs/current/runtime-config-resource.html)
for the distinction between `shared_memory_type` and `dynamic_shared_memory_type`.

### Database Credentials

[`compose.yaml`](../compose.yaml) defaults `PG_USER` to `postgres`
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

### Port Mapping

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
If you use mise, [override the host ports in `mise.local.toml`](../README.md#overriding-host-ports-with-mise).

### Creating Databases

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

#### Existing volumes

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

### How the PostgreSQL Health Check Works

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

#### Why the PostgreSQL Health Check Uses TCP

When the data directory is empty, the [PostgreSQL image's startup script](https://github.com/docker-library/postgres/blob/master/docker-entrypoint.sh)
starts a temporary server that accepts connections only through a Unix domain
socket. The initialization script creates the roles and databases on that
server and enables `vector` in `demo2`. The image then stops the temporary
server and starts PostgreSQL with TCP connections enabled.

Without `-h`, `pg_isready` would use the local socket in this container and
could report success while the SQL was still running. The health check uses
`-h 127.0.0.1` to test TCP inside the container, so `pg:start` waits for the
server that applications will connect to.

## pgAdmin Container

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

### Password File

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

### Environment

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

### Server Configuration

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

## Volumes, Configs, and Network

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

### Inline Config Files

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

### Network

Compose creates a network named `<project>_default` and registers each service
in DNS. Within that network, pgAdmin always reaches PostgreSQL at `postgres:5432`.
By default, Compose derives the [project name](https://docs.docker.com/compose/how-tos/project-name/)
from the directory containing `compose.yaml`. With mise, the
[project name includes a hash of the checkout path](../README.md#compose-projects-by-checkout).
