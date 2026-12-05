# Settings Sync (working name: DBS) — Design

Date: 2026-12-04
Status: draft, awaiting approval (owner answered the open decisions)

## Intent and why

The owner uses more than one machine (a laptop and a PC). Setting up Claude Code
(plugins, marketplaces, skills, settings) and other programs by hand on each one is
tedious, and the machines drift apart. They want one GitHub repo that describes their
setup so a new or out-of-sync machine can be made to match with one pasted command, and
so that afterwards it keeps itself in sync automatically.

It is a small chezmoi-like tool, built by us, not a Claude-only script: any program can
be added by writing a few lines. Claude Code is the first program. Some settings must
be allowed to differ per machine (e.g. a setting only the PC needs).

## Goals

- One-command bootstrap on a fresh Windows machine (paste into PowerShell).
- Automatic background sync afterwards (scheduled), plus a manual `dbs sync`.
- Add a program by adding one small file; no code changes.
- Per-machine differences supported without forking the repo.
- Claude Code supported first: `settings.json` (shared keys only), plugin and
  marketplace list, personal skills.
- Safe by default: never lose a local change, never publish a secret.

## Non-goals

- Linux support in v1. Both machines are Windows 11 today; a Linux version is planned as a
  later, separate target (see Linux later).
- A GUI.
- Encrypting or managing secrets (they are excluded, not synced).
- Syncing caches, history, sessions or any app state.
- Real-time sync. Scheduled plus on-demand is enough.

## Anti-goals (failure even if it "works")

- Silently overwriting a setting on a machine that was changed locally.
- Any credential or token reaching GitHub.
- Machine-specific values (paths, project-specific rules) leaking onto other machines.

## Constraints

- v1: Windows 11, PowerShell 5.1 (built in) as the only runtime requirement; the bootstrap
  may install git and gh via winget if missing.
- The GitHub repo is **private**.
- The repo is the source of truth for shared settings.
- Claude rewrites its own `settings.json` while running, so the tool must tolerate
  file changes made by the app and sync at key level, not by symlinking.

## Approaches considered

- **A. Use chezmoi.** Least work, mature, templates for per-machine differences. Needs a
  wrapper for Claude's plugin list, no built-in scheduling. Not chosen: owner wants their
  own tool tailored to Claude plugins and automatic sync.
- **B. Own tool driven by per-program definition files.** Chosen by the owner.
  Full control, small, fits the "any program, automatic" goal. Cost: we maintain it.
- **C. Symlinks into a repo.** Simple, but Claude rewrites settings.json (machine-specific
  bits leak into the shared copy), Windows symlinks are awkward, plugin installs not
  covered. Rejected.

## Design (approach B)

**Repo layout (my call):**

```
bootstrap.ps1          # the pasted command downloads/runs this
dbs.ps1                # CLI: sync | status | diff | add | install-schedule
programs/
  claude.psd1          # one definition per program
  <other>.psd1
files/<program>/...    # the synced content (shared copies)
```

Machine-local (never committed): `%LOCALAPPDATA%\dbs\` holding `overrides.psd1`
(this machine's exceptions), `state.json` (hash of each file at last sync), `backups\`,
and `sync.log`.

**Program definition** (`.psd1`, PowerShell data file: supports comments, loads with
`Import-PowerShellDataFile`, needs no extra parser). Each lists:
- `Files`: path on the machine (env vars allowed) and whether it is a whole file,
  a folder, or a JSON file synced by keys.
- For JSON files: `LocalKeys`, keys that stay per-machine and are never written to
  the repo or overwritten from it (for Claude: e.g. `autoMode`, which mentions a
  specific project).
- `Exclude`: patterns never synced (hard denylist always applies on top, see Safety).
- `PostApply`: optional steps after files change (for Claude: make the plugin and
  marketplace list real on this machine).

**Sync algorithm:** for each synced item compare three things: repo version, machine
version, and the hash stored at last sync.
- Only the repo changed: apply to the machine (backup first).
- Only the machine changed: copy into the repo, commit, push.
- Neither: nothing.
- Both changed: **conflict.** Touch nothing, record it in `sync.log`, show a Windows
  notification, and wait for `dbs diff` / a manual choice.
The tool never runs git: it only compares the machine with the local repo folder. The owner commits, pushes and pulls the repo with their own git (owner's decision, mid-build).

**Automatic:** `dbs install-schedule` registers a Windows scheduled task (at logon, and
every few hours) running `dbs sync`. Bootstrap does this at the end.

**Bootstrap:** the pasted command installs git/gh if needed, authenticates GitHub,
clones the repo, runs a **dry run** that prints what would change, asks to continue,
applies, then installs the schedule.

**Safety:**
- Hard denylist, not overridable: `.credentials.json`, `history.jsonl`, `sessions/`,
  `session-env/`, `paste-cache/`, caches, anything matching token/secret/key patterns.
- Secret scan on every file captured from the machine into the repo; refuse and report on a hit.
- Backup of every file before the tool overwrites it.
- First run on a machine is always a dry run.

## Linux later (my call)

Only the edges are OS-specific: where a program's files live, the scheduler (Windows
scheduled task vs systemd timer/cron), notifications, and the bootstrap script
(`bootstrap.ps1` vs `bootstrap.sh`). The sync logic, definition format and safety rules
are shared. To keep that door open without a rewrite, v1 code avoids PowerShell-7-only
features and keeps OS-specific code in one place, so a Linux port can run the same core
under PowerShell 7 (`pwsh`) with a small Linux layer. Program definitions get a per-OS
path field, so one definition can later describe both OSes.

## Decided by the owner

- Build our own chezmoi-like tool (approach B).
- General-purpose: any program, Claude Code first.
- Automatic sync is wanted; a pasted PowerShell command to bootstrap is fine.
- Per-machine-only settings must be possible.
- Repo is private. Bootstrap is therefore two steps: `gh auth login`, then the paste.
- Windows first; a Linux version may follow.

## My calls (owner may change)

- PowerShell 5.1, `.psd1` definitions, folder layout above.
- Key-level JSON sync with `LocalKeys`, copy-based (no symlinks).
- Conflicts never auto-resolve.
- Schedule: at logon plus every 4 hours.
- Project name: "DBS" (the folder name) for now.

## Open decisions

None. (Other machine OS: Windows now, Linux possibly later. Repo: private.)

## Left to the builder

- Exact CLI syntax and log format.
- How Claude Code turns the plugin and marketplace entries in `settings.json` into
  installed plugins on a new machine, and whether the `claude` CLI is needed in
  `PostApply`. Verify against current Claude Code docs while planning; do not assume.
- Which Claude `settings.json` keys beyond `autoMode` are machine-specific.
- Notification mechanism for conflicts.
- Tests (Pester or plain scripts) for the sync algorithm, conflict cases and denylist.
