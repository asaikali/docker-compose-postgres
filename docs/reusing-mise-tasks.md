# Reusing mise tasks in another project

Copy [`.mise/lib/`](../.mise/lib/) and the [task directories](../.mise/tasks/) you need into the same relative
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

[`terminal.sh`](../.mise/lib/terminal.sh) handles terminal titles, coloured messages,
confirmation prompts and opening URLs. Set `NO_COLOR=1` to disable colours.
Redirected output automatically uses plain text. When `PROJECT_ROOT_HASH` is
set, `set_terminal_title` appends it to the task name. Without a hash the
terminal title is just the task name.

[`docker.sh`](../.mise/lib/docker.sh) provides read-only Compose helpers. Pass the
service name from your Compose file and the port **inside** the container.
`published_port` returns the current host port. Use `ready_port` when the
service must also pass its health check.

Add `#MISE tools={jq="latest"}` to tasks that use `project_volumes` or the
port conflict helpers. Use `check_port` to diagnose a failed port mapping
during startup. For a full conflict scan, pass
service and container port pairs to `configured_ports`, e.g. `configured_ports cache:6379`.
See [`pg:doctor`](../.mise/tasks/pg/doctor) for a read-only check using
`conflicting_containers` and `local_listeners`. The [`pg:fix`](../.mise/tasks/pg/fix)
task adds interactive prompts and rechecks the bindings before stopping a container.

Keep the service and volume keys `postgres` and `pgadmin` and include both
health checks so `pg:start` and `pg:status` can detect readiness.
`pg:clean` calls `project_volumes postgres pgadmin` to find the current project's
volumes by their keys in the top-level `volumes` section. The helper checks
the resolved volume names and Compose labels, so it works even after `pg:stop`.
Other services, their volumes, and the network stay in place.

## Adapting the tasks to another service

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
