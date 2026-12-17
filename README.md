![Java CI with Maven](https://github.com/asaikali/docker-compose-postgres/workflows/Java%20CI%20with%20Maven/badge.svg)

# Frictionless Local Postgres with Docker Compose

## Quick start

You need Docker with Compose. Run `docker compose config --quiet` from the
repository root to check that Compose can read [`compose.yaml`](compose.yaml),
including its inline configuration files.

For the optional Spring Boot sample and its tests, run `mise install` to install
the JDK and `jq` specified in [`mise.toml`](mise.toml). The Maven Wrapper
downloads Maven for you.

Compose binds both PostgreSQL and pgAdmin to `127.0.0.1` for local development.
Keep pgAdmin local because it provides administrator access to PostgreSQL without a login.

1. From the repository root, run `docker compose up -d --wait` to start PostgreSQL
   and pgAdmin and wait until both are ready.
2. Open [pgAdmin](http://localhost:15433) and expand **Servers → Docker Compose → Databases**.
   You should see `demo1` and `demo2` alongside the default `postgres` database.
3. Optionally, run `./mvnw spring-boot:run` and open [the sample API](http://localhost:8080/).
4. When you're done, stop the application and run `docker compose down` to remove the
   containers while keeping both data volumes.

The [optional mise tasks](#using-mise) manage PostgreSQL and pgAdmin and let you
build and run the demo API.

Check out my blog [adibsaikali.com](https://adibsaikali.com) for a nice directory of other samples
and technical posts. Full details of how the sample works below.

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
    # image: "postgres:19"
    image: "pgvector/pgvector:pg19"
    labels:
      org.springframework.boot.service-connection: postgres
    shm_size: 256mb
    environment:
      POSTGRES_USER: "postgres"
      POSTGRES_PASSWORD: "password"
      POSTGRES_DB: "demo1"
    ports:
      - "127.0.0.1:${POSTGRES_HOST_PORT:-15432}:5432"
    volumes:
      - postgres:/var/lib/postgresql
    configs:
      - source: postgres_init
        target: /docker-entrypoint-initdb.d/docker_postgres_init.sql
    healthcheck:
      test: ["CMD-SHELL", 'pg_isready -h 127.0.0.1 -U "$${POSTGRES_USER}" -d "$${POSTGRES_DB}"']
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

The extension is enabled in the `demo2` database via the init script:

```sql
CREATE DATABASE demo2;
\c demo2
CREATE EXTENSION vector;
```

The `demo1` database does not have pgvector enabled, keeping it as a standard PostgreSQL
database for the Spring Boot sample application.

For a **new data volume** with standard PostgreSQL, make two changes in `compose.yaml`.
First, select the standard image under `services.postgres`.

```yaml
image: "postgres:19"
# image: "pgvector/pgvector:pg19"
```

Then keep only `CREATE DATABASE demo2;` in `configs.postgres_init.content`.
The standard image lacks pgvector, so `CREATE EXTENSION vector;` would fail during
initialization. If an existing database uses vector data, keep the pgvector image
until you've migrated that data.

#### Shared Memory (`shm_size`)

In this Linux container, PostgreSQL uses anonymous `mmap` for its main shared memory
region, including `shared_buffers`. It uses POSIX dynamic shared memory for work
such as parallel queries. Those allocations can exhaust `/dev/shm` and cause
`could not resize shared memory segment: No space left on device` even when the
database volume has free space.

`shm_size: 256mb` raises Docker's default `/dev/shm` limit from 64 MiB to 256 MiB
without reserving that memory up front. See the
[PostgreSQL memory settings](https://www.postgresql.org/docs/current/runtime-config-resource.html)
for the distinction between `shared_memory_type` and `dynamic_shared_memory_type`.

#### Database Credentials

`POSTGRES_USER` and `POSTGRES_PASSWORD` set the administrative login when
PostgreSQL initializes an empty data directory.

#### Port Mapping

Compose publishes PostgreSQL on `127.0.0.1:15432` so only applications on the
workstation can connect through the published port. Using `15432` avoids conflicts
with a local PostgreSQL installation on `5432`. Set `POSTGRES_HOST_PORT` to
change the host port.

```yaml
ports:
  - "127.0.0.1:${POSTGRES_HOST_PORT:-15432}:5432"
```

Open pgAdmin at [http://127.0.0.1:15433](http://127.0.0.1:15433).
Set `PGADMIN_HOST_PORT` to change the host port while keeping the loopback binding.
pgAdmin connects directly to `postgres:5432` over the Compose network.
If you use mise, [override the host ports in `mise.local.toml`](#overriding-host-ports-with-mise).

#### Creating Databases

The postgres Docker image provides two ways to create databases on first startup. This
repo demonstrates both approaches.

##### Using the `POSTGRES_DB` Environment Variable

The simplest way to create a database is to set the `POSTGRES_DB` environment variable.
The postgres container will automatically create a database with this name on first startup.
In this repo we use it to create the `demo1` database which is the primary database used
by the Spring Boot application.

```yaml
environment:
  POSTGRES_DB: "demo1"
```

##### Using Initialization Scripts

For additional databases beyond the one created by `POSTGRES_DB`, the postgres container
will execute any `*.sql`, `*.sql.gz`, or `*.sh` scripts found in
`/docker-entrypoint-initdb.d/` during first startup.

In this repo we use the `postgres_init` inline config to create a second database called
`demo2`. The config is mounted into the container at the path where postgres looks for
init scripts:

```yaml
configs:
  - source: postgres_init
    target: /docker-entrypoint-initdb.d/docker_postgres_init.sql
```

Initialization scripts run only when the data directory is empty. Restarting the
container with an existing volume skips them.

> [!WARNING]
> `docker compose down -v` removes all project volumes, including **PostgreSQL data
> and pgAdmin settings**. Use `docker compose down` to keep your data.

#### How the PostgreSQL Health Check Works

Docker runs [`pg_isready`](https://www.postgresql.org/docs/current/app-pg-isready.html)
inside the PostgreSQL container every five seconds. This utility comes with
PostgreSQL and checks whether the server is accepting connections.

```yaml
test: ["CMD-SHELL", 'pg_isready -h 127.0.0.1 -U "$${POSTGRES_USER}" -d "$${POSTGRES_DB}"']
```

[`CMD-SHELL`](https://docs.docker.com/reference/compose-file/workload-spec#healthcheck)
tells Docker to run the command through the container's shell (`/bin/sh`).
The [double dollar sign](https://docs.docker.com/reference/compose-file/interpolation/)
leaves each variable for that shell to expand. For example, Compose passes
`$${POSTGRES_DB}` to the shell as `${POSTGRES_DB}`, and the shell reads `demo1`
from the container's environment. With this project's defaults, the command becomes

```sh
pg_isready -h 127.0.0.1 -U postgres -d demo1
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
socket. In this project, it uses that server to create `demo1` and run the SQL
that creates `demo2` and enables the `vector` extension. It then stops the
temporary server and starts PostgreSQL with TCP connections enabled.

Without `-h`, `pg_isready` would use the local socket in this container and
could report success while the SQL was still running. The health check uses
`-h 127.0.0.1` to test TCP inside the container, so `pg:start` waits for the
server that applications will connect to.

### pgAdmin Container

The `pgadmin` service connects to PostgreSQL over the [Compose network](#network).

```yaml
services:
  pgadmin:
    image: "dpage/pgadmin4:latest"
    labels:
      org.springframework.boot.ignore: true
    entrypoint:
      - "/bin/sh"
      - "-c"
      - "/bin/echo 'postgres:5432:*:postgres:password' > /tmp/pgpassfile && chmod 600 /tmp/pgpassfile && /entrypoint.sh"
    environment:
      PGADMIN_DEFAULT_EMAIL: "admin@example.com"
      PGADMIN_DEFAULT_PASSWORD: "admin"
      PGADMIN_CONFIG_SERVER_MODE: "False"
      PGADMIN_CONFIG_MASTER_PASSWORD_REQUIRED: "False"
      PGADMIN_REPLACE_SERVERS_ON_STARTUP: "True"
      PGADMIN_CONFIG_CONSOLE_LOG_LEVEL: 30
      GUNICORN_ACCESS_LOGFILE: "/dev/null"
    ports:
      - "127.0.0.1:${PGADMIN_HOST_PORT:-15433}:80"
    volumes:
      - pgadmin:/var/lib/pgadmin
    configs:
      - source: pgadmin_servers
        target: /pgadmin4/servers.json
    healthcheck:
      test: ["CMD", "wget", "-q", "-O", "/dev/null", "http://127.0.0.1/misc/ping"]
      interval: 5s
      timeout: 3s
      retries: 12
    restart: unless-stopped
```

We use `dpage/pgadmin4:latest` to track the latest pgAdmin release.
The `dpage` namespace belongs to Dave Page, the lead developer and
maintainer of the pgAdmin project — this is the official container image for pgAdmin.

#### Entrypoint and Password File

The `PassFile` field in [`servers.json`](#inline-config-files) points to `/tmp/pgpassfile`. We override the
container entrypoint to create that file before starting pgAdmin.

```yaml
entrypoint:
  - "/bin/sh"
  - "-c"
  - "/bin/echo 'postgres:5432:*:postgres:password' > /tmp/pgpassfile && chmod 600 /tmp/pgpassfile && /entrypoint.sh"
```

Compose passes the entire third list item to `/bin/sh -c` as one argument.
The equivalent shell command inside the container needs quotes around that argument.

```bash
/bin/sh -c "/bin/echo 'postgres:5432:*:postgres:password' > /tmp/pgpassfile && chmod 600 /tmp/pgpassfile && /entrypoint.sh"
```

The shell runs each command after `&&` only if the previous command succeeded.
The first command writes the PostgreSQL password file.

```bash
/bin/echo 'postgres:5432:*:postgres:password' > /tmp/pgpassfile
```

The server definition in `servers.json` references the same path.

```json
{
  "Servers": {
    "1": {
      "PassFile": "/tmp/pgpassfile"
    }
  }
}
```

Each line uses the format `hostname:port:database:username:password`. A `*` matches
any value in one of the first four fields. In `postgres:5432:*:postgres:password`,
the wildcard matches every database on `postgres:5432` for the user `postgres`.

On Unix, the PostgreSQL client ignores a [password file](https://www.postgresql.org/docs/current/libpq-pgpass.html)
if the group or other users have any access. We use `chmod 600 /tmp/pgpassfile`
to give only the owner read and write access.

Finally, `/entrypoint.sh` imports the server definition and starts pgAdmin.
When you open the server in pgAdmin, the PostgreSQL client reads the password file.

#### Environment

We set `PGADMIN_CONFIG_SERVER_MODE: "False"` to run pgAdmin in desktop mode,
which skips the web login. Server mode requires users to sign in. Desktop mode
doesn't restrict network access. Docker's [port mappings](#port-mapping) determine
which host interfaces accept connections.

Even though pgAdmin is running in desktop mode we still need to set up an admin
username and password using the environment variables below.

```yaml
environment:
  PGADMIN_DEFAULT_EMAIL: "admin@example.com"
  PGADMIN_DEFAULT_PASSWORD: "admin"
```

The pgAdmin [master password](https://www.pgadmin.org/docs/pgadmin4/latest/master_password.html)
protects saved server passwords when an operating system password store is unavailable.
We disable that prompt with `PGADMIN_CONFIG_MASTER_PASSWORD_REQUIRED: "False"`.
PostgreSQL still requires a password for the network connection. We supply it
through a password file.

#### Server Configuration

You can define a database connection through the pgAdmin interface.

<img src="diagrams/pgAdminConnect.png" width="400" height="500" title="PgAdmin">

To avoid having to enter the connection settings we define the connection details using an
inline config in `compose.yaml` that pgAdmin will import into its configuration.
Setting `PGADMIN_REPLACE_SERVERS_ON_STARTUP: "True"` ensures the server definitions are
reloaded on every container restart, not just the first launch.

The `pgadmin` volume preserves settings across container restarts.

```yaml
volumes:
  - pgadmin:/var/lib/pgadmin
```

The [`pgadmin_servers` inline config](#inline-config-files) defines the server
connection. Compose mounts it at `/pgadmin4/servers.json`, where pgAdmin reads it.

```yaml
configs:
  - source: pgadmin_servers
    target: /pgadmin4/servers.json
```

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
      CREATE DATABASE demo2;
      \c demo2
      CREATE EXTENSION vector;
  pgadmin_servers:
    content: |
      {
        "Servers": {
          "1": {
            "Name": "Docker Compose",
            "Group": "Servers",
            "Port": 5432,
            "Username": "postgres",
            "Host": "postgres",
            "SSLMode": "prefer",
            "MaintenanceDB": "postgres",
            "PassFile": "/tmp/pgpassfile"
          }
        }
      }
```

The `postgres_init` config contains the SQL script that creates the `demo2` database.
The `pgadmin_servers` config contains the pgAdmin server connection definition. Both are
mounted into their respective containers using the `configs` section on each service.

#### Network

Docker compose will automatically create a single network that all the containers will be connected
to and register them in DNS using the docker compose service name. This means that the pgAdmin
container can find the postgres server using its docker-compose service name which is `postgres`.
Docker compose derives the network name from the directory name containing the
`compose.yaml` file. In this example the network name is `docker-compose-postgres_default`.

## Using mise

### Prerequisites

| Tool | When you need it |
| --- | --- |
| mise and a POSIX shell (`sh`) | All tasks. On Windows, use WSL with Docker Desktop integration enabled. |
| Docker with Compose | All `pg:*` tasks, API startup and integration tests. For `pg:clean`, check that `docker compose volumes --help` lists the `--quiet` option. |
| `jq` | `pg:fix` declares it as a task dependency, so mise supplies it even when you copy only the PostgreSQL tasks and libraries. |
| `lsof` (optional) | Identify local processes listening on busy ports. |
| Bash inside the PostgreSQL container | Format the connection details printed by `pg:status` and `pg:start`. The supplied image includes Bash. |
| JDK | Only the demo API tasks. Run `mise install` to use the JDK from [`mise.toml`](mise.toml). |

### Demo API

The [API tasks](.mise/tasks/api) use the project's Maven Wrapper.

| Command | Maven Wrapper goals | Effect |
| --- | --- | --- |
| `mise api:start` | `spring-boot:run` | Run the [demo API](http://localhost:8080/) in the foreground. Press Ctrl+C to stop. |
| `mise api:build` | `verify` | Run the tests and package the executable JAR in `target/`. |
| `mise api:clean` | `clean` | Remove Maven build output from `target/`. |

You can run `mise api:start` directly from a clean checkout. The terminal
shows the application logs until you press Ctrl+C. Spring Boot
[manages the Compose services](#docker-compose-support) unless you started
them separately. To keep PostgreSQL and pgAdmin running after the API stops,
run `mise pg:start` first.

### PostgreSQL and pgAdmin

Use the [mise tasks](.mise/tasks/pg) to manage just `postgres` and `pgadmin`
when your Compose project includes other services.

On WSL, `pg:admin` uses `wslview` or
`explorer.exe` to open the Windows browser, falling back to `xdg-open`.

| Command | Effect |
| --- | --- |
| `mise pg:start` | Start PostgreSQL and pgAdmin and wait until they're ready. |
| `mise pg:status` | Show service health and connection details. |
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

`pg:status` reports the current state without waiting. It shows the JDBC URL and
`psql` command when PostgreSQL is healthy and the browser URL when pgAdmin is
healthy. A successful `pg:start` prints the same details.

`pg:admin` checks pgAdmin's health and published port before opening your
browser. If pgAdmin is still starting, the task exits immediately and asks
you to retry in a few seconds.

Both `pg:status` and `pg:psql` read `POSTGRES_USER`, `POSTGRES_PASSWORD`, and
`POSTGRES_DB` from the running PostgreSQL container. Set these values under
`services.postgres.environment` in `compose.yaml`. The `psql` command printed by
`pg:start` and `pg:status` includes the password, so avoid sharing their output.

With PostgreSQL running, use `mise pg:psql` to open a SQL shell without
installing `psql` locally. Type `\q` to exit. Pass arguments to `psql` after `--`.

```bash
mise pg:psql -- -d demo2 -c 'SELECT current_database();'
```

Run `mise pg:psql --help` for task help or `mise pg:psql -- --help` for
the PostgreSQL client's options.

### Overriding host ports with mise

[`mise.toml`](mise.toml) sets the same host ports as [`compose.yaml`](compose.yaml)
by default. PostgreSQL uses `15432` and pgAdmin uses `15433`.
To change either port for your checkout, create `mise.local.toml` next to
`mise.toml` in the repository root. Git ignores this file.

```toml
[env]
POSTGRES_HOST_PORT = "25434"
PGADMIN_HOST_PORT = "25435"
```

Include only the ports you want to change. For mise tasks, values in
`mise.local.toml` override `mise.toml`, and both files take precedence over
variables passed on the command line. Run `mise pg:start` to apply the changes,
even if the containers are already running.

In a mise-activated shell, scripts and `docker compose up` also inherit these
values. The `pg:status` and `pg:admin` tasks use `docker compose port` to look up
the ports the running containers actually use.

### Resolving port conflicts

If a port is busy, run `mise pg:fix`. The task uses `jq` supplied by mise to
read the requested ports from the resolved Compose configuration, including
any overrides in `mise.local.toml`.

The task checks the configuration first. If PostgreSQL and pgAdmin request
the same TCP port on overlapping host addresses, choose different values for
`POSTGRES_HOST_PORT` and `PGADMIN_HOST_PORT`. If a mapping is missing, check
the service name and container port in [`pg:fix`](.mise/tasks/pg/fix) against
`compose.yaml`.
Either error stops the scan before the task offers to stop any containers.

- **Docker containers** — The task shows each conflicting container and its
  ports. Type `y` or `yes` to stop that container, or press Enter to skip it.
  It ignores this project's `postgres` and `pgadmin` containers.
- **Local processes** — For ports Docker hasn't claimed, the task uses `lsof`
  to show the command, PID, and user of each visible listener. It never offers
  to stop local processes. If `lsof` is unavailable, the task warns you and
  skips this check.

Without an interactive terminal, the task only reports conflicts. After freeing
the ports or choosing different ones, run `mise pg:start` again.

### Cleaning up

Run `mise pg:stop` to keep your data. To remove both containers and
**permanently delete PostgreSQL data and pgAdmin settings**, run
`mise pg:clean`. Type `y` or `yes` to confirm, or press Enter to cancel.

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
open_browser "http://localhost:$port"
```

[`terminal.sh`](.mise/lib/terminal.sh) handles terminal titles, coloured messages,
confirmation prompts and opening URLs. Set `NO_COLOR=1` to disable colours.
Redirected output automatically uses plain text.

[`docker.sh`](.mise/lib/docker.sh) provides read-only Compose helpers. Pass the
service name from your Compose file and the port **inside** the container.
`published_port` returns the current host port. Use `ready_port` when the
service must also pass its health check.

Use `check_port` to diagnose a failed port mapping during startup without `jq`.
For a full conflict scan, add `#MISE tools={jq="latest"}` to the task and pass
service and container port pairs to `configured_ports`, e.g. `configured_ports cache:6379`.
See [`pg:fix`](.mise/tasks/pg/fix) for how to combine `conflicting_containers`
and `local_listeners` while keeping prompts and container shutdown in the task.

Keep the service and volume keys `postgres` and `pgadmin` and include both
health checks so `pg:start` and `pg:status` can detect readiness.
`pg:clean` calls `project_volumes postgres pgadmin` to find the current project's
volumes by their keys in the top-level `volumes` section. The helper checks
Compose labels, so it works even after `pg:stop`. Other services, their volumes,
and the network stay in place.

#### Adapting the tasks to another service

Copy the tasks you need into a new directory such as `.mise/tasks/redis/`.
Keep the shared libraries unchanged. Use this checklist to adapt the scripts
and their `#MISE` descriptions to your Compose file.

| What to change | PostgreSQL | Redis example |
| --- | --- | --- |
| Task namespace and command hints | `pg` | `redis` |
| Compose service name | `postgres` | `cache` |
| Container port passed to the helpers | `5432` | `6379` |
| Host port override in Compose and `check_port` | `POSTGRES_HOST_PORT` | `REDIS_PORT` |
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

The sample Spring Boot application demonstrates how to use the Docker Compose setup with
a real application. It provides a simple REST API that serves quotes from the database.

Run `./mvnw spring-boot:run` and try the endpoints in
[`MessageController`](src/main/java/com/example/demo/MessageController.java).

| Request | Response |
| --- | --- |
| [`GET /`](http://localhost:8080/) | A random quote. |
| [`GET /quotes`](http://localhost:8080/quotes) | All quotes. |
| `GET /quotes/{id}` | The quote with that ID, or HTTP 404 if it doesn't exist. |

For example, [`GET /quotes/4`](http://localhost:8080/quotes/4) returns this seeded quote.

```json
{
    "author": "Vincent Lombardi",
    "id": 4,
    "quote": "Success demands singleness of purpose"
}
```

### Docker Compose Support

Spring Boot provides built-in Docker Compose support via the `spring-boot-docker-compose`
dependency. When you run `./mvnw spring-boot:run`, Spring Boot automatically:

1. Detects the `compose.yaml` in the project directory
2. Starts the containers if they aren't already running
3. Reads each container's labels, ports, and environment variables
4. Auto-configures connection details (datasource URL, username, password, database name)
5. Runs `docker compose down` on shutdown if Spring Boot started the services

This means **no datasource configuration is needed in `application.yml`**. Spring Boot
derives everything from the running container. The key that makes this work is the
`org.springframework.boot.service-connection` label on the postgres service:

```yaml
services:
  postgres:
    labels:
      org.springframework.boot.service-connection: postgres
```

This label tells Spring Boot that this container provides a PostgreSQL service connection.
Spring Boot reads the container's mapped port and the `POSTGRES_USER`,
`POSTGRES_PASSWORD`, and `POSTGRES_DB` environment variables to configure the
datasource automatically. Changing `POSTGRES_HOST_PORT` requires no edits to
`application.yml`.

The [PostgreSQL image](https://github.com/docker-library/docs/blob/master/postgres/README.md)
uses these environment variables to initialize an empty data directory. Changing them
later leaves existing roles, passwords, and databases unchanged. Update the database
itself to match any new settings. Keep the username in `pgadmin_servers` and the
credentials in the pgAdmin entrypoint in sync as well.

The pgadmin service has a different label to opt out of this auto-configuration:

```yaml
services:
  pgadmin:
    labels:
      org.springframework.boot.ignore: true
```

The `application.yml` controls the Docker Compose lifecycle behavior:

```yaml
spring:
  docker:
    compose:
      lifecycle-management: start-and-stop
      start:
        command: up
      stop:
        command: down
        timeout: 1m
```

If you start the services first with `docker compose up -d` or `mise pg:start`,
[Spring Boot](https://docs.spring.io/spring-boot/reference/features/dev-services.html)
reuses them and leaves them running when the application exits. Use `mise pg:stop`
to stop the two containers or `docker compose down` to remove the project's containers
and network. Both preserve the data volumes. To let Spring Boot manage the full
lifecycle, run `./mvnw spring-boot:run` with the services stopped.

### Flyway

The sample application uses [Flyway DB](https://flywaydb.org/) to manage the database schema.
You can find the DDL in the file `src/main/resources/db/migration/V1__create_quotes_table.sql`.

### Testcontainers

With Docker running, use `./mvnw test` to run the integration test or
`./mvnw clean verify` for a clean build including the test. You can leave the Compose
services stopped. [Testcontainers](https://www.testcontainers.org/) starts a separate
PostgreSQL container. Flyway creates the schema and seeds the five quotes that the
test checks.

#### Evolution of Testcontainers Support in Spring Boot

Spring Boot's Testcontainers integration has evolved significantly over time:

**Before Spring Boot 3.1** — there were two approaches, both requiring manual wiring:

1. **JDBC URL trick** — a specially formatted URL like `jdbc:tc:postgresql:15:///demo1`
   in `application.yml` that Testcontainers intercepts to spin up a container. Simple but
   opaque, and the postgres version is buried in a config file.

2. **`@DynamicPropertySource`** — using the `@Testcontainers` JUnit extension with
   `@Container` fields and manually setting Spring properties from the container:
   ```java
   @DynamicPropertySource
   static void properties(DynamicPropertyRegistry registry) {
       registry.add("spring.datasource.url", postgres::getJdbcUrl);
       registry.add("spring.datasource.username", postgres::getUsername);
       registry.add("spring.datasource.password", postgres::getPassword);
   }
   ```
   Verbose and error-prone — every test class needed the same boilerplate.

**Spring Boot 3.1 (May 2023)** — introduced three new features:

1. **`@ServiceConnection`** — auto-configures connection details from a container. No manual
   property wiring needed.

2. **Container `@Bean` methods** — declare containers as Spring beans in a `@TestConfiguration`.
   Spring manages the lifecycle, ensuring containers start before dependent beans and stop
   after them.

3. **`@ImportTestcontainers`** — for sharing container definitions via interfaces instead
   of inheritance.

#### Recommended Approach: `@Bean` + `@ServiceConnection`

This repo uses the Spring team's recommended approach. The container is declared as a
Spring bean with `@ServiceConnection` in a `@TestConfiguration` class:

```java
@TestConfiguration(proxyBeanMethods = false)
class TestDatabaseConfig {

    @Bean
    @ServiceConnection
    PostgreSQLContainer<?> postgres() {
        return new PostgreSQLContainer<>("postgres:19");
    }
}
```

Test classes import this configuration:

```java
@SpringBootTest
@Import(TestDatabaseConfig.class)
class DemoApplicationTests {

    @Autowired
    private QuoteRepository quoteRepository;

    @Test
    @DisplayName("Database has 5 quotes")
    void databaseHas5Quotes() {
        Assertions.assertThat(this.quoteRepository.findAll()).hasSize(5);
    }
}
```

This approach is preferred over the JUnit `@Container` field approach because Spring
controls the container lifecycle — it starts the container before dependent beans initialize
and stops it after they are destroyed. With the JUnit approach, the container may shut down
before Spring destroys beans that still hold database connections, causing errors during
cleanup.

No separate test `application.yml` is needed. [Spring Boot](https://docs.spring.io/spring-boot/reference/testing/testcontainers.html)
starts the container bean once per test application context. Test classes that reuse
the same cached context share the container and its data. A new context with this
configuration gets a fresh container.

## Conclusion

Using `docker compose up` to launch PostgreSQL and pgAdmin simplifies local development
environment configuration. Combined with Spring Boot's Docker Compose support, the entire
datasource configuration is derived automatically from the running containers.
