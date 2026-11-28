#!/usr/bin/env bash
# Applique l'imitation Supabase + toutes les migrations sur une base PostgreSQL
# VIDE, puis lance les tests d'isolation A/B.
# Usage : DB_URL=postgresql://postgres:postgres@localhost:5432/postgres ./scripts/test-db.sh
# NE JAMAIS pointer DB_URL vers la base de production.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${DB_URL:?Définir DB_URL (base de test vide)}"
case "$DB_URL" in *supabase.co*) echo "Refus : DB_URL pointe vers un projet Supabase hébergé." >&2; exit 1;; esac

PSQL=(psql "$DB_URL" -v ON_ERROR_STOP=1 -q)
"${PSQL[@]}" -f supabase/tests/local/supabase_stub.sql
for f in supabase/migrations/*.sql; do
  echo "Migration : $f"
  "${PSQL[@]}" -f "$f"
done
for t in supabase/tests/*.sql; do
  "${PSQL[@]}" -f "$t" 2>&1 | sed -n "s/.*NOTICE:  //p;/TOUS LES TESTS/p"
done
