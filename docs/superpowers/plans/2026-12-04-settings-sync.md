# Settings Sync (DBS) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A PowerShell tool that keeps program settings (Claude Code first) identical across the owner's machines through a private GitHub repo, with a one-paste bootstrap and automatic scheduled sync.

**Architecture:** Per-program definition files (`programs/*.psd1`) list the files/folders/JSON-by-key to sync. A three-way compare (repo copy, machine copy, hash at last sync) decides apply / capture / conflict per file. Shared code is OS-neutral; OS-specific code (paths, scheduler, notifications) lives in `src/Platform*.ps1`.

**Tech Stack:** PowerShell 5.1 (code must also run under PowerShell 7), Pester 5 for tests, git + gh CLI, Windows Task Scheduler.

**Spec:** `docs/superpowers/specs/2026-12-04-settings-sync-design.md`

## Global Constraints

- Runtime: Windows 11, PowerShell 5.1 only; no PowerShell-7-only syntax (`??`, `?:`, `&&`, `ForEach-Object -Parallel`). Keep OS-specific code out of every file except `src/Platform.ps1` and `src/Platform.Windows.ps1`.
- Repo is private; GitHub account `Dark1nessss`; repo name `DBS`.
- Hard denylist is never overridable: `.credentials.json`, `history.jsonl`, `sessions/`, `session-env/`, `paste-cache/`, caches, and names matching token/secret/key patterns.
- Secret scan on everything about to be committed; refuse and report on a hit.
- Backup every file before the tool overwrites it. First run on a machine is always a dry run.
- Conflicts (both sides changed since last sync) are never auto-resolved: touch nothing, log, notify.
- JSON is synced by key (`LocalKeys` stay per-machine); never symlinks.
- Schedule: at logon plus every 4 hours.
- Definition files are `.psd1` loaded with `Import-PowerShellDataFile`; each item has a per-OS path field (`Windows`, `Linux`).
- Write text as UTF-8 **without BOM** (`[IO.File]::WriteAllText(path, text, (New-Object Text.UTF8Encoding $false))`). `.gitattributes` is `* -text` so git never rewrites line endings (hashes must match across machines).
- Pester 5 syntax (`Should -Be`, `BeforeAll`, `TestDrive:`), not `Should-Be`. Tests set `$env:DBS_HOME` to a `TestDrive:` path so they never touch the real local dir.
- **The tool never runs git commands** (owner instruction): no pull, commit or push inside `dbs.ps1` or any scheduled run. The owner moves the repo between machines with their own git. (Only `bootstrap.ps1` clones once, because the owner pastes it.)
- Every commit message ends with `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`.

## Review Focus

Inputs the spec implies but doesn't spell out, each pinned by a test in the owning task:

1. Fresh machine: the target folder (`~/.claude`) doesn't exist yet. Apply must create it. (Task 8)
2. A machine `settings.json` that is half-written or invalid JSON (Claude writes it while running). Skip that item with an error, touch nothing. (Tasks 5, 8)
3. The repo folder is behind or ahead of GitHub because the owner hasn't pulled/pushed: the tool only looks at local files and must behave the same either way. (Task 11)
4. A secret inside a file about to be captured (e.g. a token pasted into a skill file). Refuse that file, keep syncing the others. (Task 8)
5. Scheduled run and manual run at the same time. The second one backs out. (Task 6)
6. Paths with spaces (user folder, `Program Files`). (Task 2)

Known v1 limit (my call): deletions are **not** propagated. A file deleted on one side is logged as `Deleted` and left alone on the other.

---

## File Structure

```
.gitattributes  .gitignore  README.md
bootstrap.ps1                 # fresh-machine entry point
dbs.ps1                       # CLI: sync | status | diff | add | install-schedule
programs/claude.psd1          # Claude Code definition
files/<program>/...           # synced content (created by captures)
src/Platform.ps1              # OS, local dir, path expansion
src/Platform.Windows.ps1      # scheduled task, notifications
src/Definition.ps1            # load definitions + overrides
src/Safety.ps1                # denylist, secret scan
src/Json.ps1                  # key-level JSON split/merge
src/State.ps1                 # hashes, state file, backups, lock, log
src/Sync.ps1                  # decision function, per-item sync, Invoke-DbsSync
src/Claude.ps1                # Claude plugin install (PostApply)
tests/run.ps1  tests/<Name>.Tests.ps1   # one test file per src file
```

Test runner command used throughout: `powershell -NoProfile -File tests/run.ps1 -Path tests/<File>.Tests.ps1` (expected final line: `Failed: 0`).

---

### Task 1: Scaffold, repo, test harness

**Files:** Create `.gitattributes`, `.gitignore`, `tests/run.ps1`, `README.md` (one paragraph for now), `tests/Harness.Tests.ps1`

**Interfaces:** Produces `tests/run.ps1 [-Path <string> = 'tests']` which imports Pester ≥5 and calls `Invoke-Pester -Path $Path -Output Detailed -PassThru`, exiting 1 if any test failed.

- [ ] **Step 1:** Install Pester 5: `Install-Module Pester -MinimumVersion 5.5 -Scope CurrentUser -Force -SkipPublisherCheck`; verify `(Get-Module Pester -ListAvailable | Sort Version -Desc)[0].Version.Major` is 5 or higher.
- [ ] **Step 2:** Write `tests/Harness.Tests.ps1` with one test `It 'runs' { 1 | Should -Be 1 }`; write `tests/run.ps1`; run it; expect `Failed: 0`.
- [ ] **Step 3:** `.gitattributes` = `* -text`. `.gitignore` = `.env*`, `*.log`, `local/`, `*.credentials*`.
- [ ] **Step 4:** In the project folder: `git init -b main`, commit everything (including the existing `docs/`), then `gh repo create Dark1nessss/DBS --private --source . --remote origin --push`. Verify with `gh repo view Dark1nessss/DBS --json visibility` showing `PRIVATE`.

---

### Task 2: Platform layer

**Files:** Create `src/Platform.ps1`, `tests/Platform.Tests.ps1`

**Interfaces — Produces:**
- `Get-DbsOs [-> 'Windows'|'Linux'|'macOS']`
- `Get-DbsLocalDir [-> string]`: `$env:DBS_HOME` if set, else `%LOCALAPPDATA%\dbs` (Windows) / `~/.local/state/dbs` (other). Creates the folder if missing.
- `Expand-DbsPath -Path <string> [-> string]`: expands `%VAR%` and a leading `~`.
- `Get-DbsRepoRoot [-> string]`: parent of the `src` folder.

- [ ] **Step 1: Failing tests** (`BeforeAll { . "$PSScriptRoot/../src/Platform.ps1" }`):
  - `Get-DbsLocalDir` with `$env:DBS_HOME='TestDrive:\x'` returns that path and the folder exists.
  - `Expand-DbsPath '%USERPROFILE%\.claude'` equals `"$env:USERPROFILE\.claude"`.
  - `Expand-DbsPath '~\a b\c'` starts with `$HOME` and keeps `a b\c` intact (spaces, Review Focus 6).
  - `Get-DbsOs` returns `'Windows'` on this machine.
- [ ] **Step 2:** Run; expect FAIL (functions not defined).
- [ ] **Step 3:** Implement the four functions. `Get-DbsOs` via `$env:OS -eq 'Windows_NT'` (works on 5.1 where `$IsWindows` doesn't exist).
- [ ] **Step 4:** Run; expect PASS. Commit `feat: platform layer`.

---

### Task 3: Definitions and per-machine overrides

**Files:** Create `src/Definition.ps1`, `tests/Definition.Tests.ps1`

**Interfaces — Consumes:** `Get-DbsOs`, `Expand-DbsPath`, `Get-DbsLocalDir`, `Get-DbsRepoRoot`. **Produces:**
- Definition file shape: `@{ Name='claude'; PostApply='Install-DbsClaudePlugins'; Items=@( @{ Id='settings'; Type='Json'|'File'|'Folder'; Windows='%USERPROFILE%\.claude\settings.json'; Linux='~/.claude/settings.json'; Repo='claude/settings.json'; LocalKeys=@('autoMode'); Exclude=@() } ) }`
- `Get-DbsOverrides [-> hashtable]`: reads `<local dir>\overrides.psd1`, `@{}` if absent. Shape: `@{ claude = @{ ExtraLocalKeys=@('model'); SkipItems=@('skills') } }`.
- `Import-DbsDefinition -Path <string> [-Overrides <hashtable>] [-> [pscustomobject]]` with `Name`, `PostApply` (string or `$null`), `Items[]` each with `Id, Type, MachinePath` (expanded, for the current OS), `RepoPath` (absolute, under `<repo root>\files\`), `LocalKeys[]` (definition + `ExtraLocalKeys`), `Exclude[]`. Items without a path for the current OS, or listed in `SkipItems`, are dropped.
- `Get-DbsPrograms -RepoRoot <string> -Overrides <hashtable> [-> pscustomobject[]]` loading every `programs/*.psd1`.

- [ ] **Step 1: Failing tests** using a `TestDrive:` definition:
  - loads Name/Items with `MachinePath` expanded and `RepoPath` under `files\claude`.
  - `ExtraLocalKeys=@('model')` yields `LocalKeys` of `autoMode`,`model`.
  - `SkipItems=@('skills')` drops that item.
  - item with only a `Linux` path is dropped on Windows.
  - throws `unknown Type 'Blob'` for a bad Type; throws when `Name` is missing.
- [ ] **Step 2:** Run; FAIL. **Step 3:** Implement with `Import-PowerShellDataFile`. **Step 4:** Run; PASS. Commit `feat: definition loader`.

---

### Task 4: Safety (denylist and secret scan)

**Files:** Create `src/Safety.ps1`, `tests/Safety.Tests.ps1`

**Interfaces — Produces:**
- `Test-DbsDenied -RelativePath <string> [-> bool]`: true if any path segment or file name matches the Global Constraints denylist (case-insensitive; `/` and `\` both).
- `Find-DbsSecret -Path <string> [-> string[]]`: descriptions of hits, empty array if clean. Patterns: `sk-ant-[A-Za-z0-9_-]{20,}`, `ghp_[A-Za-z0-9]{36}`, `github_pat_[A-Za-z0-9_]{20,}`, `AKIA[0-9A-Z]{16}`, `xox[baprs]-[A-Za-z0-9-]{10,}`, `-----BEGIN [A-Z ]*PRIVATE KEY-----`, and `(api[_-]?key|secret|token|password)\s*["':=]+\s*["']?[A-Za-z0-9/+_-]{20,}` (ignore case). Skips binary files (contains NUL byte).

- [ ] **Step 1: Failing tests:** denied: `.credentials.json`, `sessions\abc.json`, `a/paste-cache/x`, `my_token.txt`, `id_rsa`, `key.pem`; allowed: `settings.json`, `skills/foo/SKILL.md`. Secret scan: file containing `sk-ant-api03-` followed by 30 letters returns one hit; a normal markdown file returns `@()`; a file with a NUL byte returns `@()`.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. Commit `feat: denylist and secret scan`.

---

### Task 5: Key-level JSON

**Files:** Create `src/Json.ps1`, `tests/Json.Tests.ps1`

**Interfaces — Produces:**
- `ConvertTo-DbsCanonicalJson -Object <object> [-> string]`: keys sorted recursively, 2-space indent, depth 32, arrays preserved.
- `Get-DbsSharedJson -Path <string> -LocalKeys <string[]> [-> string|$null]`: canonical JSON of the file minus `LocalKeys` (top-level). `$null` if the file is missing. Throws `invalid JSON: <path>` if it doesn't parse.
- `Set-DbsSharedJson -Path <string> -SharedJson <string> -LocalKeys <string[]>`: writes the file as shared keys plus the file's *existing* values for `LocalKeys` (if the file or those keys don't exist, only the shared keys). Creates parent folders. UTF-8 without BOM. Any `LocalKeys` present in `SharedJson` are ignored.

- [ ] **Step 1: Failing tests:**
  - reordering keys or changing whitespace in a file gives the *same* `Get-DbsSharedJson` text (no false conflict).
  - `autoMode` change alone doesn't change the shared text; `theme` change does.
  - missing file → `$null`; file containing `{"a":` → throws matching `invalid JSON`.
  - `Set-DbsSharedJson` on a file that has `autoMode` keeps the old `autoMode` while replacing `theme`; on a missing path under a missing folder, creates both and contains no `autoMode`.
  - round trip: nested objects and arrays (`enabledPlugins`, `extraKnownMarketplaces` shapes) survive unchanged.
- [ ] **Step 2:** FAIL. **Step 3:** Implement; `ConvertFrom-Json` on 5.1 returns `PSCustomObject`, so canonicalize by walking properties. **Step 4:** PASS. Commit `feat: key-level json sync`.

---

### Task 6: State, hashes, backups, lock, log

**Files:** Create `src/State.ps1`, `tests/State.Tests.ps1`

**Interfaces — Consumes:** `Get-DbsLocalDir`. **Produces:**
- `Get-DbsFileHash -Path <string> [-> string|$null]` SHA256 of the bytes, `$null` if missing.
- `Get-DbsTextHash -Text <string> [-> string]` SHA256 of UTF-8 text.
- `Read-DbsState [-> hashtable]` / `Write-DbsState -State <hashtable>`: `state.json` in the local dir; keys like `claude/settings/` or `claude/skills/foo/SKILL.md`; value is the hash at last sync. Missing file → `@{}`.
- `Test-DbsStateExists [-> bool]`.
- `Backup-DbsFile -Path <string> [-> string]` copies into `<local>\backups\<yyyyMMdd-HHmmss>\<drive-stripped path>`, returns the backup path.
- `Enter-DbsLock [-> object|$null]` holds an exclusive `FileStream` on `<local>\sync.lock`; returns `$null` if already held. `Exit-DbsLock -Lock <object>` releases.
- `Write-DbsLog -Message <string> [-Level 'INFO'|'WARN'|'ERROR']` appends a timestamped line to `<local>\sync.log`.

- [ ] **Step 1: Failing tests:** hash of a known text equals the known SHA256; state round-trips; backup file exists with identical content; `Enter-DbsLock` twice → second returns `$null`, and after `Exit-DbsLock` a third succeeds (Review Focus 5); `Write-DbsLog` line contains level and message.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. Commit `feat: state, backup, lock, log`.

---

### Task 7: Decision function

**Files:** Create `src/Sync.ps1` (this task adds only the function), `tests/Sync.Tests.ps1`

**Interfaces — Produces:** `Get-DbsAction -RepoHash <string|$null> -MachineHash <string|$null> -StateHash <string|$null> [-> 'None'|'Apply'|'Capture'|'Conflict'|'Deleted']`. `Apply` = repo → machine, `Capture` = machine → repo.

Rules: equal hashes (including both null) → `None`. If `StateHash` is null (never synced): repo null → `Capture`; machine null → `Apply`; both present and different → `Conflict`. Otherwise: only machine differs from state → `Capture` (or `Deleted` if machine is null); only repo differs from state → `Apply` (or `Deleted` if repo is null); both differ from state and from each other → `Conflict`.

- [ ] **Step 1: Failing tests** (`-TestCases`, one row per rule above, plus: both changed to *equal* values → `None`).
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. Commit `feat: sync decision function`.

---

### Task 8: Per-item sync

**Files:** Modify `src/Sync.ps1`; modify `tests/Sync.Tests.ps1`

**Interfaces — Consumes:** Tasks 3–7. **Produces:**
`Sync-DbsItem -Program <pscustomobject> -Item <pscustomobject> -State <hashtable> [-DryRun] [-> pscustomobject[]]`: one result per unit (one for `File`/`Json`, one per relative file for `Folder`) with `Program, Item, RelativePath, Action, Status ('Done'|'DryRun'|'Skipped'|'Error'), Message`. Updates `$State` in place for every unit that ends in sync (including `None` with differing-but-equal-state refresh). State key: `<program>/<item>/<relativePath>`.

Behaviour: units whose relative path is denied or matches `Exclude` are skipped (not listed). Hashes: `File`/`Folder` by file bytes, `Json` by `Get-DbsTextHash` of the shared JSON. `Apply`/`Capture` back up the file being overwritten, create missing parent folders, and do nothing but report under `-DryRun`. `Capture` runs `Find-DbsSecret` on the machine file first: on a hit → `Status='Error'`, `Message='secret detected'`, nothing copied. A `Json` item whose machine file is invalid JSON → `Status='Error'`, nothing touched. `Conflict` → `Status='Skipped'`, `Message='conflict'`. `Deleted` → `Skipped`, `Message='deleted on one side, not propagated'`.

- [ ] **Step 1: Failing tests** (temp machine/repo folders in `TestDrive:`):
  - Fresh machine: machine folder missing, repo has `a.md` → `Apply` creates the folder and file with the same bytes (Review Focus 1).
  - Machine-only file with empty state → `Capture` copies into repo and records state; running again → `None`.
  - Json item: machine `autoMode` stays untouched when repo `theme` is applied; `Capture` writes the shared JSON (no `autoMode`) to the repo.
  - Json item with machine file `{"a":` → one result, `Status='Error'`, machine file bytes unchanged (Review Focus 2).
  - Capture of a file containing `sk-ant-` + 30 letters → `Error`, repo file not created; a sibling clean file in the same folder still captured (Review Focus 4).
  - Both sides edited after state → `Conflict`, both files unchanged.
  - Overwrite creates a backup that contains the old content.
  - `-DryRun` changes no file and not `$State`.
  - Denied file `.credentials.json` in a folder item is never listed.
- [ ] **Step 2:** FAIL. **Step 3:** Implement `Sync-DbsItem` per Behaviour above, using helpers from Tasks 4–6; folder enumeration via `Get-ChildItem -Recurse -File` on both sides, unioned by relative path. **Step 4:** PASS. Commit `feat: per-item sync`.

---

### Task 9: (removed)

The owner said mid-execution: the tool must not run git (no pull/commit/push), because it could cause problems. The tool only syncs between the machine and the local repo folder; the owner commits, pushes and pulls the repo themselves. Nothing to build; numbering kept so the ledger lines up.

---

### Task 10: Claude plugins and `programs/claude.psd1`

**Files:** Create `src/Claude.ps1`, `programs/claude.psd1`, `tests/Claude.Tests.ps1`

**Interfaces — Produces:**
- `Invoke-DbsClaude -Arguments <string[]> [-> pscustomobject]` (`ExitCode`, `Output`); the only place the `claude` CLI is called, so tests mock it. Returns ExitCode `-1` if `claude` isn't on PATH.
- `Install-DbsClaudePlugins -SettingsPath <string> [-> pscustomobject[]]` with `Plugin`, `Status ('Installed'|'Skipped'|'Error')`, `Message`. For each `extraKnownMarketplaces` entry: `claude plugin marketplace add <owner/repo for source=github | url for source=git>`. For each `enabledPlugins` entry that is `true`: `claude plugin install <name>@<marketplace>`. A failure on one entry is recorded and the loop continues. Already-installed counts as `Installed`.
- `programs/claude.psd1`: items `settings` (Json, `~\.claude\settings.json`, Repo `claude/settings.json`), `skills` (Folder, `~\.claude\skills`, Repo `claude/skills`); `PostApply='Install-DbsClaudePlugins'`.

- [ ] **Step 1:** Before writing code, run `claude plugin --help` and `claude plugin marketplace --help` and confirm the subcommands above exist with these argument shapes; adjust the plan's commands in the code if not (docs say `claude plugin marketplace add <source>` and `claude plugin install <name>@<marketplace>`). Whether `enabledPlugins` alone installs plugins at the next session start depends on the plugin's source and which file enables it, so the explicit CLI call is the reliable path.
- [ ] **Step 2: Failing tests** (mock `Invoke-DbsClaude`): one marketplace-add call per `extraKnownMarketplaces` entry with the right source argument; one install call for each `true` plugin and none for `false`; a nonzero exit on the first plugin doesn't stop the second; ExitCode `-1` → single `Skipped` result.
- [ ] **Step 3:** Implement. Then read the real `~/.claude/settings.json`, list its top-level keys, and add to `LocalKeys` in `claude.psd1` every key that holds project- or machine-specific values (absolute paths, project names). `autoMode` is already known; settle the rest yourself, noting each choice in the commit message.
- [ ] **Step 4:** Run tests; PASS. Commit `feat: claude program and plugin install`.

---

### Task 11: Full sync run

**Files:** Modify `src/Sync.ps1`; modify `tests/Sync.Tests.ps1`

**Interfaces — Consumes:** everything above. **Produces:**
`Invoke-DbsSync [-RepoRoot <string>] [-DryRun] [-Confirmed] [-> pscustomobject[]]`:
1. `Enter-DbsLock`; if `$null`, log and return `@()`.
2. If `-not (Test-DbsStateExists)` and not `-Confirmed`, force `-DryRun` (first run on a machine is a dry run).
3. (git removed: no pull.)
4. Load overrides + programs; `Sync-DbsItem` for each item; write `state.json` (not on dry run).
5. If any result is `Done` with `Action='Apply'` for a program, call its `PostApply` function with the machine path of its first `Json` item.
6. (git removed: no commit/push. After a `Capture` the owner commits and pushes the repo themselves.)
7. Log one line per non-`None` result; write `last-run.json` in the local dir (results + time); release lock in `finally`.

- [ ] **Step 1: Failing tests** (temp repo with a definition pointing at `TestDrive:` machine paths, Claude PostApply replaced by a mock function): no state and no `-Confirmed` → all results `DryRun`, nothing written; with `-Confirmed`, results `Done` and `state.json` exists; second run all `None`; lock held → returns `@()`; PostApply called only when an Apply happened; a conflict result is present in `last-run.json`.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. Commit `feat: full sync run`.

---

### Task 12: CLI, schedule, notifications

**Files:** Create `dbs.ps1`, `src/Platform.Windows.ps1`, `tests/Cli.Tests.ps1`

**Interfaces — Produces:**
- `dbs.ps1 -Command sync|status|diff|add|install-schedule [-Name <string>] [-DryRun] [-Confirmed]`:
  - `sync` → `Invoke-DbsSync`, prints a table of non-`None` results; on first run prints the dry run and asks `Apply these changes? [y/N]`, then re-runs with `-Confirmed` on `y`.
  - `status` → prints `last-run.json` and any conflicts.
  - `diff -Name <program>/<item>` → prints repo vs machine content for that item.
  - `add -Name <program>` → writes `programs/<name>.psd1` from a commented template that `Import-DbsDefinition` accepts.
  - `install-schedule` → `Register-DbsSchedule`.
- `Register-DbsSchedule -RepoRoot <string>` / `Unregister-DbsSchedule`: task `DBS Sync` for the current user, triggers AtLogOn and repeating every 4 hours, action `powershell -NoProfile -WindowStyle Hidden -File <repo>\dbs.ps1 -Command sync`. A scheduled run on a machine without `state.json` only does the forced dry run and logs `run 'dbs sync' once interactively`.
- `Send-DbsNotification -Title <string> -Message <string>`: best-effort balloon notification (`System.Windows.Forms.NotifyIcon`) inside try/catch; `Invoke-DbsSync` calls it once per run that has conflicts or errors.

- [ ] **Step 1: Failing tests:** `dbs.ps1 -Command add -Name foo` creates a file that `Import-DbsDefinition` loads; `status` with a conflict in `last-run.json` mentions the conflicting path; `Register-DbsSchedule` then `Get-ScheduledTask 'DBS Sync'` shows two triggers (logon + 4h repetition), then `Unregister-DbsSchedule` removes it (this one test is tagged `-Tag Windows` and cleans up after itself).
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. Commit `feat: cli, schedule, notifications`.

---

### Task 13: Bootstrap, README, first real run

**Files:** Create `bootstrap.ps1`; modify `README.md`

**Interfaces — Produces:** `bootstrap.ps1 [-Target <string> = "$env:USERPROFILE\dbs"]`: installs git and GitHub CLI through `winget` if missing; stops with `Run 'gh auth login' first` if `gh auth status` fails; clones `Dark1nessss/DBS` to `$Target` (or pulls if present); runs `dbs.ps1 -Command sync` (first-run dry run + confirm); runs `dbs.ps1 -Command install-schedule`.

README covers: what it is, the two-step new-machine setup (`winget install GitHub.cli`, `gh auth login`, then `gh repo clone Dark1nessss/DBS $env:USERPROFILE\dbs; & $env:USERPROFILE\dbs\bootstrap.ps1`), how to add a program, how per-machine `overrides.psd1` works, what is never synced, where logs and backups live.

- [ ] **Step 1:** Write `bootstrap.ps1` and README.
- [ ] **Step 2:** Full test run: `powershell -NoProfile -File tests/run.ps1`; expect `Failed: 0`.
- [ ] **Step 3:** Real run on this machine: `dbs.ps1 -Command sync -DryRun`; show the owner the list of files that would be captured and confirm none is a credential or session file; then `dbs.ps1 -Command sync`, answer `y`. Verify with `git log -1` and `gh repo view Dark1nessss/DBS --json pushedAt`, and by grepping `files/` for `.credentials.json`/`history.jsonl` (expect no matches).
- [ ] **Step 4:** Install the schedule (`dbs.ps1 -Command install-schedule`), verify with `Get-ScheduledTask 'DBS Sync'`. Commit and push `feat: bootstrap and docs`.
- [ ] **Step 5:** Tell the owner the exact commands to run on the second machine, and that it can only be verified there.
