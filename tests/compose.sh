#!/usr/bin/env bash
# Run after ./mvnw package. Use two disposable linked worktrees and no developer volumes.
set -euo pipefail
cd "$(dirname "$0")/.."
jars=("$PWD"/target/docker-compose-postgres-*.jar)
if [[ ${#jars[@]} != 1 || ! -f ${jars[0]} ]]; then
    echo "Run ./mvnw clean package to build one application JAR." >&2
    exit 1
fi

fail() { echo "FAIL: $*" >&2; exit 1; }
expect() { [[ $1 == "$2" ]] || fail "Expected '$2', got '$1'"; }

# A failed Docker query must not count as an empty result.
expect_empty() {
    local output
    output=$("$@")
    [[ -z $output ]] || fail "Unexpected resources from '$*': $output"
}

# Never inherit another checkout's Compose project, credentials or port overrides.
unset COMPOSE_FILE COMPOSE_PROJECT_NAME COMPOSE_PROFILES COMPOSE_ENV_FILES
unset PROJECT_ROOT_HASH API_PORT SERVER_PORT PG_PORT PG_ADMIN_PORT PG_USER PG_PASSWORD
unset PG_ADMIN_EMAIL PG_ADMIN_PASSWORD
scratch=$(mktemp -d)
scratch=$(cd "$scratch" && pwd -P)
main=$scratch/main
first=$scratch/first
second=$scratch/second
api_pid=
projects=()

cleanup() {
    local result=$? project
    trap - EXIT
    set +eu
    if [[ -n $api_pid ]]; then
        kill "$api_pid" 2>/dev/null
        wait "$api_pid" 2>/dev/null
    fi
    cd "$main" || exit 1
    for project in "${projects[@]}"; do
        docker compose -p "$project" down --volumes || result=1
    done
    if [[ $result != 0 && -f $scratch/api.log ]]; then
        tail -60 "$scratch/api.log" >&2
    fi
    cd / || exit 1
    rm -rf "$scratch"
    exit "$result"
}
git init -q "$main"
trap cleanup EXIT
trap 'exit 1' INT TERM
cp -R .mise compose.yaml mise.toml "$main/"
export MISE_TRUSTED_CONFIG_PATHS="$scratch" MISE_STATE_DIR="$scratch/state"
git -C "$main" add .mise compose.yaml mise.toml
git -C "$main" -c commit.gpgsign=false -c user.name=Test -c user.email=test@example.invalid commit -qm fixture
git -C "$main" worktree add -q --detach "$first"
git -C "$main" worktree add -q --detach "$second"

checkout_env() { mise -C "$1" exec -- printenv "$2"; }
expect "$(checkout_env "$main" API_PORT)" 8080
expect "$(checkout_env "$main" PG_PORT)" 15432
expect "$(checkout_env "$main" PG_ADMIN_PORT)" 15433
first_api=$(checkout_env "$first" API_PORT)
# Different paths can land on the same mise port slot.
if [[ $(checkout_env "$second" API_PORT) == "$first_api" ]]; then
    git -C "$main" worktree move "$second" "$scratch/alternate"
    second=$scratch/alternate
fi
[[ $(checkout_env "$second" API_PORT) != "$first_api" ]] || fail "Worktrees share an API port"

sql() { mise pg:psql -- -X -v ON_ERROR_STOP=1 -At -d "$1" -c "$2" </dev/null; }
check_services() {
    local pg=$1 admin=$2
    expect "$(mise exec -- docker compose ps --format '{{.Service}} {{.Health}}' postgres pgadmin | sort)" \
        $'pgadmin healthy\npostgres healthy'
    expect "$(mise exec -- docker compose port postgres 5432)" "127.0.0.1:$pg"
    expect "$(mise exec -- docker compose port pgadmin 80)" "127.0.0.1:$admin"
    curl --max-time 5 -fsS "http://127.0.0.1:$admin/misc/ping" >/dev/null
    expect "$(sql postgres "SELECT datname || ':' || pg_get_userbyid(datdba)
        FROM pg_database WHERE datname IN ('demo1', 'demo2') ORDER BY datname")" $'demo1:demo1\ndemo2:demo2'
    expect "$(sql demo2 "SELECT extname FROM pg_extension WHERE extname='vector'")" vector
    expect "$(sql demo1 "SELECT count(*) FROM pg_extension WHERE extname='vector'")" 0
}

for tree in "$first" "$second"; do
    cd "$tree"
    digest=$(printf '%s' "$tree" | shasum -a 256)
    hash=p${digest:0:7}
    project=docker-compose-postgres-$hash
    expect "$(checkout_env "$tree" PROJECT_ROOT_HASH)" "$hash"
    expect "$(checkout_env "$tree/.mise/tasks" COMPOSE_PROJECT_NAME)" "$project"
    api=$(checkout_env "$tree" API_PORT)
    pg=$(checkout_env "$tree" PG_PORT)
    admin=$(checkout_env "$tree" PG_ADMIN_PORT)
    (( api > 8080 )) || fail "Expected a linked worktree port"
    expect "$pg" "$((15432 + 2 * (api - 8080)))"
    expect "$admin" "$((pg + 1))"
    echo "Checking $project (API $api, PostgreSQL $pg, pgAdmin $admin)"
    mise exec -- docker compose config --format json | jq -e --arg name "$project" '
        .name == $name and .networks.default.name == ($name + "_default") and
        .volumes.postgres.name == ($name + "_postgres") and
        .volumes.pgadmin.name == ($name + "_pgadmin")' >/dev/null

    # Only allow cleanup of a new project whose names we just verified.
    expect_empty docker ps -aq --filter "label=com.docker.compose.project=$project"
    expect_empty docker volume ls -q --filter "name=^${project}_"
    expect_empty docker network ls -q --filter "name=^${project}_default$"
    mise pg:doctor
    projects+=("$project")
    mise pg:start >/dev/null
    mise pg:doctor
    check_services "$pg" "$admin"
done

# Run the packaged API in the second worktree. A marker proves which database it uses.
cd "$second"
mise exec -- java -jar "${jars[0]}" >"$scratch/api.log" 2>&1 &
api_pid=$!
url="http://127.0.0.1:$api"
for ((i=0; i<60; i++)); do
    kill -0 "$api_pid" || fail "API exited during startup"
    if curl --max-time 2 -fs "$url/actuator/health" | jq -e '.status == "UP"' >/dev/null; then break; fi
    sleep 1
done
curl --max-time 5 -fsS "$url/actuator/health" | jq -e '.status == "UP"' >/dev/null
sql demo1 "UPDATE quotes SET author = 'second worktree' WHERE id = 4"
check_api() {
    curl --max-time 5 -fsS "$url/quotes/4" | jq -e '.id == 4 and .author == "second worktree"' >/dev/null
}
check_api

cd "$first"
expect "$(sql demo1 "SELECT to_regclass('public.quotes') IS NULL")" t
mise pg:stop
if refusal=$(mise pg:clean </dev/null 2>&1); then
    fail "Unconfirmed cleanup succeeded"
fi
[[ $refusal == *"requires confirmation"* ]] || fail "$refusal"
expect "$(mise exec -- docker compose volumes --quiet | sort)" \
    "${projects[0]}_pgadmin"$'\n'"${projects[0]}_postgres"
mise pg:clean --force
expect_empty mise exec -- docker compose ps --all --quiet
expect_empty docker volume ls -q --filter "name=^${projects[0]}_"

cd "$second"
check_services "$pg" "$admin"
check_api
echo "Compose worktree isolation passed."
