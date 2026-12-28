# Upgrading Kuma across a major version

Going from 1.x to 2.x (`versions.uptime_kuma` in `vars/stacks/utility/base.yml`) is a one-way
database migration. Kuma stays on SQLite (`UPTIME_KUMA_DB_TYPE` is not set). On first start, 2.x
rewrites `kuma.db` and copies old heartbeats into the new `stat_*` tables. While it does that, the
UI is down. On a large database that can take minutes or longer.

Follow the owner steps in the PHI-6 upgrade plan. In short:

1. Take a fresh backup first and keep a copy of `uptime_kuma/kuma.db` (see [BACKUP.md](BACKUP.md)).
2. Deploy the utility stack. Follow progress with `make logs STACK=utility ... SERVICE=uptime_kuma`.
3. **Do not stop or restart the container while it is migrating.** That can leave the database
   half-migrated.
4. The deploy's monitor sync (`roles/dynamic-stack/tasks/uptime_kuma.yml`) skips itself while
   Kuma is starting or migrating, and prints "Kuma is migrating/starting; re-run the deploy after
   it finishes". Once the UI is back, run the same deploy again so the monitor URLs get synced.
   The deploy's container health check also lets Kuma through while it is running but not yet
   healthy (`health_check_running_only` in `vars/stacks/utility/base.yml`), so a long migration
   doesn't fail the deploy. A Kuma container that stops or keeps restarting still fails it.
5. Rollback: there is no downgrade path. Put back the `kuma.db` copy from step 1 and pin
   `1.23.17` again.
