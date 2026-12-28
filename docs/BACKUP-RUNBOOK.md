# Backup runbook

Short procedures for the off-site (Backblaze B2) backups. How backups work is in
[BACKUP.md](BACKUP.md). Every command runs from a clone with the vault password, against
the `home` host.

## Rotate the B2 key

1. **Find the bucket's endpoint.** In the B2 web UI, open **Buckets** and copy the
   `quadraplex-t-3000-home-media-backup` endpoint, for example `s3.us-west-002.backblazeb2.com`.
2. **Create the new key.** Go to **Application Keys > Add a New Application Key**:
   - Allow access to bucket: `quadraplex-t-3000-home-media-backup` only.
   - Type of access: **Read and Write**.
   - Copy the `keyID` and `applicationKey` straight away. B2 shows the secret only once.
3. **Put it in the vault:**

   ```bash
   make vault-edit FILE=inventory/group_vars/all/vault.yml
   ```

   ```yaml
   vault_backup_s3_access_key: "<keyID>"
   vault_backup_s3_secret_key: "<applicationKey>"
   vault_backup_s3_endpoint: "s3.<region>.backblazeb2.com"   # host only, no https://
   ```

   The key and the endpoint must belong to the same B2 region. A key used against another
   region's endpoint fails with `InvalidAccessKeyId`. The signing region comes from the
   endpoint automatically.
4. **Commit it.** `make vault-status` must show the file as `encrypted`, and the pre-commit
   hook refuses plaintext anyway.
5. **Deploy and test it:**

   ```bash
   make backup-setup TARGET=home   # re-renders rclone.conf and the script
   make s3-test TARGET=home        # lists the bucket; any error here is the key/endpoint
   make backup TARGET=home         # full run now, incl. the off-site copy
   make verify TARGET=home
   ```

6. **Delete the old key** in B2, but only after `verify` passes.

| Error | Usual cause |
|---|---|
| `InvalidAccessKeyId` | Wrong or deleted keyID, or an endpoint from a different region than the key |
| `SignatureDoesNotMatch` | Wrong applicationKey |
| `AccessDenied` | The key isn't scoped to `quadraplex-t-3000-home-media-backup`, or it is read-only |

## Verify off-site backups

```bash
make verify TARGET=home              # newest archive must be under 24h old
make verify TARGET=home MAX_AGE=30   # allow more slack, e.g. checking just before 02:00
```

This is read-only. For every stack, and every running Postgres container, it checks that the
newest archive in B2:

- exists;
- is younger than `MAX_AGE` hours (default `backup_verify_max_age_hours`, 24). The age comes
  from the timestamp in the file name;
- is at least `backup_verify_min_bytes`;
- is the same size as the local copy, if that copy is still kept;
- is at least `backup_verify_min_ratio_percent` (50%) of the size of the archive before it.

It ends with `VERIFY OK`, or with `VERIFY FAILED: <what>`, and then `make` fails. A
`cannot list off-site archives` line followed by an rclone error means credentials or the
network. Use the key rotation table above.

## Test a restore

```bash
make test-restore TARGET=home                                  # Vaultwarden (utility stack)
make test-restore TARGET=home STACK=media SERVICE=sonarr
make test-restore TARGET=home STACK=proxy SERVICE=all          # whole stack
```

The test never writes to live data:

1. It downloads the newest archive of the stack from B2 into a temp dir under
   `/mnt/media/backups/.staging/`. That folder is skipped by the off-site copy and by
   retention, and the test deletes it when it finishes, pass or fail. The whole stack archive
   is downloaded, so you need that much free space on the media disk.
2. It compares the archive's sha256 with the local copy of the same archive, which proves
   B2 holds identical bytes, and checks the archive is readable.
3. It extracts only `configs/<service>` and `data/<service>`.
4. It checks every restored file:
   - **SQLite databases** must pass `PRAGMA integrity_check`. They are `.backup` copies, so
     their bytes differ from the live files by design.
   - **Files unchanged since the backup** (same size and mtime as the live file) must have
     the same sha256 as live. Live files are only read.
   - **Files changed or removed since the backup** are counted but not compared.

It ends with `TEST-RESTORE OK`, or with `TEST-RESTORE FAILED`, and then `make` fails. If the
archive has already aged out of the 14-day local copy, step 2 is skipped and the output
says so.

For a real restore, use `make restore ... FROM_S3=true`. See [BACKUP.md](BACKUP.md#restore).

## Failure alerts

A scheduled run sends a Gotify alert ("Backup failed on <host>") when:

- any step fails: a stack archive, a Postgres dump, or the off-site copy;
- the script exits non-zero for any other reason, such as a crash or being killed by the
  unit's 4-hour timeout.

Alerts need `vault_gotify_alerts_token` in the vault. Without it, the script logs
`gotify alerts are off` instead.

To prove alerts work end to end:

```bash
make backup-alert-test TARGET=home
```

This takes the normal failure path without backing up or changing anything. It logs
`FAILED: alert test ...`, sends the alert and exits 1, so `make` reports a failure. That is
expected. Check that the notification arrived in Gotify.
