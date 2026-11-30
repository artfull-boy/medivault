#!/bin/sh
# Runs in medivault_backup_mirror (rclone image, NO network). Every MIRROR_INTERVAL_MIN it copies
# the encrypted local pgBackRest repository (repo2, mounted READ-ONLY from the DB container's
# volume) to its own on-site volume /onsite.
#   - files stay AES-256 encrypted: this container never has BACKUP_ENC_KEY
#   - read-only source: it cannot alter or delete the DB container's backups
#   - no network: nothing to download from S3, so no cloud egress cost
#   - "copy", not "sync": deletions are NOT mirrored, so wiping the DB container's repo does not
#     wipe the on-site copy. Old files are pruned locally after MIRROR_KEEP_DAYS.
set -u
INT=$(( ${MIRROR_INTERVAL_MIN:-5} * 60 ))
SRC=/source
DST=/onsite/pgbackrest

while :; do
  if rclone copy "$SRC" "$DST" --log-level ERROR; then
    # *.info files hold the repo's identity and are rarely rewritten (archive.info only once): never prune them.
    rclone delete "$DST" --min-age "${MIRROR_KEEP_DAYS:-7}d" --exclude "*.info" --exclude "*.info.copy" --log-level ERROR
    rclone rmdirs "$DST" --leave-root --log-level ERROR
    echo "[mirror] on-site copy up to date: $(du -sh "$DST" | cut -f1), $(find "$DST" -type f | wc -l) files"
  else
    echo "[mirror] copy FAILED, on-site copy left untouched"
  fi
  sleep "$INT"
done
