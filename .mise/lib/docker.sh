#!/bin/sh
# Read-only Docker Compose helpers for POSIX shell tasks. All lookups use the
# current Compose project and service names from its configuration. The caller
# handles messages, retries and any changes to containers.
#
# Example task for a service with a health check and a published TCP port
#   #!/bin/sh
#   set -eu
#   . "${MISE_PROJECT_ROOT:?}/.mise/lib/terminal.sh"
#   . "${MISE_PROJECT_ROOT:?}/.mise/lib/docker.sh"
#   show_status redis
#   port=$(ready_port redis 6379) || die "Redis is not ready."
#   success "Redis is listening on host port $port."

# container_id [--all] SERVICE [SERVICE ...]
# Print one full container ID per line. By default only running containers
# match. Use --all to include stopped containers and failed starts. A successful
# lookup with no matches prints nothing, so check the result before using it.
#   id=$(container_id redis)
#   [ -n "$id" ] || die "Redis is not running."
container_id() {
    if [ "${1:-}" != --all ]; then
        set -- --status running "$@"
    fi
    docker compose ps --quiet --no-trunc "$@"
}

# service_running SERVICE
# Return success if at least one container is running, even while its health
# check is starting or failing. This predicate produces no stdout.
#   service_running redis || die "Start Redis first."
service_running() {
    [ -n "$(container_id "$1")" ]
}

# service_health SERVICE
# Print the current health of each running container (starting, healthy or
# unhealthy). An empty result means no running container or no health check.
# Read the value to determine readiness. The exit status is Compose's.
service_health() {
    docker compose ps --status running --format '{{.Health}}' "$1"
}

# published_port SERVICE CONTAINER_PORT
# Print the live host port for a TCP mapping, including any startup override.
# Return failure without printing a port if the mapping is missing or invalid.
# Compose can report :0 when a container starts without a working port binding.
# The subshell keeps temporary variables out of the calling task.
published_port() (
    binding=$(docker compose port "$1" "$2") || exit 1
    port=${binding##*:}
    case "$port" in
        ''|0*|*[!0-9]*) exit 1 ;;
    esac
    [ "$port" -le 65535 ] || exit 1
    printf '%s\n' "$port"
)

# ready_port SERVICE CONTAINER_PORT
# For a single-container service, print its host port only when healthy.
# This is an immediate check. It fails if the service has no health check.
#   if port=$(ready_port dashboard 80); then open_browser "http://localhost:$port"; fi
ready_port() {
    [ "$(service_health "$1")" = healthy ] || return 1
    published_port "$1" "$2"
}

# show_status [SERVICE ...]
# Print a table of running and stopped containers. Omit the service names for
# the whole project, or pass a list to keep unrelated services out of the table.
#   show_status web worker
show_status() {
    docker compose ps --all --format 'table {{.Service}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}' "$@"
}
