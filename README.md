# MediVault — Secure Outpatient Clinic Database

A containerized **PostgreSQL 16** database environment for an outpatient medical clinic, featuring Role-Based Access Control (RBAC), Row-Level Security (RLS), column-level encryption (`pgcrypto`), and a tamper-evident SHA-256 hash-chained audit log.

## Architecture

```mermaid
flowchart TB
    user["Browser on your PC"]

    subgraph net["Docker network medivault-net 172.28.0.0/24 (no database port published)"]
        pgadmin["pgAdmin 4<br/>medivault_pgadmin<br/>172.28.0.3"]

        subgraph dbc["medivault_postgres 172.28.0.2"]
            pg[("PostgreSQL 16<br/>RBAC + RLS + pgcrypto<br/>pgaudit, append-only AuditLog")]
            loop["backup-loop<br/>pgBackRest full + incremental<br/>AES-256 encryption here"]
            repo2[("copy 1: repo2<br/>local encrypted repo")]
        end

        mirror[("copy 3: medivault_backup_mirror<br/>on-site mirror, no network")]

        logship["medivault_logship 172.28.0.13<br/>log shipper + audit anchors<br/>runs as aud_smith"]
        test[("medivault_test 172.28.0.14<br/>restored copy for migrations<br/>no TCP port")]
        tls["garage-tls 172.28.0.11<br/>Caddy HTTPS proxy"]

        subgraph s3["medivault_garage 172.28.0.10 (S3 storage)"]
            bb[("copy 2: medivault-backups<br/>key: postgres")]
            ab[("medivault-audit<br/>key: audit-shipper")]
        end

        certs[["cert-init (one-shot)<br/>lab CA + TLS certificates"]]
        ginit[["garage-init (one-shot)<br/>buckets + access keys"]]
    end

    user -->|"HTTPS, TLS 1.3<br/>https://localhost:5050"| pgadmin
    pgadmin -->|"TLS 1.3, verify-full"| pg
    pg -->|"WAL archive, AES-256"| tls
    loop -->|"backups, AES-256"| tls
    loop --> repo2
    repo2 -->|"read-only copy"| mirror
    logship -->|"logs + anchors"| tls
    tls --> bb
    tls --> ab
    bb -->|"restore on first start"| test
    logship -.->|"Unix socket + shared log volume"| pg
    certs -.-> pg
    certs -.-> pgadmin
    ginit -.-> s3
```

| Arrow | What travels on it | Protection |
|---|---|---|
| Browser → pgAdmin | the web UI | HTTPS, TLS 1.3 (lab CA), `Secure` cookies, bound to `127.0.0.1` only |
| pgAdmin → PostgreSQL | SQL queries and results | TLS 1.3, certificate and host name verified (`verify-full`); plaintext logins rejected |
| PostgreSQL → Garage | WAL (every change) and full/incremental backups | encrypted with AES-256 **inside** the database container, then sent over HTTPS |
| backup-loop → repo2 → mirror | the same encrypted backups, kept locally and copied on-site | mirror reads repo2 read-only, has no network and no keys |
| Log shipper → Garage | server logs (errors, logins, pgaudit) + audit-chain anchors | HTTPS; separate bucket and key the database container never holds |
| Garage → test server | latest backup, decrypted and replayed | test server has no network port, only `docker exec` reaches it |
| Dotted lines | setup and local access | one-shot init containers, Unix socket (never leaves the host) |

---

## 1. Quick Start

### Prerequisites
- Docker & Docker Compose
- Node.js (for password generation — no npm install needed, uses built-in `crypto`)

### Setup & Launch

```bash
# 1. Generate all passwords and write them to .env.example
node scripts/generate-passwords.js

# 2. Open .env.example and confirm TRUSTED_IP (default: 127.0.0.1 for local dev)
#    Then generate config/pg_hba.conf from the template
bash scripts/setup.sh

# 3. Start the containers
docker compose up -d
```

On first launch PostgreSQL automatically runs all init scripts in `init-scripts/` in alphabetical order to create the schema, roles, policies, users, and sample data.

### Reset the Database

> Upgrading from the alpine image (before pgaudit/pgBackRest) **requires** this reset: the image is now Debian-based and the new init script `08_audit_immutability.sql` only runs on an empty volume.

If you edit any init script or want a clean slate, wipe the volume and restart:

```bash
docker compose down -v && docker compose up -d
```

---

## 2. Access Model

```
Windows browser
      │
      │  https://localhost:5050   (TLS 1.3, lab CA)
      ▼
┌─────────────────────┐
│   pgAdmin 4 (web)   │  container: medivault_pgadmin  172.28.0.3
│   port 5050 only    │
└──────────┬──────────┘
           │  TLS 1.3, sslmode=verify-full  172.28.0.2:5432
           ▼
┌─────────────────────┐
│   PostgreSQL 16     │  container: medivault_postgres  172.28.0.2
│   port NOT exposed  │
└─────────────────────┘
           ▲
           │  Unix socket only
     docker exec medivault_postgres psql -U postgres
```

| Path | Who | Allowed |
|------|-----|---------|
| Browser → pgAdmin web UI | Anyone with pgAdmin credentials | ✅ |
| pgAdmin → PostgreSQL | App users (`dr_house`, `nurse_joy`, etc.) | ✅ |
| pgAdmin → PostgreSQL | `postgres` superuser | ✗ blocked by pg_hba.conf |
| Windows pgAdmin / DBeaver / psql → PostgreSQL directly | Anyone | ✗ port 5432 not published |
| `docker exec` shell → PostgreSQL | `postgres` superuser | ✅ unix socket only |

---

## 3. Ports & Services

| Service | Container | Published Port | URL |
|---------|-----------|---------------|-----|
| pgAdmin 4 | `medivault_pgadmin` | `127.0.0.1:5050` | https://localhost:5050 |
| PostgreSQL 16 | `medivault_postgres` | **none** | internal only (`medivault-db:5432`) |

pgAdmin credentials are in `.env.example` (`PGADMIN_EMAIL`, `PGADMIN_PASSWORD`).

---

## 4. Connecting pgAdmin to the Database

1. Open **https://localhost:5050** and log in with `PGADMIN_EMAIL` / `PGADMIN_PASSWORD` from `.env`.
   The first time, the browser warns about the certificate until you trust the lab CA (see section 12).
2. The **MediVault** server (host `medivault-db`) is already listed (from `config/pgadmin-servers.json`). The test server is deliberately not reachable from pgAdmin (see section 11).
3. Open it and enter the password for `dr_house` (from `.env`). To log in as someone else, right-click the server → **Properties** → **Connection** → change **Username**.

Both entries use `sslmode=verify-full`: pgAdmin refuses to connect unless the server presents a certificate signed by the lab CA **and** issued for that host name. If you add a server by hand, set **SSL mode = verify-full** on the **Parameters** tab, leave **Root certificate** empty (pgAdmin would look for it inside its own storage folder; the container already points libpq at the lab CA via `PGSSLROOTCERT`), and always use the host name, not an IP address.

> The `postgres` superuser is blocked over TCP by pg_hba.conf. Use `docker exec` to reach it (see section 6).

---

## 5. Demo Accounts

Passwords are generated by `node scripts/generate-passwords.js` and stored in `.env.example`.

| Username | Role | Scope |
|----------|------|-------|
| `dr_house` | `role_doctor` | Sees only patients with appointments with him; full MedicalRecord access |
| `dr_wilson` | `role_doctor` | Same scope, different patient set |
| `dr_lefebvre` | `role_doctor` | Cardiology; also sees Alice (cross-doctor demo) |
| `dr_nguyen` | `role_doctor` | Pediatrics; child patients only |
| `dr_rossi` | `role_doctor` | Dermatology |
| `nurse_joy` | `role_nurse` | Read-only on Patient/Appointment; writes `vital_signs` only |
| `recep_pam` | `role_receptionist` | Manages patient contact data and appointments (no delete) |
| `pat_alice` | `role_patient` | Sees only her own rows across all tables |
| `pat_bob` | `role_patient` | Same isolation, different patient |
| `svc_billing` | `role_billing_service` | Completed appointments + billing columns only |
| `aud_smith` | `role_auditor` | Read-only on AuditLog + Invoice; runs integrity checks |
| `adm_root` | `role_admin` | Manages staff accounts and patient contact data |

---

## 6. Superuser Access (postgres)

The `postgres` superuser is **only accessible from inside the container shell**. It has no TCP access, even from pgAdmin.

```bash
# Open an interactive superuser shell (password from .env.example → POSTGRES_PASSWORD)
docker exec -it medivault_postgres psql -U postgres -d medivault -W

# One-off commands
docker exec -it medivault_postgres psql -U postgres -d medivault -c "\du"
docker exec -it medivault_postgres psql -U postgres -d medivault -c "\dt"
```

### Password Rotation (without rebuilding)

```bash
node scripts/generate-passwords.js
docker exec -i medivault_postgres psql -U postgres medivault < config/set-passwords.sql
```

---

## 7. RBAC Design

### Role Privileges Summary

| Role | Patient | Doctor | Appointment | MedicalRecord | Prescription | Invoice | AuditLog |
|------|---------|--------|-------------|---------------|--------------|---------|----------|
| `role_doctor` | SELECT (id, name, dob, phone) | SELECT+UPDATE self | UPDATE status | Full CRUD | Full CRUD | — | — |
| `role_nurse` | SELECT all | SELECT | SELECT | vital_signs only | SELECT | — | — |
| `role_receptionist` | SELECT+INSERT+UPDATE contact cols | SELECT | SELECT+INSERT+UPDATE | — | — | SELECT | — |
| `role_patient` | SELECT+UPDATE own contact cols | SELECT (name, specialty) | SELECT+INSERT | SELECT | SELECT | SELECT | — |
| `role_billing_service` | SELECT (id, name, address) | — | SELECT (completed only via RLS) | — | — | Full CRUD | — |
| `role_auditor` | — | — | — | — | — | SELECT | SELECT + verify fn |
| `role_admin` | SELECT+UPDATE contact cols | Full CRUD | SELECT | — | — | — | — |

### Key Hardening Decisions

- `role_doctor` — column-level SELECT on Patient excludes `billing_address` and `email`
- `role_receptionist` — DELETE removed from Appointment; cancellation is an UPDATE to `status = 'cancelled'`
- `role_admin` — `CREATEROLE` removed; role creation is a superuser-only operation via `docker exec`
- All roles are `NOLOGIN` group roles; individual login accounts are assigned to them in `06_create_users.sh`

---

## 8. Security Tests

### Test 1 — Patient Row Isolation (RLS)

Connect in pgAdmin as `pat_alice` and run:

```sql
SELECT patient_id, name, email FROM Patient;
```

Expected: **1 row** (Alice only). Bob's record is hidden by `patient_self_policy`.

### Test 2 — Doctor Patient Scope (RLS)

Connect as `dr_house`:

```sql
SELECT patient_id, name FROM Patient;
```

Expected: **Alice Martin only**. Dr. Wilson's patient (Bob) is invisible.

### Test 3 — Billing Service Column + Row Restriction

Connect as `svc_billing`:

```sql
-- Allowed: limited columns
SELECT patient_id, name, billing_address FROM Patient;

-- Allowed: only completed appointments (RLS)
SELECT * FROM Appointment;

-- Denied: full patient row
SELECT * FROM Patient;
```

Expected: third query fails with `ERROR: permission denied for table patient`.

### Test 4 — Column-Level Encryption (pgcrypto)

Connect as `dr_house`:

```sql
-- Raw ciphertext (BYTEA)
SELECT record_id, diagnosis, vital_signs FROM MedicalRecord;

-- Decrypted: replace <MEDIVAULT_ENC_KEY> with the value from .env
SELECT record_id,
       pgp_sym_decrypt(diagnosis, '<MEDIVAULT_ENC_KEY>') AS diagnosis,
       vital_signs
FROM MedicalRecord;
```

> Seed data (`07_seed_data.sh`) is encrypted with `MEDIVAULT_ENC_KEY` from `.env`, the same key the application must use.
> A wrong key fails with `ERROR: Wrong key or corrupt data`.

### Test 5 — Tamper-Evident Audit Log

Connect as `aud_smith`:

```sql
-- Inspect the hash chain
SELECT log_id, db_user, action, object_name,
       left(prev_hash, 12) AS prev,
       left(curr_hash, 12) AS curr
FROM AuditLog;

-- Verify chain integrity
SELECT * FROM verify_audit_log_integrity();
```

Expected: `is_valid = true | All audit log entries verified intact.`

---

## 9. Repository Structure

```
medivault/
├── docker-compose.yml              # PostgreSQL 16 + pgAdmin 4; Postgres port NOT published
├── .env.example                    # All credentials (generated by scripts/generate-passwords.js)
├── .gitignore
├── README.md
├── config/
│   ├── postgresql.conf             # Logging, pgaudit, WAL archiving (main + test server)
│   ├── pgadmin-servers.json        # Pre-registered pgAdmin servers (TLS verify-full)
│   ├── pg_hba.conf.template        # Auth rules template (TRUSTED_IP substituted by setup.sh)
│   ├── pg_hba.conf                 # Generated — do not commit (in .gitignore)
│   └── set-passwords.sql           # Generated — password rotation script (in .gitignore)
├── init-scripts/                   # Auto-executed in alphabetical order on first container start
│   ├── 01_extensions.sql           # Enables pgcrypto
│   ├── 02_schema.sql               # 7 core tables
│   ├── 03_audit_chain.sql          # SHA-256 hash-chain trigger + auditor verify function
│   ├── 04_roles_and_rbac.sql       # 7 group roles + table/column GRANTs
│   ├── 05_rls_policies.sql         # Row-Level Security policies per actor
│   ├── 06_create_users.sh          # Creates 9 login users from PW_* env vars
│   ├── 06_seed_data.sql            # Placeholder (data moved to 07_seed_data.sh)
│   ├── 07_seed_data.sh             # Inserts sample data; encrypts with MEDIVAULT_ENC_KEY
│   └── 08_audit_immutability.sql   # Append-only AuditLog, ENABLE ALWAYS triggers, DDL guard
├── infra/
│   ├── postgres.Dockerfile         # postgres:16 + pgaudit + pgBackRest
│   ├── db-entrypoint.sh            # Starts backup-loop.sh inside the DB container
│   ├── backup-loop.sh              # Full/incr backups to repo1 (Garage) + repo2 (local), encrypted on the DB server
│   ├── backup-mirror.sh            # On-site mirror of repo2 (read-only source, no network)
│   ├── log-shipper.sh              # Ships + prunes logs, saves audit anchors
│   ├── verify-audit.sh             # In-DB chain check + off-box anchor check
│   ├── test-entrypoint.sh          # Test server: restore latest backup, then start
│   ├── cert-init.sh                # Lab CA + TLS certs for Postgres and pgAdmin
│   ├── garage-init.sh              # Buckets + access keys
│   ├── garage.toml / Caddyfile     # Garage S3 + TLS proxy
└── scripts/
    ├── generate-passwords.js       # Generates all passwords, writes .env.example + config/set-passwords.sql
    ├── setup.sh                    # Substitutes TRUSTED_IP into config/pg_hba.conf
    └── analyze_baseline.sh         # Inspects default PostgreSQL security settings
```

---

## 10. Network Architecture

Both containers share an isolated Docker bridge network (`medivault-net`, subnet `172.28.0.0/24`) with fixed IPs:

| Container | IP |
|-----------|----|
| `medivault_postgres` | `172.28.0.2` |
| `medivault_pgadmin` | `172.28.0.3` |
| `medivault_garage` (S3 API) | `172.28.0.10` |
| `medivault_garage_tls` (HTTPS → Garage) | `172.28.0.11` |
| `medivault_logship` (log shipper) | `172.28.0.13` |
| `medivault_test` (migration/test) | `172.28.0.14` |

pg_hba.conf rules (see `config/pg_hba.conf.template`):

| Rule | Match | Method |
|------|-------|--------|
| Local Unix socket | all users | scram-sha-256 |
| TCP from any IP | `postgres` user | reject |
| TCP **with TLS** from `172.28.0.3/32` (`hostssl`) | app users | scram-sha-256 |
| TCP **with TLS** from `TRUSTED_IP/32` (`hostssl`) | app users | scram-sha-256 |
| TCP without TLS, or from anywhere else | all | reject |

---

## 11. Backups, Migration/Test Server & Logs

### Backups — pgBackRest (physical), 3 encrypted copies
| Setting (.env) | Default | Meaning |
|---|---|---|
| `BACKUP_FULL_INTERVAL_MIN` | 15 | full backup interval (test value) |
| `BACKUP_INCR_INTERVAL_MIN` | 5 | incremental backup interval (test value) |
| `BACKUP_RETENTION_FULL` | 4 | full backups kept (older ones + their incrementals expire) |
| `LOG_ROTATION_MIN` | 1 | new server log file every N minutes |
| `LOG_KEEP_DAYS` | 7 | days to keep already-shipped logs locally |
| `MIRROR_INTERVAL_MIN` | 5 | how often the on-site mirror copies the local repo |
| `MIRROR_KEEP_DAYS` | 7 | days the on-site mirror keeps files after they expire elsewhere |
| `BACKUP_ENC_KEY` | generated | AES-256-CBC passphrase for every repo file (backups **and** WAL) |

Backups run **inside the database container** (`infra/backup-loop.sh`): pgBackRest reads the data files locally, compresses and AES-256-encrypts them there, and writes each backup to two repositories. A mirror container then keeps a third copy:

| Copy | Where | Written by | Survives |
|---|---|---|---|
| 1. `repo2` | `/var/lib/pgbackrest` in `medivault_postgres` (volume `pgbackrest-local`) | pgBackRest, every backup + all WAL | Garage outage; fastest restore |
| 2. `repo1` | Garage bucket `medivault-backups` (S3, over HTTPS) | pgBackRest, every backup + all WAL | loss of the DB container and its volumes |
| 3. on-site mirror | `medivault_backup_mirror` (volume `backup-onsite`) | `infra/backup-mirror.sh`, copies `repo2` every `MIRROR_INTERVAL_MIN` | `repo2` being wiped or corrupted; Garage outage |

All three hold the same ciphertext; none can be read without `BACKUP_ENC_KEY`. The mirror is deliberately weak in privileges: it mounts `repo2` **read-only**, has **no network** and **no keys**, and uses `copy` (not `sync`), so deleting backups in the DB container does not delete its copy. It copies from the local repo rather than from S3 because pulling data back out of a cloud bucket is billed (egress); uploads to S3 are free. `medivault_logship` has no access to the data files, the backup key or the superuser password; it connects as the auditor `aud_smith`.

WAL is archived continuously (`archive_timeout=60`), so restores are point-in-time, not just to the last backup.

```bash
docker exec -u postgres medivault_postgres pgbackrest info               # list backups in repo1 + repo2
docker exec -u postgres medivault_postgres pgbackrest --type=full backup # on-demand backup
docker logs medivault_postgres | grep "\[backup\]"                     # backup history (per repo)
docker logs medivault_backup_mirror                                    # on-site mirror status
```

**Access control:** Garage has no public buckets. S3 user `postgres` (secret = sha256 of `POSTGRES_PASSWORD`) is the only key on `medivault-backups`; S3 user `audit-shipper` is the only key on `medivault-audit` and is held only by `medivault_logship` — the DB container never sees it.

**Restore from the on-site copy alone** (Garage and the DB container both gone). Run from the project folder; it starts a throwaway Postgres that sees only the mirror volume:

```bash
docker run --rm -it --network none -u postgres -v medivault_backup-onsite:/onsite:ro \
  -e PGBACKREST_STANZA=medivault -e PGBACKREST_REPO1_PATH=/onsite/pgbackrest \
  -e PGBACKREST_REPO1_CIPHER_TYPE=aes-256-cbc -e PGBACKREST_REPO1_CIPHER_PASS="<BACKUP_ENC_KEY from .env>" \
  -e PGBACKREST_PG1_PATH=/tmp/restored -e PGBACKREST_LOG_LEVEL_FILE=off \
  --entrypoint sh medivault-postgres:16 -c "pgbackrest restore --archive-mode=off && bash"
```

### Migration / test server
`medivault_test` restores the latest encrypted backup on first start (proving backups actually restore), with archiving off so it never writes to the production repo. Run migrations there first, then on production.

It has **no network port** (`listen_addresses` is empty): pgAdmin and every other container are refused. It still pulls backups from Garage, since that connection goes outward. The only way in is a shell on the container itself (password = `POSTGRES_PASSWORD`, restored from the backup):

```bash
docker exec -it medivault_test psql -U postgres -d medivault

# Refresh the test server to the newest backup
docker compose rm -sfv medivault-test && docker compose up -d medivault-test
```

### Logs
| Log | Implemented by | Where |
|---|---|---|
| Error | `log_min_messages`, `log_min_error_statement` (failed SQL text) | `pglogs` volume → `medivault-audit/logs/` |
| Transaction | WAL, `archive_mode=on` | `medivault-backups` (encrypted) |
| Access | `log_connections` / `log_disconnections` (user, db, client IP) | `pglogs` volume → `medivault-audit/logs/` |
| Audit | pgaudit (read, write, ddl, role) + `AuditLog` hash chain | logs + table, chain anchored in `medivault-audit/anchors/` |

Postgres starts a new log file every `LOG_ROTATION_MIN` minutes (default 1). Each finished file is shipped once, with its SHA-256 in the object name, so a later local edit produces a new object instead of overwriting the original. Local copies already in Garage are deleted after `LOG_KEEP_DAYS` (default 7). A shorter rotation means a smaller window in which a superuser could edit a log before it leaves the server, at the cost of more files.

### Audit-log immutability
- `UPDATE`/`DELETE`/`TRUNCATE` on `AuditLog` fail for everyone, **including the superuser**; `adm_root` has no privilege on it at all.
- Triggers are `ENABLE ALWAYS`, so `SET session_replication_role = replica` does not bypass them.
- Event triggers block `ALTER`/`DROP`/`DISABLE TRIGGER` on the audit objects.
- **Ceiling:** a superuser can still `ALTER EVENT TRIGGER … DISABLE` and rewrite the chain consistently. That is recorded by pgaudit and **detected** by the off-box anchors:

```bash
docker exec medivault_logship verify-audit.sh  # exit 0 = intact, 1 = tampered, 2 = cannot verify
```

Garage has no S3 Object Lock (WORM): off-box copies are protected by key separation, not by storage-level immutability.

---

## 12. TLS (encryption in transit)

| Connection | Protection |
|---|---|
| Browser → pgAdmin | HTTPS, TLS 1.3, certificate for `localhost` / `127.0.0.1`; session cookie `Secure` + `HttpOnly` |
| pgAdmin → Postgres | TLS 1.3, `sslmode=verify-full` against the lab CA (test server: no TCP at all) |
| Any other TCP client → Postgres | TLS required (`hostssl`); plaintext logins are rejected |
| Backups, WAL, logs → Garage | HTTPS (Caddy) + AES-256 encryption of the data itself |
| `docker exec`, backup loop, log shipper | Unix socket, never leaves the container host, no TLS needed |

**Certificates.** `cert-init` runs once and stores everything in the `medivault_certs` volume: a private lab CA (`ca.crt`), a Postgres certificate valid for `medivault-db` and `medivault-test`, and a pgAdmin certificate. Each private key is `0600` and owned only by the service that uses it. The CA private key is deleted right after signing, so this CA can never issue another certificate.

**Trust the lab CA in your browser** (removes the warning). Export it:

```bash
docker cp medivault_postgres:/certs/ca.crt ./medivault-ca.crt
```

Then on Windows, double-click `medivault-ca.crt` → **Install Certificate** → **Current User** → **Place all certificates in: Trusted Root Certification Authorities**. Remove it from the same store when the project is over. Without this step the traffic is still encrypted; the browser just cannot confirm who it is talking to.

**Check a connection is encrypted** (in the pgAdmin query tool):

```sql
SELECT ssl, version, cipher FROM pg_stat_ssl WHERE pid = pg_backend_pid();
-- true | TLSv1.3 | TLS_AES_256_GCM_SHA384
```

**Regenerate certificates** (for example after adding a host name): `docker compose down`, `docker volume rm medivault_certs`, `docker compose up -d`.
