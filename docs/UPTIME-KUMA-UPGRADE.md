# Upgrading Kuma across a major version

Going from 1.x to 2.x (`versions.uptime_kuma` in `vars/stacks/utility/base.yml`) is a one-way
database migration. Kuma stays on SQLite (`UPTIME_KUMA_DB_TYPE` is not set). On first start, 2.x
rewrites `kuma.db` and copies old heartbeats into the new `stat_*` tables. While it does that, the
UI is down. On a large database that can take minutes or longer.

"The PR" below is the pull request that moved the pin to 2.5.13 (already merged; nothing is
deployed until you run step 6). "The PR's guard" is the check in the deploy's monitor sync
(`roles/dynamic-stack/tasks/uptime_kuma.yml`) that skips itself while Kuma is starting or
migrating, and prints "Kuma is migrating/starting ... re-run the deploy after it finishes".
Take a fresh backup before you start (see [BACKUP.md](BACKUP.md)).

## 4. Owner steps, in order
*Pick a quiet window of about 1.5 h. Kuma alerts are off from step 4 until step 8.*

1. **Merge the PR, but don't deploy yet.**
2. **Measure** (on the server, read-only):
   `sudo du -h /opt/utility-stack/data/uptime_kuma/kuma.db` and `df -h /opt/utility-stack`. Free space must be ≥ 3 × the database size.
   `sudo sqlite3 -readonly /opt/utility-stack/data/uptime_kuma/kuma.db "select count(*) from heartbeat;"`. Rough guide: ~1 min per 1 million rows on a normal disk. Over ~20 million, consider lowering *Settings → Monitor History* first, wait for its cleanup, then repeat.
   Also note your notification types (*Settings → Notifications*) and any TCP-with-TLS monitors, to re-check afterwards.
3. **Make sure no backup runs during the window**: `make backup-status TARGET=<host>`. The daily backup runs at 02:00.
4. **Stop Kuma and take a stopped copy:**
   `sudo docker stop -t 60 uptime_kuma`
   `sudo cp -a /opt/utility-stack/data/uptime_kuma /opt/utility-stack/data/uptime_kuma.pre-2x`
   (Use a folder name outside the archive excludes. It sits next to the live folder, so the next nightly backup also picks it up.)
5. **Confirm the copy is good:**
   `sudo sqlite3 -readonly /opt/utility-stack/data/uptime_kuma.pre-2x/kuma.db "PRAGMA integrity_check; select count(*) from monitor;"`. You should see `ok` and your monitor count.
   `sudo du -sh /opt/utility-stack/data/uptime_kuma /opt/utility-stack/data/uptime_kuma.pre-2x`. The two sizes should be about the same.
6. **Deploy**: `make deploy STACK=utility ENV=production TARGET=<host>`. Compose pulls 2.5.13 and starts Kuma, which begins the migration. Only Kuma's container is recreated. The PR's guard makes the monitor-sync step skip itself.
   The deploy's container health check only needs Kuma to be *running* here, not healthy (`health_check_running_only` in `vars/stacks/utility/base.yml`), so a long migration doesn't fail the deploy; it prints a line like `uptime_kuma: running (starting), only has to be running` instead. If Kuma exits or keeps restarting, the deploy still fails: go to section 5.
7. **Watch the migration, and don't touch anything until it finishes.** Don't redeploy, don't reboot and don't run `make restart`.
   `sudo docker logs -f uptime_kuma` (or `make logs STACK=utility SERVICE=uptime_kuma TAIL=30 TARGET=<host>` repeatedly), or open the Kuma URL in a browser to see the progress page.
   Expected log lines, in order: `kuma.db is found, generate db-config.json` → `Database Type: sqlite` → `Migrating Aggregate Table` → many `[DON'T STOP] Migrating monitor … NN%` → `Clearing non-important heartbeats` → `Aggregate Table Migration Completed` → `Listening on 3001`.
   **Failure signs:** `Database migration failed`, `Aggregate table migration is already in progress`, or the container restarting (`docker ps` shows "Restarting"/a recent "Up" time). If you see any of these, go to section 5.
8. **Confirm it works:**
   - `sudo docker ps --filter name=uptime_kuma` shows `(healthy)`.
   - Log in. All monitors are present and green, and the history graphs show the old data (now from the summary tables).
   - *Settings → About* shows 2.5.13.
   - For each notification (Gotify etc.): *Edit → Test*, and confirm the message arrives.
   - Pause one harmless monitor and resume it, and confirm you get the down/up notifications.
   - Re-check any TCP-with-TLS monitors and any custom email template.
9. **Run the deploy once more.** The monitor sync now runs for real and should report no changes, or fix URLs as usual.
10. **Keep `uptime_kuma.pre-2x` for about 2 weeks**, then delete it.

## 5. Rollback to 1.23.17 with the pre-upgrade data
Use this if the migration fails or 2.x misbehaves. Anything recorded on 2.x after the upgrade is lost.
1. `sudo docker stop -t 60 uptime_kuma`. If it is crash-looping, use `sudo docker rm -f uptime_kuma`.
2. Put the old data back. Move rather than merge, so no 2.x files (`db-config.json`, `kuma.db-wal`, `kuma.db-shm`) stay behind:
   `sudo mv /opt/utility-stack/data/uptime_kuma /opt/utility-stack/data/uptime_kuma.failed-2x`
   `sudo cp -a /opt/utility-stack/data/uptime_kuma.pre-2x /opt/utility-stack/data/uptime_kuma`
3. Put the pin back to `"1.23.17"`. Fastest: revert the version line locally (no PR needed to run it), then run `make deploy STACK=utility ENV=production TARGET=<host>`. Compose recreates the container on 1.23.17. **Don't use `docker start`**: the existing container is the 2.x image.
4. Check: the logs show 1.23.17 starting, the container is `(healthy)`, monitors are present, and a notification test arrives.
5. Then open a revert PR so the repo matches the server, and keep `uptime_kuma.failed-2x` for diagnosis.
- **If the stopped copy is missing**, fall back to the newest nightly archive. Before running `make restore STACK=utility SERVICE=uptime_kuma DATE=<yyyymmdd> TARGET=<host>`, first **delete** `kuma.db-wal`, `kuma.db-shm` and `db-config.json` in the live folder and set the pin back to 1.23.17. Afterwards, run `make deploy` (not just the restore's `docker start`), so the container is 1.23.17. This loses up to a day of history.
- **Retrying** after a failed run: start from the restored 1.x data and repeat section 4 from step 4. Never start 2.x on a database left marked "migrating".
