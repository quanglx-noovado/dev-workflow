---
name: task
description: Take a coding task and choose just enough process for its type and risk. Use when the user types "/task", or hands over a feature, bug, refactor, investigation or documentation task and wants it done with the workflow.
---

# Do a task

Reply in the user's language, and write specs in it too.

**Before changing code, check that the local code is current:** run `git fetch origin`, then count the commits missing from the team's main branch (`develop` if it exists, otherwise `main` or `master`): `git rev-list --count HEAD..origin/<branch>`.
- Commits missing: see whether they touch the area you are about to change (`git log --oneline HEAD..origin/<branch> -- <folder>`). If they do, or if more than 50 are missing, **stop and tell the user** to update first. If there are few and they are unrelated, say so in one sentence and go on.
- Never pull, rebase, merge or stash on your own. If the fetch fails, say that you could not check, then go on.
- For read-only work (investigation), just mention the number in the report.

Read `notes.md` in the `dw path` folder if it exists. Say in one sentence what kind of task this is and which path you will take. Then start.

| Type | Path |
|---|---|
| Small change | Do it → check |
| Bug | Write a test that reproduces it, see it fail → fix → check |
| Ordinary feature | Outline the approach in a few sentences → build it with tests → check |
| **Risky work** | Ask about the business rules → spec, **wait for approval** → build → check → review |
| Refactor | Check passes first → change → check, tests untouched |
| Investigation | Read only. Report with evidence (file:line, logs) and mark what is a guess |
| Documentation | Write → verify every statement against the code |

**Risky work** touches money, login and permissions, migrations or data changes, or API contracts between services. If a small change turns out to touch one of these, stop and switch to this path.

## When to ask
Ask only when the business rules are unclear or the step is hard to undo. Look up what the code can tell you. Ask everything at once, with a proposal for each question.

## Check
- Run `dw check`. For some of the tests: `dw check -- <args>`. Never run tests any other way. A check can take a while, so set the Bash timeout to 600000.
- On failure, find the root cause. Do not edit, skip or delete existing tests to make it pass. If an old test is wrong, explain why and ask.
- Tests listed in `known-failing.txt` in the `dw path` folder are being skipped. Never add to that file to get a pass. If you change the code they cover, tell the user and offer to fix those tests.
- If the check prints `WARNING: ... was NOT run`, that test proved nothing. Rewrite it as a plain test if possible; otherwise say so at the end.
- No check in the repo: do the work, but say clearly that **nothing was checked**, and ask the user to run `dw init` in a terminal.
- Refactor or bug where the check already fails: tell the user before changing anything.

## Repos on a shared DB (the check creates no DB)
Open `check.sh` in the `dw path` folder to see whether it creates a DB. If it does not:
- Separate the business logic from the queries and test the logic with `PHPUnit\Framework\TestCase` and fake data. Only in the code you are working on; do not spread the refactor.
- Do not write a new test that needs a DB and count it as checked: the check does not run it.
- When you change a query, a column or a migration, compare the column names with the models and migrations, then write at the end: **"Not checked, try this on the dev environment"**, with concrete steps and the expected result.

## Spec (risky work only)
One file, `spec-<task>.md`, in the `dw path` folder, about one page at most: why, business rules, cases including failures (duplicate calls, concurrent calls, a third party down, rollback), acceptance criteria, how to roll back. Write it so someone who does not read code can approve it. No code before approval.

## Review (risky work only)
After the check passes, hand the change to a fresh subagent. Give it only the spec path and the diff, not how you did it. Ask it to only read, to report only correctness and security problems, each with file:line and a scenario that triggers it, and to ignore style. Verify each finding against the code: fix it and check again if it is real, say why if it is not.

## Finish
Report briefly: what changed, what was checked, and **what was not checked**. Do not commit, push, merge or deploy unless asked.
