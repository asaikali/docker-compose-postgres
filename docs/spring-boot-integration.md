# Spring Boot integration

The sample Spring Boot application serves quotes from PostgreSQL through a REST API.
[`QuoteRepository`](../src/main/java/com/example/demo/QuoteRepository.java) uses Spring
Framework's `JdbcClient` to run SQL queries and map each row to a
[`Quote`](../src/main/java/com/example/demo/Quote.java) record.

Run `mise pg:start` followed by `mise api:start`, or run `docker compose up -d --wait`
followed by `./mvnw spring-boot:run` from the same shell. Try the endpoints in
[`MessageController`](../src/main/java/com/example/demo/MessageController.java).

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

## Local HTTP access

The API listens on `127.0.0.1`. Its port defaults to `8080` and follows
`API_PORT` in a [mise worktree](../README.md#working-in-a-linked-git-worktree).
The daemon checks [Actuator health](https://docs.spring.io/spring-boot/reference/actuator/endpoints.html)
at `/actuator/health`. The sample uses Spring Boot's default HTTP exposure,
which limits Actuator to health.

```sh
mise exec -- sh -c 'curl -fsS "http://127.0.0.1:$API_PORT/actuator/health"'
```

## Connecting to PostgreSQL

The API and Flyway connect as `demo1`, the owner of the `demo1` database, using
[`application.yml`](../src/main/resources/application.yml).

```yaml
spring:
  datasource:
    url: "jdbc:postgresql://127.0.0.1:${PG_PORT:15432}/demo1"
    username: demo1
    password: demo1
```

Compose and the API read `PG_PORT` from the environment. Both use
`15432` when it is unset. If you [change the port](../README.md#overriding-host-ports-with-mise),
run `mise pg:start` to apply the new mapping, then restart the API.
When launching the API from an IDE,
set the same port in the run configuration if the IDE doesn't inherit your shell
environment.

The API connects to an existing database. For a variant where Spring Boot
manages the containers, see the [optional Compose integration](#optional-spring-boot-docker-compose-support).

## Flyway

The sample application uses [Flyway DB](https://flywaydb.org/) to manage the database schema.
The [first migration](../src/main/resources/db/migration/V1__create_quotes_table.sql) creates the quotes table and seeds it.

## Testcontainers

With Docker running, use `./mvnw test` to run the integration tests or
`./mvnw clean verify` for a clean build including the tests. You can leave the Compose
services stopped. [Testcontainers](https://www.testcontainers.org/) starts a separate
PostgreSQL container. Flyway creates the schema and seeds five quotes. The tests
check that the repository can list the quotes, look up an ID, handle a missing ID,
and select a random quote.

[`TestDatabaseConfig`](../src/test/java/com/example/demo/TestDatabaseConfig.java)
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

[`DemoApplicationTests`](../src/test/java/com/example/demo/DemoApplicationTests.java)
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
`TestDatabaseConfig.java`. The [CI workflow](../.github/workflows/maven.yml)
also uses this fallback unless you supply an override.

## Optional Spring Boot Docker Compose support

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
