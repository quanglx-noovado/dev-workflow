---
name: setup
description: Create an isolated check for the current repo so Claude can verify code without touching a shared database. Use when the user types "/setup", asks to set up this repo, or when dw init cannot handle it.
---

# Set up a repo

Reply in the user's language.

**Laravel, Go or Node repo: stop here** and ask the user to run `dw init` in a terminal (or `~/.dev-workflow/bin/dw init`). It picks the image, runs the check and adjusts it. You cannot run it for them.
Follow the steps below only for another kind of repo, when `dw init` could not finish, or when the user needs a special check (several databases, extra steps).

The result is two files **outside** the repo, in the folder printed by `dw path`. Never add or change a file in the repo.

1. **Check the machine.** If `~/.dev-workflow/lib/isolated.sh` is missing, ask the user to run `./install.sh` in the dev-workflow repo, then stop.
2. **Read the repo.** Find the language and version, the test command, the dev image in `docker-compose*.yml` or `Dockerfile`, the DB type, Redis, and the names of the DB variables (read `.env.example` and the config files, **not** `.env`).
3. **Find the dangers.** Grep for `RefreshDatabase`, `DatabaseMigrations`, `DatabaseTruncation`, `TRUNCATE`, `migrate:fresh`, `db:wipe`, and DB hosts hard-coded in tests or `phpunit.xml`. Note them for the user.
4. **Decide whether to create a throwaway DB.** Only when the repo **can create every table it uses** with its own migrations.
   If another service creates tables, several services share the DB, or the migrations cannot run on an empty DB: **no DB**, use the light template. Do not load old schema dumps from the repo and do not dump the shared DB: a copy drifts, and the check then fails because of the schema instead of the code.
5. **Write `check.sh.proposed`** in the `dw path` folder, based on the closest template:
   - Laravel that owns its DB: `${CLAUDE_PLUGIN_ROOT}/templates/laravel.sh`
   - Laravel on a shared DB: `${CLAUDE_PLUGIN_ROOT}/templates/laravel-no-db.sh`
   - Go: `${CLAUDE_PLUGIN_ROOT}/templates/go.sh`
   - Node, frontend: `${CLAUDE_PLUGIN_ROOT}/templates/node.sh`
   - Anything else: same frame, `dw_begin` → `dw_db` if needed → `dw_run`.

   Image: prefer a dev image already on the user's machine. If you cannot use Docker, ask for the output of `docker images`. Do not assume the deploy image in the `Dockerfile`: it may need registry access.
   Every test goes through `dw_run`. Never run tests on the host, never use `docker compose exec`, never mount `.env`.
   If the repo uses other DB variable names, set them with `dw_env`: host `db`, database `app_test`, user and password `dw`.
6. **Write `notes.md`** in the same folder, 30 lines at most: only what the code does not tell. For a light check, add one line saying that queries and columns are not checked. Skip the file if there is nothing to write.
7. **Hand over.** Say briefly what the check runs, what it does **not** check, which image it uses, and the dangers from step 3. Then give the command for the user to run after reading the file:
   ```bash
   cd "<dw path folder>" && mv check.sh.proposed check.sh
   ```
   A hook and the permissions stop you from editing `check.sh`. Do not work around them.
8. Once the user has applied it, run `dw check`. If it fails for lack of configuration, propose a new `check.sh.proposed`. If tests were already broken (not caused by uncommitted changes), list them and do not fix them. If the user agrees to skip them, ask them to add those files to `known-failing.txt` next to `check.sh` (read by `laravel-no-db.sh` and `go.sh`).
