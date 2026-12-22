#!/usr/bin/env bash
# Sobe um Postgres descartável, imita o mínimo do Supabase e roda as migrações (menos o agendamento) e os testes.
set -euo pipefail
cd "$(dirname "$0")/.."
BIN=$(ls -d /usr/lib/postgresql/*/bin | tail -1); DIR=$(mktemp -d); export PGHOST=$DIR PGPORT=54329 PGDATABASE=postgres
RUN=(); [ "$(id -u)" = 0 ] && { chown postgres "$DIR"; RUN=(runuser -u postgres --); export PGUSER=postgres; }
trap '"${RUN[@]}" "$BIN/pg_ctl" -D "$DIR/db" -m immediate stop >/dev/null; rm -rf "$DIR"' EXIT
"${RUN[@]}" "$BIN/initdb" -D "$DIR/db" -A trust -E UTF8 --no-locale >/dev/null
"${RUN[@]}" "$BIN/pg_ctl" -D "$DIR/db" -w -o "-k $DIR -p $PGPORT -c listen_addresses=''" -l "$DIR/log" start >/dev/null
P=(psql -X -q -v ON_ERROR_STOP=1)
"${P[@]}" -f tests/supabase_stub.sql
for f in migrations/*.sql; do [[ $f == *_agendamento.sql ]] && continue; "${P[@]}" -f "$f"; done
"${P[@]}" -f tests/regras.sql
