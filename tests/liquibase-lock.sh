#!/usr/bin/env bash
# Run with bash tests/liquibase-lock.sh. Never connect to an installation.
set -euo pipefail
cd "$(dirname "$0")/.."
db=$(docker run -d --network none -e POSTGRES_PASSWORD=test postgres:14-alpine)
trap 'docker rm -fv "$db" >/dev/null' EXIT

sql() {
    docker exec -i "$db" psql -XAtq -v ON_ERROR_STOP=1 -U postgres "$@"
}

for i in {1..60}; do
    docker exec "$db" pg_isready -h 127.0.0.1 -U postgres >/dev/null && break
    sleep 1
done
sql <<'SQL'
CREATE ROLE clinlims;
CREATE SCHEMA clinlims AUTHORIZATION clinlims;
SET ROLE clinlims;
CREATE TABLE clinlims.databasechangeloglock (
    id integer PRIMARY KEY, locked boolean NOT NULL, lockgranted timestamp, lockedby text
);
INSERT INTO clinlims.databasechangeloglock VALUES (1, true, now(), 'old-webapp');
SQL

# Liquibase holds a committed flag, not a row lock, while a changeset runs.
docker exec -d -e PGAPPNAME=migrator "$db" psql -U postgres -c 'SELECT pg_sleep(60)'
pid=
for i in {1..30}; do
    pid=$(sql -c "SELECT pid FROM pg_stat_activity WHERE application_name = 'migrator'")
    [[ -n "$pid" ]] && break
    sleep 1
done
[[ -n "$pid" ]]
recover() {
    sql -c 'SET ROLE clinlims' -f - < scripts/release-liquibase-lock.sql
}
if output=$(recover 2>&1); then
    echo 'Recovery succeeded with another client connected' >&2
    exit 1
fi
[[ "$output" == *"Other sessions are connected"* ]]
[[ $(sql -c 'SELECT locked, lockedby FROM clinlims.databasechangeloglock') == 't|old-webapp' ]]
sql -c "SELECT pg_terminate_backend($pid, 5000)" >/dev/null

recover
[[ $(sql -c 'SELECT locked, lockgranted, lockedby FROM clinlims.databasechangeloglock') == 'f||' ]]
recover
[[ $(sql -c 'SELECT count(*) FROM clinlims.databasechangeloglock WHERE NOT locked') == 1 ]]
