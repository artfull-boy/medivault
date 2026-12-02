<p align="center">
  <img src="docs/readme/banner.svg" width="100%" alt="MediVault. Patient data, locked at every layer. A hardened PostgreSQL 16 database for an outpatient clinic: role-based access, row-level security, encryption and a tamper-evident audit log.">
</p>

<p align="center">
  <b>PostgreSQL 16</b> · RBAC · Row-Level Security · pgcrypto · SHA-256 audit chain · pgBackRest · TLS 1.3
</p>

MediVault is a containerized **PostgreSQL 16** database for an outpatient medical clinic. Every request has to pass six independent layers: group roles, row policies, column encryption, a locked-down network, an append-only hash-chained audit log, and three encrypted backup copies.

<p align="center">
  <img src="docs/readme/layers.svg" width="100%" alt="Six layers. L1 roles: 7 group roles, 12 logins, none holds DELETE. L2 row policies: 18 RLS policies on 6 tables. L3 encryption: diagnosis and notes encrypted with pgcrypto, backups and WAL with AES-256. L4 network: TLS 1.3 minimum, database port never published. L5 audit log: SHA-256 hash chain, append-only, anchored off-box. L6 backups: 3 encrypted copies with point-in-time restore.">
</p>

**Contents**
[Architecture](#architecture) · [1 Quick start](#1-quick-start) · [2 Access model](#2-access-model) · [3 Ports](#3-ports-and-services) · [4 pgAdmin](#4-connecting-pgadmin-to-the-database) · [5 Demo accounts](#5-demo-accounts-and-sample-data) · [6 Superuser](#6-superuser-access-postgres) · [7 RBAC](#7-rbac-design) · [8 Security tests](#8-security-tests) · [9 Repository](#9-repository-structure) · [10 Network](#10-network-architecture) · [11 Backups and logs](#11-backups-migration-and-test-server-logs) · [12 TLS](#12-tls-encryption-in-transit)

## Architecture

<p align="center">
  <img src="docs/readme/architecture.svg" width="100%" alt="Architecture. The browser reaches pgAdmin 4 over HTTPS with TLS 1.3. pgAdmin reaches PostgreSQL 16 over TLS 1.3 with verify-full. Inside the database container, backup-loop runs pgBackRest, encrypts with AES-256 and writes copy 1 to the local repo2. WAL, backups, logs and audit anchors travel through the garage-tls Caddy HTTPS proxy to Garage S3, into the buckets medivault-backups (copy 2) and medivault-audit. A mirror container with no network keeps copy 3. The test server restores the latest backup on first start.">
</p>

| Link | What travels on it | Protection |
|-|-|-|
| Browser → pgAdmin | the web UI | HTTPS, TLS 1.3 (lab CA), `Secure` cookies, bound to `127.0.0.1` only |
| pgAdmin → PostgreSQL | SQL queries and results | TLS 1.3, certificate and host name verified (`verify-full`); plaintext logins rejected |
| PostgreSQL → Garage | WAL (every change) and full or incremental backups | encrypted with AES-256 **inside** the database container, then sent over HTTPS |
| backup-loop → repo2 → mirror | the same encrypted backups, kept locally and copied on-site | the mirror reads repo2 read-only and has no network and no keys |
| Log shipper → Garage | server logs (errors, logins, pgaudit) and audit-chain anchors | HTTPS; a separate bucket and key that the database container never holds |
| Garage → test server | latest backup, decrypted and replayed | the test server has no network port; only `docker exec` reaches it |
| Dotted lines | setup and local access | one-shot init containers, Unix socket (never leaves the host) |

## 1. Quick start

### Prerequisites

* Docker and Docker Compose
* Node.js, for password generation (no `npm install` needed, it uses the built-in `crypto` module)

### Setup and launch

```bash
# 1. Generate all passwords and write them to .env
node scripts/generate-passwords.js

# 2. Open .env and confirm TRUSTED_IP (default: 127.0.0.1 for local dev)
#    Then generate config/pg_hba.conf from the template
bash scripts/setup.sh

# 3. Start the containers
docker compose up -d
```

On first launch PostgreSQL runs every init script in `init-scripts/` in alphabetical order to create the schema, roles, policies, users and sample data.

### Reset the database

> [!IMPORTANT]
> Upgrading from the alpine image (before pgaudit and pgBackRest) **requires** this reset: the image is now Debian based, and the init script `08_audit_immutability.sql` only runs on an empty volume.

If you edit any init script or want a clean slate, wipe the volume and restart:

```bash
docker compose down -v && docker compose up -d
```

## 2. Access model

<p align="center">
  <img src="docs/readme/access.svg" width="100%" alt="Access model. Browser to pgAdmin 4 over HTTPS, TLS 1.3, localhost:5050. pgAdmin to PostgreSQL 16 over TLS 1.3 with verify-full, for app users only. docker exec shell to PostgreSQL over the Unix socket only. Refused: the postgres user over TCP is rejected by pg_hba.conf, and direct clients on port 5432 fail because the port is not published. Published ports: 127.0.0.1:5050 for pgAdmin, none for Postgres.">
</p>

| Path | Who | Allowed |
|-|-|-|
| Browser → pgAdmin web UI | anyone with pgAdmin credentials | ✅ |
| pgAdmin → PostgreSQL | app users (`dr_house`, `nurse_joy`, and so on) | ✅ |
| pgAdmin → PostgreSQL | `postgres` superuser | ❌ blocked by pg_hba.conf |
| Windows pgAdmin, DBeaver or psql → PostgreSQL directly | anyone | ❌ port 5432 not published |
| `docker exec` shell → PostgreSQL | `postgres` superuser | ✅ Unix socket only |

## 3. Ports and services

| Service | Container | Published port | URL |
|-|-|-|-|
| pgAdmin 4 | `medivault_pgadmin` | `127.0.0.1:5050` | https://localhost:5050 |
| PostgreSQL 16 | `medivault_postgres` | **none** | internal only (`medivault-db:5432`) |

The pgAdmin credentials are in `.env` (`PGADMIN_EMAIL`, `PGADMIN_PASSWORD`).

## 4. Connecting pgAdmin to the database

1. Open **https://localhost:5050** and log in with `PGADMIN_EMAIL` and `PGADMIN_PASSWORD` from `.env`.
   The first time, the browser warns about the certificate until you trust the lab CA (see [section 12](#12-tls-encryption-in-transit)).
2. The **MediVault** server (host `medivault-db`) is already listed, from `config/pgadmin-servers.json`. The test server is deliberately not reachable from pgAdmin (see [section 11](#11-backups-migration-and-test-server-logs)).
3. Open it and enter the password for `dr_house` (from `.env`). To log in as someone else, right-click the server, then **Properties**, **Connection**, and change **Username**.

Both entries use `sslmode=verify-full`: pgAdmin refuses to connect unless the server presents a certificate signed by the lab CA **and** issued for that host name. If you add a server by hand, set **SSL mode = verify-full** on the **Parameters** tab and leave **Root certificate** empty (pgAdmin would look for it inside its own storage folder; the container already points libpq at the lab CA through `PGSSLROOTCERT`). Always use the host name, not an IP address.

> [!NOTE]
> The `postgres` superuser is blocked over TCP by pg_hba.conf. Use `docker exec` to reach it (see [section 6](#6-superuser-access-postgres)).

## 5. Demo accounts and sample data

Passwords are generated by `node scripts/generate-passwords.js` and stored in `.env`.

| Username | Role | Scope |
|-|-|-|
| `dr_house` | `role_doctor` | Sees only patients with appointments with him; reads and writes their medical records and prescriptions |
| `dr_wilson` | `role_doctor` | Same scope, different patient set |
| `dr_lefebvre` | `role_doctor` | Cardiology; also sees Alice (cross-doctor demo) |
| `dr_nguyen` | `role_doctor` | Pediatrics; child patients only |
| `dr_rossi` | `role_doctor` | Dermatology |
| `nurse_joy` | `role_nurse` | Read-only on Patient and Appointment; writes `vital_signs` only |
| `recep_pam` | `role_receptionist` | Manages patient contact data and appointments (no delete) |
| `pat_alice` | `role_patient` | Sees only her own rows across all tables |
| `pat_bob` | `role_patient` | Same isolation, different patient |
| `svc_billing` | `role_billing_service` | Completed appointments and billing columns only |
| `aud_smith` | `role_auditor` | Read-only on AuditLog and Invoice; runs integrity checks |
| `adm_root` | `role_admin` | Manages staff accounts and patient contact data |

Row-Level Security decides how many patients each login sees. With the seed data loaded:

<p align="center">
  <img src="docs/readme/rls-scope.svg" width="100%" alt="Patient rows visible per login, out of 20 seeded patients: pat_alice 1, pat_bob 1, dr_nguyen 3, dr_house 5 (Alice, Carol, Erin, Grace, Sami), dr_wilson 5, dr_rossi 5, dr_lefebvre 6, nurse_joy 20, recep_pam 20, svc_billing 20 with 3 columns, adm_root 20 with contact columns, aud_smith has no access to Patient.">
</p>

The seed script `init-scripts/07_seed_data.sh` loads this sample clinic:

<p align="center">
  <img src="docs/readme/seed-data.svg" width="100%" alt="Seed data: 5 doctors, 20 patients, 32 appointments (22 completed, 8 scheduled, 2 cancelled), 22 medical records, 23 prescription lines on 19 records, 22 invoices (11 paid, 10 unpaid, 1 void), 12 login accounts and 124 hash-chained audit log entries.">
</p>

## 6. Superuser access (postgres)

The `postgres` superuser is **only reachable from a shell inside the container**. It has no TCP access, not even from pgAdmin.

```bash
# Open an interactive superuser shell (password: POSTGRES_PASSWORD in .env)
docker exec -it medivault_postgres psql -U postgres -d medivault -W

# One-off commands
docker exec -it medivault_postgres psql -U postgres -d medivault -c "\du"
docker exec -it medivault_postgres psql -U postgres -d medivault -c "\dt"
```

### Password rotation (without rebuilding)

```bash
node scripts/generate-passwords.js
docker exec -i medivault_postgres psql -U postgres medivault < config/set-passwords.sql
```

## 7. RBAC design

Seven `NOLOGIN` group roles hold every privilege; the twelve login accounts only inherit them. The matrix below was read from a database built by the init scripts (`has_table_privilege` and `has_any_column_privilege`). Row limits such as "own row" or "completed only" come from the RLS policies in `05_rls_policies.sql`.

<p align="center">
  <img src="docs/readme/privilege-matrix.svg" width="100%" alt="Privilege matrix of 7 roles by 7 tables, with keys S select, I insert, U update. Filled key: whole table. Outlined key: listed columns only. No role holds DELETE on any table. Full details in the text table below.">
</p>

<details>
<summary><b>The same matrix as text</b></summary>

| Role | Patient | Doctor | Appointment | MedicalRecord | Prescription | Invoice | AuditLog |
|-|-|-|-|-|-|-|-|
| `role_doctor` | SELECT (id, name, dob, phone), own patients | SELECT; UPDATE (name, specialty) own row | SELECT; UPDATE (status), own | SELECT, INSERT, UPDATE, own | SELECT, INSERT, UPDATE, own | none | none |
| `role_nurse` | SELECT | SELECT | SELECT | SELECT (record_id, appointment_id, vital_signs, created_at); INSERT and UPDATE vital_signs | SELECT | none | none |
| `role_receptionist` | SELECT, INSERT, UPDATE contact columns | SELECT (staff_id, name, specialty) | SELECT, INSERT, UPDATE | none | none | SELECT | none |
| `role_patient` | SELECT; UPDATE (phone, email, billing_address); own row only | SELECT (staff_id, name, specialty) | SELECT, INSERT, own | SELECT, own | SELECT, own | SELECT, own | none |
| `role_billing_service` | SELECT (patient_id, name, billing_address) | none | SELECT, completed only (RLS) | none | none | SELECT, INSERT, UPDATE | none |
| `role_auditor` | none | none | none | none | none | SELECT | SELECT + `verify_audit_log_integrity()` |
| `role_admin` | SELECT (patient_id, name, phone, email, billing_address); UPDATE contact columns | SELECT, INSERT, UPDATE | SELECT | none | none | none | none |

</details>

### Key hardening decisions

* **`role_doctor`**: the column-level SELECT on Patient excludes `billing_address` and `email`.
* **`role_receptionist`**: DELETE was removed from Appointment; a cancellation is an UPDATE to `status = 'cancelled'`.
* **`role_admin`**: `CREATEROLE` was removed; creating roles is a superuser-only operation through `docker exec`.
* **No DELETE anywhere**: no group role holds DELETE on any table.
* All roles are `NOLOGIN` group roles; the individual login accounts are assigned to them in `06_create_users.sh`.

## 8. Security tests

<p align="center">
  <img src="docs/readme/tests.svg" width="100%" alt="Test results on the seed data. T1 pat_alice sees 1 row. T2 dr_house sees 5 patients: Alice, Carol, Erin, Grace, Sami; Bob is hidden. T3 svc_billing is denied SELECT * on Patient and sees 22 completed appointments. T4 the diagnosis decrypts only with the right key. T5 the audit chain verifies over 124 seeded entries. As the postgres superuser, DELETE, TRUNCATE, UPDATE in replica mode, DISABLE TRIGGER and DROP of the verify function are all refused.">
</p>

### Test 1: patient row isolation (RLS)

Connect in pgAdmin as `pat_alice` and run:

```sql
SELECT patient_id, name, email FROM Patient;
```

Expected: **1 row** (Alice only). Bob's record is hidden by `patient_self_policy`.

### Test 2: doctor patient scope (RLS)

Connect as `dr_house`:

```sql
SELECT patient_id, name FROM Patient;
```

Expected: **5 rows**, the patients with an appointment with Dr. House: Alice Martin, Carol Weber, Erin O'Connor, Grace Pereira and Sami Haddad. Bob Schmit, a patient of Dr. Wilson and Dr. Rossi, is invisible.

### Test 3: billing service column and row restriction

Connect as `svc_billing` and run the three queries one by one:

```sql
SELECT patient_id, name, billing_address FROM Patient;

SELECT * FROM Appointment;

SELECT * FROM Patient;
```

Expected: the first query is allowed (limited columns). The second returns only completed appointments (RLS): 22 rows with the seed data. The third fails with `ERROR: permission denied for table patient`.

### Test 4: column-level encryption (pgcrypto)

Connect as `dr_house`. The first query shows the raw ciphertext (BYTEA); the second decrypts it. Replace `<MEDIVAULT_ENC_KEY>` with the value from `.env`:

```sql
SELECT record_id, diagnosis, vital_signs FROM MedicalRecord;

SELECT record_id,
       pgp_sym_decrypt(diagnosis, '<MEDIVAULT_ENC_KEY>') AS diagnosis,
       vital_signs
FROM MedicalRecord;
```

> [!NOTE]
> The seed data (`07_seed_data.sh`) is encrypted with `MEDIVAULT_ENC_KEY` from `.env`, the same key the application must use. A wrong key fails with `ERROR: Wrong key or corrupt data`.

### Test 5: tamper-evident audit log

Connect as `aud_smith`. The first query inspects the hash chain; the second verifies it:

```sql
SELECT log_id, db_user, action, object_name,
       left(prev_hash, 12) AS prev,
       left(curr_hash, 12) AS curr
FROM AuditLog;

SELECT * FROM verify_audit_log_integrity();
```

Expected: `is_valid = true | All audit log entries verified intact.`

## 9. Repository structure

```
medivault/
├── docker-compose.yml              # All services; the Postgres port is NOT published
├── .env.example                    # Placeholder template (committed)
├── .env                            # Real generated secrets — git-ignored, written by generate-passwords.js
├── .gitignore
├── README.md
├── docs/readme/                    # SVG figures used in this README
├── docs/brand/                     # MediVault logo: mark, wordmark lockup and app icon (SVG, PNG)
├── config/
│   ├── postgresql.conf             # Logging, pgaudit, WAL archiving (main + test server)
│   ├── pgadmin-servers.json        # Pre-registered pgAdmin servers (TLS verify-full)
│   ├── pg_hba.conf.template        # Auth rules template (TRUSTED_IP substituted by setup.sh)
│   ├── pg_hba.conf                 # Generated, do not commit (in .gitignore)
│   └── set-passwords.sql           # Generated password rotation script (in .gitignore)
├── init-scripts/                   # Run in alphabetical order on first container start
│   ├── 01_extensions.sql           # Enables pgcrypto and pgaudit
│   ├── 02_schema.sql               # 7 core tables
│   ├── 03_audit_chain.sql          # SHA-256 hash-chain trigger + auditor verify function
│   ├── 04_roles_and_rbac.sql       # 7 group roles + table and column GRANTs
│   ├── 05_rls_policies.sql         # 18 Row-Level Security policies
│   ├── 06_create_users.sh          # Creates the 12 login users from PW_* env vars
│   ├── 06_seed_data.sql            # Placeholder (data moved to 07_seed_data.sh)
│   ├── 07_seed_data.sh             # Inserts sample data; encrypts with MEDIVAULT_ENC_KEY
│   └── 08_audit_immutability.sql   # Append-only AuditLog, ENABLE ALWAYS triggers, DDL guard
├── infra/
│   ├── postgres.Dockerfile         # postgres:16 + pgaudit + pgBackRest
│   ├── db-entrypoint.sh            # Starts backup-loop.sh inside the DB container
│   ├── backup-loop.sh              # Full and incr backups to repo1 (Garage) + repo2 (local), encrypted on the DB server
│   ├── backup-mirror.sh            # On-site mirror of repo2 (read-only source, no network)
│   ├── log-shipper.sh              # Ships and prunes logs, saves audit anchors
│   ├── verify-audit.sh             # In-DB chain check + off-box anchor check
│   ├── test-entrypoint.sh          # Test server: restore latest backup, then start
│   ├── cert-init.sh                # Lab CA + TLS certs for Postgres and pgAdmin
│   ├── garage-init.sh              # Buckets + access keys
│   └── garage.toml, Caddyfile      # Garage S3 + TLS proxy
└── scripts/
    ├── generate-passwords.js       # Generates all passwords, writes .env + config/set-passwords.sql
    ├── setup.sh                    # Substitutes TRUSTED_IP into config/pg_hba.conf
    └── analyze_baseline.sh         # Inspects default PostgreSQL security settings
```

## 10. Network architecture

All networked containers share an isolated Docker bridge network (`medivault-net`, subnet `172.28.0.0/24`) with fixed IPs:

| Container | IP |
|-|-|
| `medivault_postgres` | `172.28.0.2` |
| `medivault_pgadmin` | `172.28.0.3` |
| `medivault_garage` (S3 API) | `172.28.0.10` |
| `medivault_garage_tls` (HTTPS → Garage) | `172.28.0.11` |
| `medivault_garage_init` (one-shot bucket and key setup) | `172.28.0.12` |
| `medivault_logship` (log shipper) | `172.28.0.13` |
| `medivault_test` (migration and test) | `172.28.0.14` |

`medivault_backup_mirror` and `medivault_cert_init` run with no network at all (`network_mode: none`).

pg_hba.conf rules (see `config/pg_hba.conf.template`):

| Rule | Match | Method |
|-|-|-|
| Local Unix socket | all users | scram-sha-256 |
| TCP from any IP | `postgres` user | reject |
| TCP **with TLS** from `172.28.0.3/32` (`hostssl`) | app users | scram-sha-256 |
| TCP **with TLS** from `TRUSTED_IP/32` (`hostssl`) | app users | scram-sha-256 |
| TCP without TLS, or from anywhere else | all | reject |

## 11. Backups, migration and test server, logs

<p align="center">
  <img src="docs/readme/backups.svg" width="100%" alt="Backups. Inside the database container, pgBackRest encrypts with AES-256 and writes copy 1 to the local repo2 and copy 2 to the Garage bucket medivault-backups over HTTPS. The on-site mirror, with no network and no keys, makes copy 3 from repo2, read-only. Defaults: full backup every 15 minutes, incremental every 5 minutes, archive_timeout 60 seconds, 4 full backups kept, mirror retention 7 days.">
</p>

### Backups: pgBackRest (physical), 3 encrypted copies

| Setting (.env) | Default | Meaning |
|-|-|-|
| `BACKUP_FULL_INTERVAL_MIN` | 15 | full backup interval (test value) |
| `BACKUP_INCR_INTERVAL_MIN` | 5 | incremental backup interval (test value) |
| `BACKUP_RETENTION_FULL` | 4 | full backups kept (older ones and their incrementals expire) |
| `LOG_ROTATION_MIN` | 1 | new server log file every N minutes |
| `LOG_KEEP_DAYS` | 7 | days to keep already-shipped logs locally |
| `MIRROR_INTERVAL_MIN` | 5 | how often the on-site mirror copies the local repo |
| `MIRROR_KEEP_DAYS` | 7 | days the on-site mirror keeps files after they expire elsewhere |
| `BACKUP_ENC_KEY` | generated | AES-256-CBC passphrase for every repo file (backups **and** WAL) |

Backups run **inside the database container** (`infra/backup-loop.sh`): pgBackRest reads the data files locally, compresses and AES-256-encrypts them there, and writes each backup to two repositories. A mirror container then keeps a third copy:

| Copy | Where | Written by | Survives |
|-|-|-|-|
| 1. `repo2` | `/var/lib/pgbackrest` in `medivault_postgres` (volume `pgbackrest-local`) | pgBackRest, every backup and all WAL | a Garage outage; fastest restore |
| 2. `repo1` | Garage bucket `medivault-backups` (S3, over HTTPS) | pgBackRest, every backup and all WAL | loss of the DB container and its volumes |
| 3. on-site mirror | `medivault_backup_mirror` (volume `backup-onsite`) | `infra/backup-mirror.sh`, copies `repo2` every `MIRROR_INTERVAL_MIN` | `repo2` being wiped or corrupted; a Garage outage |

All three hold the same ciphertext, and none can be read without `BACKUP_ENC_KEY`. The mirror is deliberately weak in privileges: it mounts `repo2` **read-only**, has **no network** and **no keys**, and uses `copy` (not `sync`), so deleting backups in the DB container does not delete its copy. It copies from the local repo rather than from S3 because pulling data back out of a cloud bucket is billed (egress), while uploads to S3 are free. `medivault_logship` has no access to the data files, the backup key or the superuser password; it connects as the auditor `aud_smith`.

WAL is archived continuously (`archive_timeout=60`), so restores are point-in-time, not just to the last backup.

```bash
# List backups in repo1 and repo2
docker exec -u postgres medivault_postgres pgbackrest info

# On-demand full backup
docker exec -u postgres medivault_postgres pgbackrest --type=full backup

# Backup history (per repo) and on-site mirror status
docker logs medivault_postgres | grep "\[backup\]"
docker logs medivault_backup_mirror
```

**Access control.** Garage has no public buckets. The S3 user `postgres` (secret = SHA-256 of `POSTGRES_PASSWORD`) is the only key on `medivault-backups`. The S3 user `audit-shipper` is the only key on `medivault-audit`, and only `medivault_logship` holds it: the DB container never sees it.

**Restore from the on-site copy alone** (Garage and the DB container both gone). Run this from the project folder; it starts a throwaway Postgres that sees only the mirror volume:

```bash
docker run --rm -it --network none -u postgres -v medivault_backup-onsite:/onsite:ro \
  -e PGBACKREST_STANZA=medivault -e PGBACKREST_REPO1_PATH=/onsite/pgbackrest \
  -e PGBACKREST_REPO1_CIPHER_TYPE=aes-256-cbc -e PGBACKREST_REPO1_CIPHER_PASS="<BACKUP_ENC_KEY from .env>" \
  -e PGBACKREST_PG1_PATH=/tmp/restored -e PGBACKREST_LOG_LEVEL_FILE=off \
  --entrypoint sh medivault-postgres:16 -c "pgbackrest restore --archive-mode=off && bash"
```

### Migration and test server

`medivault_test` restores the latest encrypted backup on first start, which proves that backups actually restore. Archiving is off there, so it never writes to the production repo. Run migrations on the test server first, then on production.

It has **no network port** (`listen_addresses` is empty), so pgAdmin and every other container are refused. It still pulls backups from Garage, since that connection goes outward. The only way in is a shell on the container itself (password = `POSTGRES_PASSWORD`, restored from the backup):

```bash
docker exec -it medivault_test psql -U postgres -d medivault

# Refresh the test server to the newest backup
docker compose rm -sfv medivault-test && docker compose up -d medivault-test
```

### Logs

| Log | Implemented by | Where |
|-|-|-|
| Error | `log_min_messages`, `log_min_error_statement` (failed SQL text) | `pglogs` volume → `medivault-audit/logs/` |
| Transaction | WAL, `archive_mode=on` | `medivault-backups` (encrypted) |
| Access | `log_connections` and `log_disconnections` (user, db, client IP) | `pglogs` volume → `medivault-audit/logs/` |
| Audit | pgaudit (read, write, ddl, role) + `AuditLog` hash chain | logs + table, chain anchored in `medivault-audit/anchors/` |

Postgres starts a new log file every `LOG_ROTATION_MIN` minutes (default 1). Each finished file is shipped once, with its SHA-256 in the object name, so a later local edit produces a new object instead of overwriting the original. Local copies already in Garage are deleted after `LOG_KEEP_DAYS` (default 7). A shorter rotation means a smaller window in which a superuser could edit a log before it leaves the server, at the cost of more files.

### Audit-log immutability

* `UPDATE`, `DELETE` and `TRUNCATE` on `AuditLog` fail for everyone, **including the superuser**; `adm_root` has no privilege on it at all.
* The triggers are `ENABLE ALWAYS`, so `SET session_replication_role = replica` does not bypass them.
* Event triggers block `ALTER`, `DROP` and `DISABLE TRIGGER` on the audit objects.
* **Ceiling:** a superuser can still run `ALTER EVENT TRIGGER … DISABLE` and rewrite the chain consistently. That is recorded by pgaudit and **detected** by the off-box anchors:

```bash
docker exec medivault_logship verify-audit.sh
```

Exit code 0 means intact, 1 means tampered, 2 means the check could not run.

Garage has no S3 Object Lock (WORM): the off-box copies are protected by key separation, not by storage-level immutability.

## 12. TLS (encryption in transit)

| Connection | Protection |
|-|-|
| Browser → pgAdmin | HTTPS, TLS 1.3, certificate for `localhost` and `127.0.0.1`; session cookie `Secure` + `HttpOnly` |
| pgAdmin → Postgres | TLS 1.3, `sslmode=verify-full` against the lab CA (test server: no TCP at all) |
| Any other TCP client → Postgres | TLS required (`hostssl`); plaintext logins are rejected |
| Backups, WAL, logs → Garage | HTTPS (Caddy) + AES-256 encryption of the data itself |
| `docker exec`, backup loop, log shipper | Unix socket, never leaves the container host, no TLS needed |

**Certificates.** `cert-init` runs once and stores everything in the `medivault_certs` volume: a private lab CA (`ca.crt`), a Postgres certificate valid for `medivault-db` and `medivault-test`, and a pgAdmin certificate. Each private key is `0600` and owned only by the service that uses it. The CA private key is deleted right after signing, so this CA can never issue another certificate.

**Trust the lab CA in your browser** (removes the warning). Export it:

```bash
docker cp medivault_postgres:/certs/ca.crt ./medivault-ca.crt
```

Then on Windows, double-click `medivault-ca.crt`, choose **Install Certificate**, **Current User**, and **Place all certificates in: Trusted Root Certification Authorities**. Remove it from the same store when the project is over. Without this step the traffic is still encrypted; the browser just cannot confirm who it is talking to.

**Check that a connection is encrypted** (in the pgAdmin query tool):

```sql
SELECT ssl, version, cipher FROM pg_stat_ssl WHERE pid = pg_backend_pid();
```

Expected: `true | TLSv1.3 | TLS_AES_256_GCM_SHA384`.

**Regenerate certificates** (for example after adding a host name): `docker compose down`, `docker volume rm medivault_certs`, `docker compose up -d`.
