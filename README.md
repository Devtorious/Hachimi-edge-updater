# Hachimi-Edge auto-updater

Keeps `cri_mana_vpx.dll` in your Umamusume Pretty Derby folder in step with the
latest [kairusds/Hachimi-Edge](https://github.com/kairusds/Hachimi-Edge/releases) release.

## What it does

1. **First run:** a folder picker asks for the folder that contains
   `UmamusumePrettyDerby.exe`. The choice is saved in `config.json` next to the script.
2. **Every run:** asks GitHub for the latest release (one small API call).
3. It compares the release's version tag (e.g. `v0.33.1`) with the version it installed
   last time (saved in `config.json`). **Only if the release is newer** (or
   `cri_mana_vpx.dll` is missing from the game folder) does it download `hachimi.dll` with
   `aria2c` from your PATH using **16 connections**. It checks the download against the SHA-256
   GitHub publishes, then installs it as `cri_mana_vpx.dll`. The previous DLL is kept as
   `cri_mana_vpx.dll.bak`.
4. If the game is running (the DLL is locked), it skips and tries again next run.

A normal check takes 1 to 2 seconds. An update takes about as long as downloading one DLL.

## Requirements

- Windows 10 or 11 (uses the built-in Windows PowerShell 5.1, nothing to install).
- **aria2c** on your `PATH` (the script just runs the `aria2c` command). Easiest install:
  `winget install aria2.aria2`, or get the `win-64bit` zip from
  <https://github.com/aria2/aria2/releases> and add its folder to PATH.
  If `aria2c` isn't found, the script stops with an error and installs nothing.

## Files

| File | Purpose |
|---|---|
| `Update-Hachimi.cmd` | Double-click to check/update now. |
| `HachimiUpdater.ps1` | The updater itself. |
| `Install-Schedule.cmd` | Double-click to run the updater automatically (see below). |
| `Install-Schedule.ps1` | Creates/removes the scheduled task. |
| `config.json` | Created on first run: game folder + installed version. |
| `updater.log` | Created on first run: one line per action, last 500 lines kept. |

The whole folder is portable: copy it to another PC, delete `config.json`, and run
`Update-Hachimi.cmd` once. On the very first run it always installs the latest release,
since it has no record of what's installed yet.

## Usage

```bat
Update-Hachimi.cmd                 :: check and update
Update-Hachimi.cmd -Reconfigure    :: pick the game folder again
Update-Hachimi.cmd -Force          :: reinstall the latest release even if not newer
```

## Run it automatically

GitHub can't push a notification to your PC, so "run whenever the repo updates" is done
by checking on a schedule. Each check is a single API call and does nothing when you're
already up to date.

1. Run `Update-Hachimi.cmd` once by hand (so the game folder is saved).
2. Double-click `Install-Schedule.cmd`. This registers a task named
   **Hachimi-Edge Updater** that runs silently **at logon and every hour**.

Options (run from a terminal in this folder):

```bat
Install-Schedule.cmd -Hours 3      :: check every 3 hours instead
Install-Schedule.cmd -Elevated     :: run as admin (only if the game folder needs it; run the .cmd as administrator)
Install-Schedule.cmd -Remove       :: delete the scheduled task
```

You can see or change the task in **Task Scheduler**. Results go to `updater.log`.

## Notes

- GitHub allows 60 unauthenticated API calls per hour per IP, plenty for hourly checks.
  If you hit the limit, set a `GITHUB_TOKEN` environment variable and the script will use it.
- Exit codes: `0` ok / up to date, `1` error, `2` game folder not set, `3` game running.
