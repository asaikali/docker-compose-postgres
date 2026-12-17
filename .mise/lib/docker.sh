#!/bin/sh
# Read-only Docker Compose helpers for POSIX shell tasks. Service lookups use
# the current Compose project. Port conflict checks also inspect other Docker
# containers and local processes. The caller controls retries, prompts and
# any changes to containers.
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

# project_volumes VOLUME_KEY [VOLUME_KEY ...]
# Pass keys from the top-level volumes section of the Compose file. Print
# each matching Docker volume name on its own line, including custom names.
# A successful lookup with no matches prints nothing. If listing or inspecting
# volumes fails, return failure so the caller can abort before removing data.
#   volumes=$(project_volumes redis_data redis_config) || die "Cannot list Redis volumes."
project_volumes() (
    # Compose's service filter skips stopped containers. List the whole
    # project's volumes and match their Compose labels so this also works
    # after a stop, regardless of the project name.
    volumes=$(docker compose volumes --quiet) || exit 1
    [ -n "$volumes" ] || exit 0
    while IFS= read -r volume; do
        key=$(docker volume inspect --format '{{index .Labels "com.docker.compose.volume"}}' "$volume") || exit 1
        for requested in "$@"; do
            if [ "$key" = "$requested" ]; then
                printf '%s\n' "$volume"
                break
            fi
        done
    done <<EOF
$volumes
EOF
)

# Port conflict detection
#
# check_port diagnoses a failed start without jq. For a full scan, add
# `#MISE tools={jq="latest"}` to the task. The three scan helpers exchange
# JSON to keep host addresses, ports and container IDs together.
#
#   ports=$(configured_ports cache:6379 dashboard:80)
#   matches=$(conflicting_containers "$ports")
#   local_listeners "$ports" "$matches"

# configured_ports SERVICE:CONTAINER_PORT [SERVICE:CONTAINER_PORT ...]
# Print a JSON array of published TCP mappings from the resolved Compose file.
# This works before containers exist. Supply the same environment overrides as
# at startup. Each entry includes published (host port) and optional host_ip.
# Fail before scanning running containers if a requested mapping is missing or
# two mappings claim the same host address and port. Stopping a container
# cannot resolve either configuration error.
configured_ports() {
    docker compose config --format json | jq -ce '
        def fail($message): $message + "\n" | halt_error(1);

        def mappings($request):
            ($request | split(":")) as [$service, $target] |
            [.services[$service].ports[]? |
                select((.target | tostring) == $target and .protocol == "tcp" and .published != null)
            ] |
            if length == 0 then
                fail("No published TCP mapping for \($request). Check the service name and container port.")
            else .[] + {request: $request} end;

        # An omitted address covers all interfaces. Explicit wildcards cover
        # only addresses in their own IP family.
        def overlaps($a; $b):
            $a == null or $b == null or $a == $b or
            (($a | contains(":")) == ($b | contains(":")) and
                ([$a, $b] | any(. == "0.0.0.0" or . == "::")));

        # Compare each binding with the ones already checked. Repeating
        # the same request is harmless. Drop the diagnostic labels at the end.
        [$ARGS.positional[] as $request | mappings($request)] |
        reduce .[] as $port ([];
            (first(.[] | select(
                .published == $port.published and overlaps(.host_ip; $port.host_ip)
            )) // null) as $other |
            if $other == $port then .
            elif $other then
                fail("Port conflict between \($other.request) and \($port.request) " +
                     "on TCP host port \($port.published). Choose different host ports.")
            else . + [$port] end
        ) | map(del(.request))
    ' --args "$@"
}

# conflicting_containers PORTS_JSON [CONTAINER_ID]
# Print a JSON object mapping each matching full container ID to its sorted,
# unique host ports, e.g. {"abc...":["6379"]}. An empty object means no match.
# Include the caller's own containers so their port forwarders can be excluded
# from local process checks. The caller decides which IDs to skip or prompt for.
# Pass one full ID to recheck its bindings after an interactive confirmation.
conflicting_containers() (
    wanted=$1
    if [ "$#" -eq 1 ]; then
        ids=$(docker ps --quiet --no-trunc) || exit 1
    else
        ids=$2
    fi
    if [ -z "$ids" ]; then
        printf '{}\n'
        exit 0
    fi

    # Batch the hex IDs in one inspect call where possible. Request only IDs
    # and published bindings. A wildcard bind overlaps any host IP.
    bindings=$(printf '%s\n' "$ids" | xargs docker container inspect --format \
        '{"id":"{{.Id}}","ports":{{json .NetworkSettings.Ports}}}') || exit 1
    printf '%s\n' "$bindings" | jq -cse --argjson wanted "$wanted" '
        map({
            key: .id,
            value: ([
                (.ports // {}) | to_entries[] | select(.key | endswith("/tcp")) | .value[]? |
                . as $bound | $wanted[] |
                select(.published == $bound.HostPort) |
                select(.host_ip == $bound.HostIp or (.host_ip // "0.0.0.0") == "0.0.0.0"
                    or $bound.HostIp == "0.0.0.0") |
                .published
            ] | unique)
        }) | map(select(.value != [])) | from_entries
    '
)

# local_listeners PORTS_JSON MATCHES_JSON
# Print one diagnostic per visible TCP listener on the requested addresses.
# Skip ports claimed by Docker to avoid reporting Docker's own port forwarders.
# Return 0 even if no listeners match, 2 if lsof is needed but unavailable,
# or 1 if the input cannot be processed. Never signal a local process.
local_listeners() (
    bindings=$(printf '%s\n' "$1" | jq -r --argjson matches "$2" '
        [$matches[][]] as $busy |
        .[] | select(.published as $port | $busy | index($port) == null) |
        (.host_ip // "0.0.0.0") + ":" + .published
    ') || exit 1
    [ -n "$bindings" ] || exit 0
    command -v lsof >/dev/null 2>&1 || exit 2

    # Split at the last colon to keep IPv6 addresses intact. Read lsof fields
    # instead of display columns because command names can contain spaces.
    while IFS= read -r binding; do
        ip=${binding%:*}
        port=${binding##*:}
        lsof -nP -iTCP:"$port" -sTCP:LISTEN -FpcuLn |
            awk -v ip="$ip" -v port="$port" '
                /^p/ { pid = substr($0, 2); user = "unknown" }
                /^c/ { command = substr($0, 2) }
                /^u/ { user = substr($0, 2) }
                /^L/ { user = substr($0, 2) }
                /^n/ {
                    address = substr($0, 2)
                    sub(/:[0-9]+$/, "", address)
                    if (ip == "0.0.0.0" || address == "*" || address == ip || address == "[" ip "]")
                        printf "Port conflict with local process %s (PID %s, user %s) on TCP %s.\n", command, pid, user, port
                }
            '
    done <<EOF
$bindings
EOF
)

# check_port SERVICE CONTAINER_PORT PORT_VARIABLE TASK_NAMESPACE
# Return 0 silently for an active port mapping. On failure, inspect the port
# requested at container creation and report the Docker owner or lsof output.
# Return 1 so the caller can check the remaining services before exiting.
# The namespace supplies the :fix, :logs and :start task names in the hints.
# Source terminal.sh first for error and info. Redirect stdout to stderr when
# calling this helper to keep the diagnostics together.
#   check_port cache 6379 REDIS_PORT redis >&2 || exit 1
check_port() (
    service=$1
    target=$2
    variable=$3
    namespace=$4

    published_port "$service" "$target" >/dev/null 2>&1 && exit 0

    # The container retains the requested host port even when binding failed.
    id=$(container_id --all "$service" 2>/dev/null) || exit 1
    [ -n "$id" ] || exit 1
    port=$(docker inspect --format \
        "{{range index .HostConfig.PortBindings \"$target/tcp\"}}{{.HostPort}}{{end}}" "$id") || exit 1
    if [ -z "$port" ]; then
        error "$service has no published port for $target/tcp. Check the Compose port mapping."
        exit 1
    fi

    owner=$(docker ps --format '{{.Names}} {{.Ports}}' |
        awk -v port="$port" 'index($0, ":" port "->") {print $1}')
    if [ -n "$owner" ]; then
        error "$service cannot publish port $port. Docker container $owner is using it."
        info "Run 'mise ${namespace}:fix' to review conflicts and choose which containers to stop."
    elif command -v lsof >/dev/null && lsof -nP -iTCP:"$port" -sTCP:LISTEN; then
        error "$service cannot publish port $port. A local process is listening on it."
    else
        error "$service has no active mapping for port $port. Check 'mise ${namespace}:logs'."
        exit 1
    fi
    info "Set $variable to a free port and retry 'mise ${namespace}:start'."
    exit 1
)
