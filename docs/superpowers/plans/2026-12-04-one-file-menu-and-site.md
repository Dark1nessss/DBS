# One-File Menu, Data Split and Website Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Paste one line on a new machine, get a numbered menu, set the machine up; personal data lives in a private repo, the tool and a website in a public one.

**Architecture:** The existing `src/` modules gain a data root (a clone of the private repo), a command launcher (`Start-Dbs`) and a menu. `build.ps1` bundles everything into one `dist/dbs.ps1` that works as a file and via `irm | iex`. A static page in `docs/` explains it.

**Tech Stack:** PowerShell 5.1, Pester 5.7.1, plain HTML/CSS, GitHub Pages, git + gh.

**Spec:** `docs/superpowers/specs/2026-12-04-one-file-menu-and-site-design.md` (builds on `2026-12-04-settings-sync-design.md`)

## Global Constraints

- PowerShell 5.1; no PS-7-only syntax; OS-specific code only in `src/Platform.ps1` and `src/Platform.Windows.ps1`.
- The tool never runs git during sync. The only git/gh use is the one-time clone and repo creation inside `Invoke-DbsSetup`, started by the owner from the menu.
- Everything from the first design holds: conflicts never auto-resolve, backups before overwrite, secret scan on capture, first run on a machine is a dry run the owner confirms.
- The bundle must have **no top-level `param()` block** (it must run under `iex`); commands come from `$args`.
- The public repo (`Dark1nessss/DBS`) must never contain personal data: no personal home paths, no email address, no contents of `files/`, no real settings values. Data lives in private `Dark1nessss/dbs-data`.
- **Stop and ask the owner before** making `DBS` public, enabling Pages, or pushing anything that is not already approved. Creating the private `dbs-data` repo is approved.
- Write text files as UTF-8 without BOM. Pester 5 syntax. Tests set `$env:DBS_HOME` to a `$TestDrive` path.
- Files with backslash escapes (`\\`) must be written with the Write/Edit tools, not shell heredocs (the shell collapses them).
- Every commit message ends with `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`.
- Design the website with the `taste-skill:design-taste-frontend` skill; verify it in a real browser (Playwright MCP) before calling it done.

## Review Focus

1. The bundle run through `irm | iex` has no `$PSScriptRoot`/`$PSCommandPath`: setup and self-install must still work (they download the bundle). (Tasks 4, 5)
2. Menu input that is empty, garbage, or end-of-input must not loop forever. (Task 3)
3. Setup when the data-root folder already exists but is not the data repo, or has uncommitted changes: stop with a message, overwrite nothing. (Task 4)
4. Setup with no `gh` login, or offline: stop with a clear message, change nothing. (Task 4)
5. Updating the local copy while the scheduled task is running it: take the lock, back up the old copy. (Task 4)
6. A leak of personal data into the public repo (source, `dist/`, `docs/`, or git history). (Tasks 7, 8)

---

## File Structure

```
src/Config.ps1       # config.json read/write, data root
src/Cli.ps1          # Start-Dbs (arg parser), Invoke-DbsCommand, Show-DbsMenu, Read-DbsInput
src/Setup.ps1        # Invoke-DbsSetup, Install-DbsSelf, Update-DbsSelf, Invoke-DbsExternal
build.ps1            # bundles src + programs into dist/dbs.ps1
dist/dbs.ps1         # generated, committed
dbs.ps1              # dev entry: dot-sources src, calls Start-Dbs @args
docs/index.html, docs/style.css, docs/site.js   # website (GitHub Pages)
tests/Config.Tests.ps1 Cli.Tests.ps1 Menu.Tests.ps1 Setup.Tests.ps1 Build.Tests.ps1 Site.Tests.ps1 Privacy.Tests.ps1
```

Modified: `src/Definition.ps1`, `src/Sync.ps1`, `src/Platform.Windows.ps1`, `bootstrap.ps1` (removed in Task 7), `README.md`, existing tests.

Test command: `powershell -NoProfile -File tests/run.ps1 -Path tests/<File>.Tests.ps1` (expect `Failed: 0`).

---

### Task 1: Config and data root

**Files:** Create `src/Config.ps1`, `tests/Config.Tests.ps1`; modify `src/Definition.ps1`, `src/Sync.ps1`, `tests/Definition.Tests.ps1`, `tests/SyncRun.Tests.ps1`, `tests/ReviewFixes.Tests.ps1`, `dbs.ps1`

**Interfaces — Produces:**
- `Get-DbsConfig [-> pscustomobject]` with `DataRoot` (string), `DataRepo` (string); reads `<local dir>\config.json`; defaults `DataRoot = "$HOME\dbs-data"`, `DataRepo = 'Dark1nessss/dbs-data'`.
- `Set-DbsConfig -DataRoot <string> -DataRepo <string>` writes `config.json` (UTF-8 no BOM).
- `Get-DbsDataRoot [-> string]` = `(Get-DbsConfig).DataRoot`.
- `Get-DbsBuiltinDir [-> string]`: `$script:DbsBuiltinDir` if set (the bundle sets it), else `<repo root>\programs`.
- `Get-DbsPrograms -DataRoot <string> [-BuiltinDir <string>] [-Overrides <hashtable>] [-Errors <IList>]` (`-DataRoot` has `[Alias('RepoRoot')]`): loads `*.psd1` from `BuiltinDir` then `<DataRoot>\programs`; a data definition with the same `Name` replaces the built-in. `RepoPath` of items is under `<DataRoot>\files\`.
- `Import-DbsDefinition`, `Invoke-DbsSync`, `Invoke-DbsResolve`: their `-RepoRoot` parameter becomes `-DataRoot` with `[Alias('RepoRoot')]` (existing tests keep working); default `Get-DbsDataRoot`.

- [ ] **Step 1: Failing tests** in `tests/Config.Tests.ps1`: default config values; `Set-DbsConfig` then `Get-DbsConfig` round-trips with a path containing spaces; `Get-DbsPrograms` with a built-in dir holding `claude.psd1` and a data `programs\claude.psd1` with a different `PostApply` → one `claude` program using the data one; a data-only program is added; built-in-only still loads; `RepoPath` is `<DataRoot>\files\claude\...`.
- [ ] **Step 2:** Run; FAIL.
- [ ] **Step 3:** Implement per Interfaces. Keep `Get-DbsRepoRoot` for locating the tool's own folder.
- [ ] **Step 4:** Update `dbs.ps1` so `$RepoRoot` default becomes `Get-DbsDataRoot`; run the **whole** suite; expect `Failed: 0`. Commit `feat: config and data root`.

---

### Task 2: Launcher and arguments

**Files:** Create `src/Cli.ps1`, `tests/Cli.Tests.ps1` (rewrite existing to the new entry points); modify `dbs.ps1`, `src/Platform.Windows.ps1`

**Interfaces — Consumes:** Task 1. **Produces:**
- `Invoke-DbsCommand -Command <string> [-Name <string>] [-Use <string>] [-DryRun] [-Confirmed] [-Scheduled] [-DataRoot <string>]`: the current `switch` body of `dbs.ps1` (`sync|status|diff|resolve|add|install-schedule`) moved here unchanged in behaviour, plus `setup`, `update`, `menu` (implemented in Tasks 3–4; until then they throw `not implemented`).
- `Start-Dbs -Arguments <string[]> [-> int]`: parses `$args`-style input: first bare word is the command (`sync`, `status`, ...); also accepts the legacy `-Command <x>`; flags `-DryRun -Confirmed -Scheduled`, values `-Name <v> -Use <v> -DataRoot <v>` (alias `-RepoRoot`). No arguments → command `menu`. Unknown command → prints usage, returns 1. Returns 0 on success; exceptions print `ERROR: <message>` and return 1.
- `dbs.ps1` becomes: dot-source `src\*.ps1` (Platform, Safety, Json, State, Config, Definition, Sync, Claude, Cli, Setup; plus `Platform.Windows` on Windows), then `exit (Start-Dbs -Arguments $args)`. It has no `param()` block.
- `Register-DbsSchedule -ScriptPath <string> [-TaskName <string>]` (replaces `-RepoRoot`): action `powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "<ScriptPath>" sync -Scheduled`.

- [ ] **Step 1: Failing tests:** `Start-Dbs @('add','-Name','foo','-DataRoot',$root)` creates a loadable definition (same assertions as today's tests); `@('-Command','status','-DataRoot',$root)` works (legacy form); `@('sync','-DryRun')` parses to DryRun; unknown command returns 1 and output contains `Usage`; `add` of an existing name returns 1 with `already exists`; `status` tests from today's Cli tests keep passing through `Start-Dbs`; scheduled-task test uses `-ScriptPath` and checks `Arguments` contain `sync -Scheduled`.
- [ ] **Step 2:** Run; FAIL. **Step 3:** Implement. **Step 4:** Whole suite green. Re-register the real task afterwards (`dbs.ps1 install-schedule`) and verify with `Get-ScheduledTask 'DBS Sync'`. Commit `feat: launcher`.

---

### Task 3: Menu

**Files:** Modify `src/Cli.ps1`; create `tests/Menu.Tests.ps1`

**Interfaces — Produces:**
- `Read-DbsInput -Prompt <string> [-> string|$null]`: if `$env:DBS_INPUT` is set, returns the next `;`-separated item and removes it (returns `$null` when exhausted); otherwise `Read-Host`; returns `$null` on end of input.
- `Show-DbsMenu [-> int]`: loop printing the menu below; `1` setup, `2` sync (dry-run first if first run), `3` status, `4` resolve (asks for `program/item` then `repo|machine`, shows `diff` first), `5` add (asks for a name), `6` schedule (asks `on|off`), `7` update, `Q` quit. Empty or unknown input prints `Please type a number from the list.`; `$null` (end of input) or 3 invalid answers in a row end the menu with return 1.

```
  DBS - keep your settings in sync
  1  Set up this machine
  2  Sync now
  3  Status and conflicts
  4  Resolve a conflict
  5  Add a program
  6  Schedule on/off
  7  Update this tool
  Q  Quit
```

- [ ] **Step 1: Failing tests** (set `$env:DBS_INPUT`, mock `Invoke-DbsCommand`): `'q'` → returns 0 and prints the menu; `'3;q'` → `Invoke-DbsCommand` called once with `status`; `'x;;q'` → prints the hint twice, returns 0; `'x;x;x'` → returns 1; empty `DBS_INPUT` exhausted (`$null`) → returns 1, does not loop (Review Focus 2); `'4;claude/settings;repo;q'` → resolve called with `-Name claude/settings -Use repo`.
- [ ] **Step 2:** FAIL. **Step 3:** Implement; `menu` command in `Invoke-DbsCommand` calls `Show-DbsMenu`. **Step 4:** PASS. Commit `feat: menu`.

---

### Task 4: Setup, self-install, update

**Files:** Create `src/Setup.ps1`, `tests/Setup.Tests.ps1`; modify `src/Cli.ps1` (`setup`, `update` commands)

**Interfaces — Produces:**
- `Invoke-DbsExternal -File <string> -Arguments <string[]> [-> pscustomobject]` (`ExitCode`, `Output`): the only place `git`, `gh`, `winget` are called (mockable). ExitCode `-1` if the program is not on PATH.
- `Get-DbsSourceUrl [-> string]` = `https://raw.githubusercontent.com/Dark1nessss/DBS/main/dist/dbs.ps1` (`$script:DbsSourceUrl` overrides, for tests).
- `Install-DbsSelf [-FromFile <string>] [-> string]`: target `<local dir>\dbs.ps1`. Copies `-FromFile` (default `$PSCommandPath` when it is a file) else downloads `Get-DbsSourceUrl` with `Invoke-WebRequest -UseBasicParsing`. Takes the lock (`Enter-DbsLock`; if held, throws `another sync is running`); backs up an existing target with `Backup-DbsFile`; writes UTF-8 without BOM; returns the target path.
- `Update-DbsSelf [-> string]` = `Install-DbsSelf` without `-FromFile` (always downloads).
- `Invoke-DbsSetup [-DataRepo <string>] [-DataRoot <string>] [-Confirmed] [-> bool]` steps, each printed as `[n/6] ...`, stopping with a message and `$false` at the first problem and changing nothing after it:
  1. git and gh present (offer `winget install --id Git.Git -e` / `GitHub.cli` via `Invoke-DbsExternal`; if still missing after install, stop: open a new window and run again).
  2. `gh auth status` ok, else stop with `Run: gh auth login` (Review Focus 4).
  3. Data root: absent → `gh repo clone <DataRepo> <DataRoot>`; if the repo does not exist and the user answers yes to `Create the private repo <DataRepo>? [y/N]`, run `gh repo create <DataRepo> --private --clone`; present and `git -C <DataRoot> rev-parse` fails (not a repo) or `git -C ... status --porcelain` is non-empty and the origin URL is not `<DataRepo>` → stop with `<path> already exists and is not the data repo; nothing was changed` (Review Focus 3). Present, a clone of `<DataRepo>`, clean or dirty → continue (never pull).
  4. `Set-DbsConfig`, `Install-DbsSelf`.
  5. `Invoke-DbsSync -DryRun` printed; unless `-Confirmed`, ask `Apply these changes? [y/N]` via `Read-DbsInput`; on yes `Invoke-DbsSync -Confirmed`.
  6. `Register-DbsSchedule -ScriptPath <installed self>`.

- [ ] **Step 1: Failing tests** (mock `Invoke-DbsExternal`, `Invoke-WebRequest`, `Read-DbsInput`, `Register-DbsSchedule`): gh not logged in → returns `$false`, no config written, no clone call; data root exists as a plain non-repo folder → `$false`, folder untouched; data root a clone with local changes → continues without any `pull`; offline (`Invoke-WebRequest` throws) during `Install-DbsSelf` with no `-FromFile` → throws a message containing `download`, target unchanged; `Install-DbsSelf` backs up an existing target and the new content equals the mocked download; lock held → throws; answering `n` at the confirmation → no `Invoke-DbsSync -Confirmed`, schedule not registered; happy path calls steps in order and registers the schedule with the installed path; `$PSCommandPath` empty (iex case) uses the download (Review Focus 1).
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** Whole suite green. Commit `feat: setup, self-install, update`.

---

### Task 5: Bundle

**Files:** Create `build.ps1`, `tests/Build.Tests.ps1`; generate `dist/dbs.ps1`

**Interfaces — Produces:** `build.ps1 [-OutFile <string> = dist\dbs.ps1]` writes one file: header comment (`# DBS <date> - generated by build.ps1, do not edit`), then in order `src\Platform.ps1, Safety, Json, State, Config, Definition, Sync, Claude, Platform.Windows, Cli, Setup` (verbatim), then `$script:DbsEmbeddedPrograms = @{ '<name>.psd1' = @'...'@ }` built from `programs\*.psd1`, then a launcher: write the embedded programs to `<local dir>\builtin\`, set `$script:DbsBuiltinDir` to it, and run `exit (Start-Dbs -Arguments $args)` when run as a file, or `[void](Start-Dbs -Arguments @())` when `$PSCommandPath` is empty (iex). No `param()` block.

- [ ] **Step 1: Failing tests** (build to `$TestDrive`): output parses with the PowerShell parser, no errors; contains no `param(` at top level of the launcher section and no dot-sourcing of `src`; run `powershell -NoProfile -File <bundle> status` with `DBS_HOME` in `$TestDrive` and an empty data root → output contains `no sync has run yet`; run via iex: `powershell -NoProfile -Command "$env:DBS_INPUT='q'; Get-Content -Raw '<bundle>' | Invoke-Expression"` → output contains `DBS - keep your settings in sync` and exits 0 (Review Focus 1); the embedded `claude.psd1` is written to `<DBS_HOME>\builtin\claude.psd1`.
- [ ] **Step 2:** FAIL. **Step 3:** Implement `build.ps1`. **Step 4:** Run `build.ps1` to produce `dist/dbs.ps1`; whole suite green. Commit `feat: single-file bundle`.

---

### Task 6: Website

**Files:** Create `docs/index.html`, `docs/style.css`, `docs/site.js`, `tests/Site.Tests.ps1`

**Interfaces — Produces:** a static page, no build step, no external requests (system fonts only, no CDN). Sections: what it is (one sentence + who it's for); the one-liner in a code block with a **Copy** button (`<button aria-label="Copy command">`) and the line `irm https://raw.githubusercontent.com/Dark1nessss/DBS/main/dist/dbs.ps1 | iex` exactly; "How it works" in three steps with a small diagram of repo copy / machine copy / last-sync hash; "What is never synced" list (`.credentials.json`, `history.jsonl`, sessions, caches, token/secret/key names); "Add a program" with a 10-line example definition; "Is it safe?" stating plainly that `irm | iex` runs remote code, linking to the source file on GitHub, and noting the tool never runs git and always starts with a dry run; short FAQ (second machine, conflicts, undo/backups, Linux later). `<html lang="en">`, viewport meta, one `<h1>`, visible focus styles, AA contrast, works at 360 px wide, `prefers-reduced-motion` respected.

- [ ] **Step 1: Failing tests** in `tests/Site.Tests.ps1`: the three files exist; the HTML contains the exact one-liner; has `lang="en"`, viewport meta, exactly one `<h1>`, the copy button with `aria-label`; no `http://` and no `src=`/`href=` pointing at a non-`github.com` host other than the raw URL in the one-liner; contains the words `remote code`; `site.js` has no `fetch(`/`XMLHttpRequest`.
- [ ] **Step 2:** FAIL. **Step 3:** Invoke `taste-skill:design-taste-frontend` and build the page (one system, plain copy, real command text, no stock-template look). **Step 4:** Tests PASS. **Step 5:** Open `docs/index.html` with the Playwright MCP at 1280 px and 360 px wide; screenshot both, check no horizontal scroll, the copy button works (clipboard or fallback selecting the text), console clean; fix issues. Commit `feat: website`.

---

### Task 7: Split the data out, privacy test, docs

**Files:** Create `tests/Privacy.Tests.ps1`; modify `README.md`; delete `bootstrap.ps1`; modify `.gitignore` (add `files/`)

- [ ] **Step 1: Failing test** `tests/Privacy.Tests.ps1`: every tracked text file (`git ls-files`, except the test file itself) and `dist/dbs.ps1` contains none of the personal needles listed in that test (the owner's Windows home path, the owner's email local part, the real local-only settings key and one project name); and no file under `files/` is tracked. The test builds its needles by concatenation so it does not match itself.
- [ ] **Step 2:** Run; it will likely fail on existing docs and test fixtures that mention those needles; reword them (`the project folder`, `a specific project`, a neutral fixture key) rather than weakening the test. Re-run until green.
- [ ] **Step 3:** Rewrite `README.md` around the one-liner and menu (keep the safety and conflict sections; remove `bootstrap.ps1`, the manual clone steps and `ExecutionPolicy` workaround for the bundle: the one-liner needs no policy change; keep a short note for running `dbs.ps1` files directly). Delete `bootstrap.ps1` and its test lines; update `tests/Bootstrap.Tests.ps1` to only check `dbs.ps1` syntax.
- [ ] **Step 4: Create the private data repo and move the data** (approved): `gh repo create Dark1nessss/dbs-data --private --clone` into `%USERPROFILE%\dbs-data`; move `files\` there (`Move-Item`), add a one-paragraph `README.md` ("private data for DBS, do not make public"); commit it locally. **Do not push it**: show the owner `git -C %USERPROFILE%\dbs-data status` and the file list, and tell them to review, commit and push themselves (it holds their real settings). `Set-DbsConfig` to the new data root; run `dbs.ps1 sync` (expect `Everything is in sync`) and `dbs.ps1 status`.
- [ ] **Step 5:** Whole suite green. Commit `docs: readme for the menu, data split`.

---

### Task 8: Go public (owner must say yes first)

- [ ] **Step 1: History scan (read-only).** `git log -p --all` searched for the needles in `tests/Privacy.Tests.ps1` plus `.credentials`, `sk-ant-` and `ghp_`, and `git log --all --name-only` for any `files/` path. Report hits. If any hit is personal: stop and ask the owner whether to rewrite history or recreate the repo from a clean commit (do not rewrite history on your own).
- [ ] **Step 2: STOP AND ASK** the owner: "`DBS` has no personal data in its files or history (scan result). Make it public and enable the website?" Proceed only on a clear yes.
- [ ] **Step 3:** `gh repo edit Dark1nessss/DBS --visibility public --accept-visibility-change-consequences`; enable Pages from `main` `/docs` (`gh api -X POST repos/Dark1nessss/DBS/pages -f "source[branch]=main" -f "source[path]=/docs"`); push `dist/` and `docs/`.
- [ ] **Step 4: Verify for real:** the Pages URL returns 200 and contains the one-liner (`Invoke-WebRequest`); in a throwaway local dir with `DBS_HOME` set to a temp folder and `DBS_INPUT='3;q'`, run the published one-liner (`irm <raw url> | iex`) and see the menu and `status` output; confirm `Get-ScheduledTask 'DBS Sync'` still points at an existing script path. Report the site URL.
