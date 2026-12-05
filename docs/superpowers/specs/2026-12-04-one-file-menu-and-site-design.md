# One-file menu, two repos and a website — Design

Date: 2026-12-04
Status: approved by the owner in conversation ("sounds good"), builds on `2026-12-04-settings-sync-design.md`

## Intent and why

The tool works but setting up a new machine takes several steps. The owner wants the "Windows
activation" style of repo: paste ONE line, get a simple menu, pick a number. They also want a simple
public page that explains everything. That forces the repo split: a one-liner and a free website both
need a public repo, but the owner's real settings must stay private.

## Goals

- One pasted line on a new machine shows a menu; "Set up this machine" does everything else.
- One file (`dist/dbs.ps1`) is the whole tool. It saves itself locally so the scheduled task runs a local copy.
- Personal data lives only in a private repo; the public repo contains no personal data, ever.
- A single static website explains what it is, how to use it, what is never synced, how to add a program.
- Everything from the first design still holds (never runs git, conflicts never auto-resolve, backups, secret scan).

## Non-goals

- Linux support (still later), a GUI, auto-update without the owner choosing it.
- Hiding that `irm | iex` runs remote code; the site says so and links the source.

## Anti-goals

- Any personal setting, path, project name or token reaching the public repo or its history.
- The one-liner silently changing anything: the first run is still a dry run the owner confirms.

## Design

**Two repos.**
- `Dark1nessss/DBS` (public after the owner confirms): tool source (`src/`), built-in definitions
  (`programs/`), `build.ps1`, `dist/dbs.ps1`, tests, docs, website (`docs/` served by GitHub Pages).
- `Dark1nessss/dbs-data` (private): `files/` (the shared copies) and `programs/` (the owner's own definitions).

**Data root.** All user data is read/written under a *data root* (default `%USERPROFILE%\dbs-data`), a clone
of the private repo. It is stored in `%LOCALAPPDATA%\dbs\config.json` as `{ "DataRoot": "...", "DataRepo": "Dark1nessss/dbs-data" }`.
Definitions are loaded from the tool's built-in set first, then `<DataRoot>\programs`; a data definition with
the same `Name` replaces the built-in. `RepoPath` for items is `<DataRoot>\files\...`.

**One file.** `build.ps1` bundles `src/*.ps1`, embeds `programs/*.psd1` as text, and adds a launcher into
`dist/dbs.ps1`. The bundle has no `param()` block (it must work when piped to `iex`); it reads commands from
`$args`: `sync | status | diff | resolve | add | install-schedule | setup | update | menu`, plus `-Name`, `-Use`,
`-DryRun`, `-Confirmed`, `-Scheduled`. With no arguments it shows the menu. The development entry `dbs.ps1`
uses the same launcher over the loose `src/` files.

**Menu** (text, numbered):
1 Set up this machine · 2 Sync now · 3 Status and conflicts · 4 Resolve a conflict · 5 Add a program ·
6 Schedule on/off · 7 Update this tool · Q Quit.

**Set up this machine** (idempotent): make sure git and gh exist (winget if missing) → `gh auth login` if needed →
clone the data repo to the data root if absent (create the private repo if the owner has none and says yes) →
save config → copy itself to `%LOCALAPPDATA%\dbs\dbs.ps1` → dry run, show it, ask to continue → real sync →
install the scheduled task pointing at the local copy. It never pulls, commits or pushes: the owner uses their
own git in the data root.

**Update** re-downloads `dist/dbs.ps1` from the public repo over the local copy (after a backup of the old one).

**Website.** One static page, plain HTML/CSS, no build step, in `docs/`: what it is, the one-liner with a copy
button, a three-step "how it works", what is never synced, adding a program, safety and the remote-code note,
FAQ. Designed with the design skill (not a template look).

## Constraints

- PowerShell 5.1; no PS-7-only syntax; OS-specific code only in `Platform*.ps1` (Linux later).
- The bundle must work both as a file and via `irm | iex`.
- Making `DBS` public is an outward, hard-to-reverse step: scan the full git history for anything personal and
  get the owner's explicit yes first. Creating repos, enabling Pages and pushing are done only after that.

## Decided by the owner

Split into public `DBS` + private `dbs-data`; menu with the options above; one file; website on GitHub Pages;
move the existing uncommitted `files/` to `dbs-data`.

## My calls

Data root default, `config.json` shape, `$args` launcher, menu numbering, built-in definitions embedded in the
bundle, update = manual menu option, plain static site.

## Left to the builder

Exact page copy and layout (within the above), the arg parser details, how the self-copy is replaced while the
scheduled task may be running (use the lock), tests for the menu with injected input.
