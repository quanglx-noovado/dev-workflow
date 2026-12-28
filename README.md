# dev-workflow

A Claude Code workflow that works across many repos. It does three things:

- **Claude is not done until the check passes.** When code changes, the check runs as Claude is about to stop. If it fails, Claude has to fix it, up to 3 times, then reports back to you.
- **Tests run through `dw check` cannot reach a shared database.** They run in containers with no route to the outside and never see your `.env`.
- **Nothing is added to your project repos.** All configuration lives in `~/.dev-workflow/` on your machine.

Why it works this way, the rules it keeps and what it deliberately does not do: [docs/design.md](docs/design.md).

## Install (once per machine)

Requirements: Docker, git, jq, perl (macOS ships with perl).

```bash
./install.sh                       # copies the dw command, asks before adding permissions to ~/.claude/settings.json
~/.dev-workflow/bin/dw selftest    # MUST pass before you use it
echo 'export PATH="$HOME/.dev-workflow/bin:$PATH"' >> ~/.zshrc   # so you can type just "dw"
```

Then in Claude Code:

```
/plugin marketplace add <path to this folder>
/plugin install dev-workflow@dev-workflow
```

Restart Claude Code.

**Update:** `git pull && ./install.sh --yes`, then restart Claude Code. Repo configs are kept.

## Add a repo

```bash
cd <repo>
git fetch && git status -sb | head -1    # pull first if the code is old, or the list of broken tests will be wrong
dw init
```

`dw init` detects the kind of repo, picks an existing image or builds one, runs the check, and asks whether to skip tests that are already broken. If you stop halfway or press Ctrl+C, the previous check is kept.

| Kind | What is checked | Broken tests are skipped by |
|---|---|---|
| Laravel (default) | Syntax, route loading, plain tests (`use PHPUnit\Framework\TestCase`) | File |
| Laravel, `dw init --db` | Migrations and the whole test suite on a throwaway DB | Not supported |
| Go | `go build` and `go test` for every package. Tests that need a DB will fail | Package |
| Node | `lint`, `build` and `test` from `package.json` | Whole step |

- Wrong PHP version detected: `dw init --php 8.3`.
- Another kind of repo, or a special check: type `/dev-workflow:setup` in Claude Code.

**Why no database for Laravel by default?** When several services share one DB, a local copy of the schema goes stale, and the check starts failing because of the schema instead of the code. Try queries, column names and tests that need Laravel on your dev environment. Use `--db` only if the repo can create every table with its own migrations.

## Daily use

| To | Do |
|---|---|
| Hand over a task | `/dev-workflow:task <description>` in Claude Code |
| Run the check yourself | `dw check` |
| Run some of the tests | `dw check -- tests/Unit/PriceTest.php` (Go: `dw check -- -run TestPrice ./internal/price`) |
| Find the repo's config | `dw path` |
| Remove temporary state | `dw clean` |

Small tasks are done right away. Anything that touches money, login and permissions, data, or APIs between services gets a spec that waits for your approval.

**What does PASS mean?** Only that everything the check ran is fine. If a test was added or changed but not run, the default Laravel check prints `WARNING: ... was NOT run`, and you see that line again when Claude stops.

A check runs again only when the code changes. Talking to Claude without changing code never waits for a check.

## Files that are yours, not Claude's

In the folder printed by `dw path`:

- `check.sh`: what the check does.
- `known-failing.txt`: tests that were already broken and are skipped. Remove a line once that test is fixed.

## What is inside

| File | Purpose |
|---|---|
| `plugin/bin/dw`, `plugin/lib/init.sh` | The `dw` command and repo setup |
| `plugin/lib/core.sh` | Detects code changes, runs the check with a time limit |
| `plugin/lib/isolated.sh` | Isolated network, code snapshot, throwaway DB, running commands in containers |
| `plugin/lib/selftest.sh` | Verifies the isolation on your machine |
| `plugin/hooks/test-guard.sh`, `find-test.pl` | Stops Claude from running tests directly (also through `docker compose exec`), artisan commands that change a DB (`migrate`, `db:seed`, `db:wipe`, `passport:install`, `passport:client`; `migrate:status` is allowed) and `dw init`, and from editing the two files above |
| `plugin/hooks/check-on-stop.sh` | Runs the check when Claude is about to stop |
| `plugin/skills/` | `task`: process by type and risk. `setup`: repos that `dw init` cannot handle |
| `plugin/templates/` | Check templates |

## Limits

- `test-guard` prevents mistakes, not deliberate workarounds. It cannot see tests started inside another script. A stronger layer: a shared DB account without TRUNCATE and DROP rights.
- Nothing stops you from running tests by hand or in your IDE.
- A repo changed by a shell command from another folder (`cd ../other-repo && sed ...`) may not be tracked. Changes made with the Edit tool are.
- Go repos with private modules need Go on the machine and access to those modules. Node monorepos with several `package.json` files are not supported.
- Not tried for real yet: PostgreSQL, Redis, pnpm, yarn.

## Tests

```bash
tests/run.sh       # hooks and the dw command, no Docker needed
tests/docker.sh    # replays the data loss against real Docker, needs the mysql:8.4 image
```
