# Backups

## How it works

`make backup-setup TARGET=home` installs `/usr/local/bin/quadraplex-backup` and `backup-daily.timer`
(02:00 every day). The host needs neither Ansible nor this repo. Each run:

1. **Archives each stack.** It writes one `<stack>_<timestamp>.tar.gz` per stack (`/opt/proxy`,
   `/opt/dns-stack`, `/opt/media-stack`, `/opt/utility-stack`) to `/mnt/media/backups/<stack>/`.
2. **Copies databases safely.** It finds every SQLite database in a stack automatically and copies it
   with `sqlite3 .backup`, which is safe while the app is running, then integrity-checks the copy.
   Files sqlite3 can't open (BoltDB, for example) are copied as-is. Any running Postgres container is
   dumped first with `pg_dumpall` (MariaDB with `mariadb-dump`) to `/mnt/media/backups/postgres/`;
   when a Postgres dump works, its raw data folder (for example `data/sparkyfitness/postgresql`)
   is left out of the stack archive, because files copied from a running database can't be
   trusted. If the dump fails, the raw folder is kept and the run alerts.
3. **Skips caches.** Caches, logs, artwork/metadata and Prometheus/Loki history are left out (see
   `backup_excludes` in `roles/backup/defaults/main.yml`).
   If a file disappears while it is being copied (an app deleting a temp file, rsync code 24), the
   run logs a warning and keeps the archive; any other copy error fails the stack.
4. **Applies local retention.** Local archives older than `backup_retention_local` (14) days are deleted.
5. **Copies to S3.** Archives are copied, not mirrored, to `s3backup:quadraplex-t-3000-home-media-backup/<host>/`, and
   S3 keeps them for `backup_retention_remote` (3) days.

New services need no backup config: anything under a stack directory is included.

Failures (including S3) make the systemd unit fail. Check them with `make backup-status` /
`make backup-logs`. Failures also go to Gotify once `vault_gotify_alerts_token` (a Gotify
application token) is in the vault; see `gotify_alerts_*` in `inventory/group_vars/all/vars.yml`.
A run that crashes or is killed by the timeout alerts too. `make backup-alert-test TARGET=home`
proves alerts arrive.

## Checking the off-site copy

`make verify TARGET=home` checks that the newest archive of every stack is in S3, is fresh, and
has a sensible size. `make test-restore TARGET=home` restores Vaultwarden from S3 into a temp
dir and compares checksums without touching live data. Details, and how to rotate the B2 key,
are in [BACKUP-RUNBOOK.md](BACKUP-RUNBOOK.md).

## S3

Credentials live in `inventory/group_vars/all/vault.yml`:

```yaml
vault_backup_s3_access_key: "..."   # Backblaze: the keyID
vault_backup_s3_secret_key: "..."   # Backblaze: the applicationKey
vault_backup_s3_endpoint: "s3.us-west-002.backblazeb2.com"
```

After changing them, run `make backup-setup TARGET=home`, then `make s3-test TARGET=home`. Full key
rotation steps: [BACKUP-RUNBOOK.md](BACKUP-RUNBOOK.md#rotate-the-b2-key).

## Restore

```bash
make restore-list STACK=media TARGET=home                        # list archives
make restore-dry-run STACK=media SERVICE=mylar TARGET=home      # preview
make restore STACK=media SERVICE=mylar TARGET=home               # newest archive
make restore STACK=media SERVICE=mylar DATE=20261011 TARGET=home
make restore STACK=media TARGET=home                             # whole stack
make restore STACK=media FROM_S3=true TARGET=home                # fetch the newest archive from S3
make restore STACK=media DATE=20261011 FROM_S3=true TARGET=home  # fetch that date's archive from S3
```

With `FROM_S3=true`, only the one archive being restored is downloaded.

With `SERVICE`, only `configs/<service>` and `data/<service>` are restored, with that container
stopped. Without it, the whole stack is stopped (`<stack>-stack.service`), restored and restarted.

Manual restore without Ansible: stop the container or stack, then
`tar -xzf <archive> -C /opt/<stack dir> ./configs/<service>`.

### Postgres

Stack archives don't hold Postgres data folders (today SparkyFitness's, Immich's and BookOrbit's), so restoring a
stack does **not** bring its database back:

- On a new box, the database container starts with an empty data folder.
- On the same box, the live data folder is left as it is (tar only overwrites what's in the
  archive), so the database is **not** rolled back to the archive date.

To get the database back as it was at backup time, load the dump. This replaces the current
database. The app must not be running while you do, or it fills the empty database first and the
load fails half-way with "already exists" errors. For SparkyFitness, run from `/opt/utility-stack`:

```bash
# 1. Only the database runs: stop the app, start the DB if it isn't up.
docker compose stop sparkyfitness-server sparkyfitness-frontend
docker compose up -d --no-deps sparkyfitness-db

# 2. Drop the database (the dump creates it again). Needed if the app ever ran against it.
docker exec sparkyfitness-db dropdb -U sparky --maintenance-db=postgres --if-exists sparkyfitness_db

# 3. Load the dump. "role ... already exists" errors at the top are expected.
gunzip -c /mnt/media/backups/postgres/sparkyfitness-db_<timestamp>.sql.gz \
  | docker exec -i sparkyfitness-db psql -v ON_ERROR_STOP=0 -U sparky -d postgres

# 4. Start the app again.
docker compose up -d sparkyfitness-server sparkyfitness-frontend
```

`make restore ... SERVICE=sparkyfitness` doesn't work for SparkyFitness (its containers are named
`sparkyfitness-db/-server/-frontend`); restore its files with the manual `tar` command above
instead.

#### Immich

Immich is **not** the same as SparkyFitness. Its schema uses the vector-search extension, and the
dump resets `search_path` in a way that makes those parts fail to load. With `ON_ERROR_STOP=0` the
load carries on anyway and leaves a half-restored database. Immich's own guide fixes this with a
`sed` on the dump, so do the same. The dump is the only copy of Immich's database (its raw data
folder isn't in the media archive), so follow these steps exactly. From `/opt/media-stack`:

```bash
# 1. Only the database runs: stop the server and machine learning, start the DB if it isn't up.
docker compose stop immich_server immich_machine_learning
docker compose up -d --no-deps immich_postgres

# 2. Drop the database (the dump creates it again).
docker exec immich_postgres dropdb -U immich --maintenance-db=postgres --if-exists immich

# 3. Load the dump through Immich's search_path fix. "role ... already exists" errors at the top
#    are expected.
gunzip -c /mnt/media/backups/postgres/immich_postgres_<timestamp>.sql.gz \
  | sed "s/SELECT pg_catalog.set_config('search_path', '', false);/SELECT pg_catalog.set_config('search_path', 'public, pg_catalog', true);/g" \
  | docker exec -i immich_postgres psql -v ON_ERROR_STOP=0 -U immich -d postgres

# 4. Start Immich again.
docker compose up -d immich_server immich_machine_learning
```

Immich recommends loading into a fresh, empty data folder rather than dropping the database. To do
that, stop `immich_postgres` too, move `data/immich/postgres` aside (keep it until the restore
works), start only `immich_postgres` so it creates an empty folder, then skip step 2. On an empty
folder the container creates the `immich` database itself, so step 3 also prints `database "immich"
already exists`. That's harmless: the load carries on into that empty database. The DB user
and database are both `immich` (`services.immich.db` in `vars/stacks/media/base.yml`). Upstream
guide: <https://docs.immich.app/administration/backup-and-restore/>.

### MariaDB

MariaDB (today only Grimmory's `grimmory-db`) is dumped too, to the same `postgres/` folder, but its
raw data folder is still kept in the stack archive as well. To load a MariaDB dump instead, stop the
app, then:

```bash
gunzip -c /mnt/media/backups/postgres/grimmory-db_<timestamp>.sql.gz \
  | docker exec -i grimmory-db sh -c 'MYSQL_PWD="$MARIADB_ROOT_PASSWORD" mariadb -uroot'
```
