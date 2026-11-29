#!/usr/bin/env bash
# Compares a default PostgreSQL install with the hardened MediVault instance.
# Run from the project root:  bash scripts/analyze_baseline.sh
set -uo pipefail
cd "$(dirname "$0")/.."

IMAGE="postgres:16-alpine"
SETTINGS="'ssl','password_encryption','log_connections','log_disconnections','log_statement','row_security','listen_addresses'"
PGPW="$(grep '^POSTGRES_PASSWORD=' .env | cut -d= -f2-)"

# ---------- Part A: a fresh default install (throwaway container) ----------
echo "=== A. DEFAULT install ($IMAGE, no hardening) ==="
docker rm -f pg_baseline >/dev/null 2>&1
docker run -d --name pg_baseline -e POSTGRES_PASSWORD=baseline "$IMAGE" >/dev/null
echo "Waiting for the default server to start..."
sleep 3
until docker exec pg_baseline pg_isready -U postgres >/dev/null 2>&1; do sleep 1; done
sleep 3   # let the image finish its first-start restart

echo -e "\n--- A1. Default authentication rules (pg_hba.conf) ---"
docker exec pg_baseline sh -c "grep -v '^#' /var/lib/postgresql/data/pg_hba.conf | grep -v '^$'"

echo -e "\n--- A2. Default security & logging parameters ---"
docker exec pg_baseline psql -U postgres -c \
  "SELECT name, setting FROM pg_settings WHERE name IN ($SETTINGS) ORDER BY name;"

docker rm -f pg_baseline >/dev/null
echo "(default container removed)"

# ---------- Part B: the running MediVault instance ----------
echo -e "\n=== B. HARDENED MediVault instance ==="

echo -e "\n--- B1. Active authentication rules ---"
docker exec -e PGPASSWORD="$PGPW" medivault_postgres psql -U postgres -d medivault -c \
  "SELECT type, database, user_name, address, auth_method FROM pg_hba_file_rules;"

echo -e "\n--- B2. Security & logging parameters ---"
docker exec -e PGPASSWORD="$PGPW" medivault_postgres psql -U postgres -d medivault -c \
  "SELECT name, setting FROM pg_settings WHERE name IN ($SETTINGS) ORDER BY name;"

echo -e "\n--- B3. Published ports (database should have none) ---"
echo "medivault_postgres: $(docker port medivault_postgres || true)"
echo "medivault_pgadmin:  $(docker port medivault_pgadmin || true)"
