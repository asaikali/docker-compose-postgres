![Java CI with Maven](https://github.com/asaikali/docker-compose-postgres/workflows/Java%20CI%20with%20Maven/badge.svg)

# Frictionless Local Postgres with Docker Compose

## Quick start

You need Docker with Compose 2.23.1 or later. The optional Spring Boot 4.2.0 sample
and its tests require JDK 25. The Maven Wrapper downloads Maven 3.10.3 for you.

Compose binds both PostgreSQL and pgAdmin to `127.0.0.1` for local development.
Keep pgAdmin local because it provides administrator access to PostgreSQL without a login.

1. From the repository root, run `docker compose up -d` to start PostgreSQL 19 and pgAdmin.
2. Open [pgAdmin](http://localhost:15433) and expand **Servers → Docker Compose → Databases**.
   You should see `demo1` and `demo2` alongside the default `postgres` database.
3. Optionally, run `./mvnw spring-boot:run` and open [the sample API](http://localhost:8080/).
4. When you're done, stop the application and run `docker compose down` to remove the
   containers while keeping both data volumes.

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

### Volumes, Configs, and Network

We will break down the [compose.yaml](compose.yaml) into parts and explain how
each part works.

```yaml
volumes:
    postgres:
    pgadmin:
```

The above section defines
two volumes. The postgres volume will be used by the container running postgres, this means
that the state of the postgres database will survive restarts of the container. Similarly,
the `pgadmin` volume will be used by the pgAdmin container to store its configuration
settings across container restarts.

#### Inline Config Files

Docker Compose v2.23.1+ supports inline config files using the top-level `configs` section
with a `content` field. This lets you define small configuration files directly inside
`compose.yaml` instead of maintaining separate files on disk. Compose mounts the
content as a read-only file inside the container at the path specified by `target`.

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

### PostgreSQL Container

The `compose.yaml` contains a service named `postgres` defined below.

```yml
services:
  postgres:
    labels:
      org.springframework.boot.service-connection: postgres
    # image: "postgres:19"
    image: "pgvector/pgvector:pg19"
    shm_size: 256mb
    environment:
      POSTGRES_USER: "postgres"
      POSTGRES_PASSWORD: "password"
      POSTGRES_DB: "demo1"
      PGDATA: "/data/postgres"
    configs:
      - source: postgres_init
        target: /docker-entrypoint-initdb.d/docker_postgres_init.sql
    volumes:
      - postgres:/data/postgres
    ports:
      - "127.0.0.1:${PG_PORT:-15432}:5432"
    restart: unless-stopped
```

#### pgvector

This repo uses the [pgvector](https://github.com/pgvector/pgvector) image
(`pgvector/pgvector:pg19`) instead of the standard `postgres:19` image. The pgvector image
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

To configure the administrative user for the database we set the `POSTGRES_USER` and
`POSTGRES_PASSWORD` environment variables.

Postgres database files are stored in `/data/postgres`.
This directory is mapped to postgres volume via the mapping `postgres:/data/postgres`.

#### Shared Memory (`shm_size`)

In this Linux container, PostgreSQL uses anonymous `mmap` for its main shared memory
region, including `shared_buffers`. It uses POSIX dynamic shared memory for work
such as parallel queries. Those allocations can exhaust `/dev/shm` and cause
`could not resize shared memory segment: No space left on device` even when the
database volume has free space.

`shm_size: 256mb` raises Docker's default `/dev/shm` limit from 64 MiB to 256 MiB
without reserving that memory up front. See the
[PostgreSQL memory settings](https://www.postgresql.org/docs/19/runtime-config-resource.html)
for the distinction between `shared_memory_type` and `dynamic_shared_memory_type`.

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
> `./pg clean` runs `docker compose down -v` and **deletes both the PostgreSQL data
> and pgAdmin settings**. Use it only if you can discard both volumes.

#### Port Mapping

Compose publishes PostgreSQL on `127.0.0.1:15432` so only applications on the
workstation can connect through the published port. Using `15432` avoids conflicts
with a local PostgreSQL installation on `5432`. Set `PG_PORT` to change the host port.

```yaml
ports:
  - "127.0.0.1:${PG_PORT:-15432}:5432"
```

Open pgAdmin at [http://127.0.0.1:15433](http://127.0.0.1:15433).
Set `PGADMIN_PORT` to change the host port while keeping the loopback binding.
pgAdmin connects directly to `postgres:5432` over the Compose network.

### pgAdmin Container

To set up the pgAdmin container we use the following service in the `docker-compose` file

```yaml
pgadmin:
  labels:
    org.springframework.boot.ignore: true
  image: "dpage/pgadmin4:latest"
  environment:
    PGADMIN_DEFAULT_EMAIL: "admin@example.com"
    PGADMIN_DEFAULT_PASSWORD: "admin"
    PGADMIN_CONFIG_SERVER_MODE: "False"
    PGADMIN_CONFIG_MASTER_PASSWORD_REQUIRED: "False"
    PGADMIN_REPLACE_SERVERS_ON_STARTUP: "True"
    PGADMIN_CONFIG_CONSOLE_LOG_LEVEL: 30
    GUNICORN_ACCESS_LOGFILE: "/var/lib/pgadmin/access.log"
  configs:
    - source: pgadmin_servers
      target: /pgadmin4/servers.json
  volumes:
    - pgadmin:/var/lib/pgadmin
  ports:
    - "127.0.0.1:${PGADMIN_PORT:-15433}:80"
  entrypoint:
    - "/bin/sh"
    - "-c"
    - "/bin/echo 'postgres:5432:*:postgres:password' > /tmp/pgpassfile && chmod 600 /tmp/pgpassfile && /entrypoint.sh"
  restart: unless-stopped
```

We use `dpage/pgadmin4:latest` to track the latest pgAdmin release.
The `dpage` namespace belongs to Dave Page, the lead developer and
maintainer of the pgAdmin project — this is the official container image for pgAdmin.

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

Normal behaviour of pgAdmin is for a user to use the GUI to define a connection to a database as
shown below.

<img src="diagrams/pgAdminConnect.png" width="400" height="500" title="PgAdmin">

To avoid having to enter the connection settings we define the connection details using an
inline config in `compose.yaml` that pgAdmin will import into its configuration.
Setting `PGADMIN_REPLACE_SERVERS_ON_STARTUP: "True"` ensures the server definitions are
reloaded on every container restart, not just the first launch.

The server connection JSON is defined in the `pgadmin_servers` inline config (shown in the
configs section above). The pgAdmin container looks for this file at `/pgadmin4/servers.json`,
so we mount the config there:

```yaml
configs:
  - source: pgadmin_servers
    target: /pgadmin4/servers.json
```

In order for pgAdmin to store its state across container restarts we map the location
it stores state `/var/lib/pgadmin` to the docker volume `pgadmin` as shown in the yaml
below.

```yaml
volumes:
 - pgadmin:/var/lib/pgadmin
```

The `PassFile` field in `servers.json` points to `/tmp/pgpassfile`. We override the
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

On Unix, the PostgreSQL client ignores a [password file](https://www.postgresql.org/docs/19/libpq-pgpass.html)
if the group or other users have any access. We use `chmod 600 /tmp/pgpassfile`
to give only the owner read and write access.

Finally, `/entrypoint.sh` imports the server definition and starts pgAdmin.
When you open the server in pgAdmin, the PostgreSQL client reads the password file.

## Using mise

Use the [mise tasks](.mise/tasks/pg) to manage just `postgres` and `pgadmin`
when your Compose project includes other services.

The tasks require a POSIX shell (`sh`) and Docker Compose. On Windows, run them
inside WSL with Docker Desktop integration enabled. `pg:admin` uses `wslview` or
`explorer.exe` to open the Windows browser, falling back to `xdg-open`.

| Command | Effect |
| --- | --- |
| `mise run pg:start` | Starts both services in the background without starting dependencies, then shows connection details. |
| `mise run pg:status` | Shows container status, PostgreSQL connection details, the JDBC URL, a `psql` command, and the pgAdmin URL. |
| `mise run pg:fix` | Finds Docker port conflicts and asks before stopping each conflicting container. |
| `mise run pg:logs` | Follows PostgreSQL and pgAdmin logs. Press Ctrl+C to stop following and leave both services running. |
| `mise run pg:psql` | Opens the container's `psql` client using the configured database and user. |
| `mise run pg:admin` | Opens the running pgAdmin service in your default browser. |
| `mise run pg:stop` | Stops both services and keeps their containers and data. |
| `mise run pg:clean` | Removes both containers and **deletes the PostgreSQL data and pgAdmin settings**. |

[`compose.yaml`](compose.yaml) defines both host ports. To override them, set
`PG_PORT` and `PGADMIN_PORT` when starting the services. The `pg:status` and
`pg:admin` tasks read the live mappings with `docker compose port`, so you only
need to supply the overrides at startup.

```bash
PG_PORT=25434 PGADMIN_PORT=25435 mise run pg:start
mise run pg:admin
```

If a port is busy, `pg:start` leaves other services running. Choose a free port
or run `mise run pg:fix` with the same port overrides you used for startup.
Mise supplies `jq` for this task to read the resolved Compose configuration.

`pg:fix` shows each conflicting container and its ports. Type `y` or `yes` to
stop only that container. Press Enter to skip it. Without an interactive terminal,
the task only reports conflicts. It skips this project's `postgres` and `pgadmin`
containers and leaves host processes alone. After resolving conflicts, run
`mise run pg:start` again.

Both `pg:status` and `pg:psql` read `POSTGRES_USER`, `POSTGRES_PASSWORD`, and
`POSTGRES_DB` from the running PostgreSQL container. Set these values under
`services.postgres.environment` in `compose.yaml`. The `psql` command printed by
`pg:start` and `pg:status` includes the password, so avoid sharing their output.

With PostgreSQL running, use `mise run pg:psql` without installing `psql` locally.
Pass arguments after `--`, for example `mise run pg:psql -- -d demo2`.
Type `\q` to exit.

To reuse the tasks, copy `.mise/tasks/pg/` alongside `compose.yaml` and keep the
scripts executable. Keep the service and volume keys `postgres` and `pgadmin`.
Cleanup uses `docker compose volumes` to find the current project's volumes and
checks their Compose labels. Other services, their volumes, and the network stay in place.

## Using the pg Script

The [`pg`](pg) Bash script manages PostgreSQL and pgAdmin through Docker Compose.

### Commands

| Command | Effect |
| --- | --- |
| `./pg start` | Starts PostgreSQL and pgAdmin in detached mode. |
| `./pg status` | Shows container status and connection details, including the JDBC URL and a `psql` command. |
| `./pg stop` | Removes the project's containers and network, preserving both volumes. |
| `./pg clean` | Removes the containers and network and **deletes PostgreSQL data and pgAdmin settings**. |
| `./pg fix` | Stops Docker containers or entire Compose projects using the configured ports. |

### Examples

Start the containers:
```bash
./pg start
```

Check the status and get connection information:
```bash
./pg status
```

Stop the containers:
```bash
./pg stop
```

If a port is busy, you can [choose different ports](#environment-variables) or
inspect the containers using the default ports before running `./pg fix`.

```bash
docker ps --filter publish=15432
docker ps --filter publish=15433
```

`./pg fix` runs `docker compose down` for a matching container when it finds the
project's Compose file. **This can stop every service in another project without
confirmation.** Otherwise it runs `docker stop` on the matching container.
It cannot stop a process running directly on the host.

### Environment Variables

You can customize the ports used by setting environment variables before running the script:
- `PG_PORT`: PostgreSQL port (default: 15432)
- `PGADMIN_PORT`: pgAdmin port (default: 15433)

Example:
```bash
PG_PORT=25434 PGADMIN_PORT=25435 ./pg start
```
```bash
PG_PORT=25434 PGADMIN_PORT=25435 ./pg status
```

```bash
PG_PORT=25434 PGADMIN_PORT=25435 ./pg stop
```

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

Spring Boot 3.1 introduced built-in Docker Compose support via the `spring-boot-docker-compose`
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
Spring Boot reads the container's mapped port (which may vary if `PG_PORT` is customized)
and the `POSTGRES_USER`, `POSTGRES_PASSWORD`, and `POSTGRES_DB` environment variables to
configure the datasource automatically. Changing the host port requires no edits
to `application.yml`.

The [PostgreSQL image](https://github.com/docker-library/docs/blob/master/postgres/README.md)
uses these environment variables to initialize an empty data directory. Changing them
later leaves existing roles, passwords, and databases unchanged. Update the database
itself to match any new settings. Keep the username in `pgadmin_servers`, the
credentials in the pgAdmin entrypoint, and the `DB_*` values in the standalone
`pg` script in sync as well.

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

If you start the services first with `docker compose up -d` or `./pg start`,
[Spring Boot](https://docs.spring.io/spring-boot/reference/features/dev-services.html)
reuses them and leaves them running when the application exits. Stop them with
`docker compose down` or `./pg stop`. To let Spring Boot manage the full lifecycle,
run `./mvnw spring-boot:run` with the services stopped.

### Flyway

The sample application uses [Flyway DB](https://flywaydb.org/) to manage the database schema.
You can find the DDL in the file `src/main/resources/db/migration/V1__create_quotes_table.sql`.

### Testcontainers

With Docker running, use `./mvnw test` to run the integration test or
`./mvnw clean verify` for a clean build including the test. You can leave the Compose
services stopped. [Testcontainers](https://www.testcontainers.org/) starts a separate
`postgres:19` container. Flyway creates the schema and seeds the five quotes that the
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
