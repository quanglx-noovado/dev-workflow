# Design

Why dev-workflow works the way it does. For installation and daily use, see the [README](../README.md).
When you change a rule or a decision here, change the code in the same commit, and the other way round.

## The problem

One developer uses Claude Code on many repos: Laravel, Go and Node, at work and at home. Claude Code already reads code, plans and writes well. Four things still go wrong:

| Failure | Cause | Answer |
|---|---|---|
| The result is not what was meant | The needed information is not in the repo | Ask first when the rules are unclear |
| Claude says "done" when it is not | It has nothing to verify its work with | One check per repo that passes or fails |
| Claude does something forbidden | An instruction guarantees nothing | Make it impossible, not just discouraged |
| Small tasks get heavy process | One process for everything | Light by default, heavy only for risky work |

The third one is the reason this project exists. A project's `.env` pointed at a database shared by the whole team, and there was no test database. Claude ran the test suite, and the tests truncated the shared database.

## Decisions

**A thin plugin, not our own harness.** Per-repo configuration alone has to be copied around and drifts. A custom harness would rebuild what Claude Code already has. So: use what Claude Code provides (permissions, hooks, skills, subagents) and write only what is missing.

**Isolate tests instead of recognising dangerous ones.** Deciding whether a database is safe from its name or host can be wrong. Tests run in a container on an internal Docker network with no route out, on a snapshot of the code without `.env`. A wrong configuration then causes a failed connection, not lost data.

**The isolation lives in the check, not in the Claude Code sandbox.** Hooks run outside the sandbox with all of the user's rights, and the sandbox is not meant as a security boundary.

**No database by default for Laravel.** When several services change one database, a local copy of the schema is always behind. The check would then fail because of the schema and nobody would trust it. Queries and column names are tried on the dev environment. `dw init --db` is for repos that create every table with their own migrations.

**Nothing in the project repo.** Several people work on each project, and each may have their own way of working. The config folder is keyed by the origin remote, so clones and worktrees share it. The price: the project's CI does not use the check.

**The user owns the definition of "passing".** Claude can propose changes to `check.sh` and `known-failing.txt` but not make them, and it cannot run `dw init`. Otherwise it could reach a pass by weakening the check.

**Add a rule only after a real mistake.** `test-guard` is the only list of blocked commands, because those mistakes really happened: tests truncated a shared database, and `passport:install` ran migrations on it. It is a guard against accidents; the isolation is what protects the data.

## Rules

If two rules conflict, safety wins.

### Safety

1. A test run by the check can never connect to a database outside the one the check created, if any.
2. Claude does not read `.env`, does not run tests except through `dw check`, and does not run artisan commands that change a database (`migrate`, `db:seed`, `db:wipe`, `passport:install`, `passport:client`). This includes running them through `docker exec`.
3. Claude does not push, merge or deploy on its own.
4. Claude does not change the check or the list of skipped tests.
5. If the isolated environment cannot be set up, the check fails and no test runs.

### Checking

6. Each repo has exactly one check, and it works without the plugin.
7. Code changed in a session is checked before Claude stops, even if it is already committed. If several repos changed, each one is checked.
8. Unchanged code is never checked twice, whether it passed, failed or timed out. Docs-only changes do not count.
9. After three failures in a row Claude stops fixing and reports.
10. Whatever was not checked is said out loud: no check, a timeout, or a changed test that did not run.

### Process

11. Claude starts right away by default. It stops only when the business rules are unclear, the step is hard to undo, or the local code is out of date.
12. Risky work needs one short spec, approved before any code. Risky means money, login and permissions, data, or API contracts between services.
13. Reviews are done by a fresh agent that did not see how the code was written, and cover only correctness and security.

Rules 1, 4, 5, 7, 8 and 9 are enforced by code. Rule 2 is enforced by permissions and `test-guard`, which can be worked around. Push needs the user's confirmation; the rest of rule 3 and rules 11 to 13 are instructions in the `task` skill, which Claude usually follows but might not.

## What happens when

| When | Then |
|---|---|
| The test config points at the shared database | The connection fails, the data is untouched |
| Docker is not running | The check fails and says so, no test runs |
| The repo has no check | Work goes on, the user is told that the code was not checked |
| Claude commits broken code and wants to stop | The check still runs and sends the failure back |
| A task changes two repos | Both are checked, and the failing one is named |
| Tests were already broken | Claude reports them; the user may list them in `known-failing.txt` |
| The check fails and Claude changed nothing | It is not run again, the failure still counts as an attempt |
| The check times out (20 minutes) | Containers are removed, the user is warned, it runs again only after a code change |
| `jq`, `perl` or `git` is missing | `test-guard` blocks the command; without `jq` the Stop hook warns that nothing was checked |
| `dw init` is abandoned | The previous check is restored and no container keeps running |
| A small task turns out to touch money | Claude stops and switches to the risky path |

## How change detection works

`dw` computes a git tree hash of the working tree with its own index and object store, so the repo is never touched. The hash covers new files, ignores what `.gitignore` ignores, and stays the same when the code is only committed.

- The first time a session touches a repo, the hook stores that hash. When Claude stops, a different hash means the session changed code.
- A pass is stored for the pair (code hash, `check.sh`). Changing either one triggers a new check.

Known gap: a repo changed by a shell command run from another folder may not be tracked.

## Not goals

- Keeping a local copy of a shared database.
- Stopping an agent that deliberately tries to cause harm. That needs Claude Code itself in a container or a virtual machine.
- Supporting other tools such as Codex or Cursor.
- Pushing, merging or deploying automatically.
