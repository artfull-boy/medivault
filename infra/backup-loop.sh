#!/bin/sh
# Runs INSIDE medivault_postgres. pgBackRest reads the data files locally, compresses them and
# encrypts them with BACKUP_ENC_KEY (AES-256) here on the database server, then writes each backup
# to every repository in BACKUP_REPOS:
#   repo1 = Garage S3 bucket (off the DB container, over HTTPS)
#   repo2 = /var/lib/pgbackrest, local volume in this container (fastest restore)
# WAL goes to all repositories automatically via archive_command.
#   full backup every BACKUP_FULL_INTERVAL_MIN, incremental every BACKUP_INCR_INTERVAL_MIN.
set -u
export PGPASSWORD="$POSTGRES_PASSWORD"
FULL=$(( ${BACKUP_FULL_INTERVAL_MIN:-15} * 60 ))
INCR=$(( ${BACKUP_INCR_INTERVAL_MIN:-5} * 60 ))
REPOS=${BACKUP_REPOS:-1}

# The first boot runs a temporary init server; a backup against it fails and is simply retried next tick.
until pg_isready -q -h /var/run/postgresql; do sleep 5; done
until pgbackrest stanza-create; do echo "[backup] stanza-create failed, retrying..."; sleep 10; done

backup() { # type label -> back up to every repo; succeeds only if all repos succeed
  ok=0
  for r in $REPOS; do
    if pgbackrest --repo="$r" --type="$1" backup; then
      echo "[backup] $2 backup OK (repo$r)"
    else
      echo "[backup] $2 backup FAILED (repo$r)"; ok=1
    fi
  done
  return $ok
}

last_full=0; last_incr=0
while :; do
  now=$(date +%s)
  # pgBackRest is silent on success, so say it ourselves (shows in: docker logs medivault_postgres)
  if [ $((now - last_full)) -ge "$FULL" ]; then
    backup full full && last_full=$now && last_incr=$now
  elif [ $((now - last_incr)) -ge "$INCR" ]; then
    backup incr incremental && last_incr=$now
  fi
  sleep 30
done
