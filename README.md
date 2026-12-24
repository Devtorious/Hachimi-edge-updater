# Hachimi-Edge auto-updater

Keeps `cri_mana_vpx.dll` in The Honse Game folder in step with the
latest [kairusds/Hachimi-Edge](https://github.com/kairusds/Hachimi-Edge/) release.

## What it does

1. **First run:** Ask you to pick the installed game folder. The choice is saved in `config.json`.
2. **Every run:** check GitHub for the latest release.
3. It compares the release's version tag (e.g. `v0.33.1`) with the version of the
   `cri_mana_vpx.dll` in your game folder. It download `hachimi.dll` with
   `aria2c` from your PATH (or `wget` / `Invoke-WebRequest` if
   `aria2c` can't be run). It checks the download against the SHA-256
   GitHub publishes, then installs it as `cri_mana_vpx.dll`. The previous DLL is kept as
   `cri_mana_vpx.dll.bak`.
4. If the game is running (the DLL is locked), it skips and tries again next run.

## Requirements

- Windows 10 or 11 (uses the built-in Windows PowerShell 5.1, nothing to install).
- **aria2c** on your `PATH` (the script just runs the `aria2c` command). Easiest install:
  `winget install aria2.aria2`, or get the `win-64bit` zip from
  <https://github.com/aria2/aria2/releases> and add its folder to PATH.
  If `aria2c` isn't found or fails, the script falls back to `wget` or PowerShell's built-in `Invoke-WebRequest`.

## Files

| File | Purpose |
|---|---|
| `Update-Hachimi.cmd` | Double-click to check/update now. |
| `HachimiUpdater.ps1` | The updater itself. |
| `Install-Schedule.cmd` | Double-click to run the updater automatically (see below). |
| `Install-Schedule.ps1` | Creates/removes the scheduled task. |
| `update-hachimi.sh` | The updater for Linux and macOS (see below). |
| `install-schedule.sh` | Creates/removes the schedule on Linux and macOS. |
| `config.json` | Created on first run: game folder + installed version. |
| `updater.log` | Created on first run: one line per action, last 500 lines kept. |

## Usage

```bat
Update-Hachimi.cmd                 :: check and update
Update-Hachimi.cmd -Reconfigure    :: pick the game folder again
Update-Hachimi.cmd -Force          :: reinstall the latest release even if not newer
```

## Auto update

1. Run `Update-Hachimi.cmd` once by hand (so the game folder is saved).
2. Double-click `Install-Schedule.cmd`. This registers a task named
   **Hachimi-Edge Updater** that runs silently **at logon and every 12 hour**.

Options (run from a terminal in this folder):

```bat
Install-Schedule.cmd -Hours 3      :: check every 3 hours instead
Install-Schedule.cmd -Elevated     :: run as admin (only if the game folder needs it; run the .cmd as administrator)
Install-Schedule.cmd -Remove       :: delete the scheduled task
```

You can see or change the task in **Task Scheduler**. Results go to `updater.log`.

## Linux and macOS

`update-hachimi.sh` does the same thing in bash, for the Steam (Global) version of The Honse Game
running through Proton, Wine or CrossOver.

```bash
./update-hachimi.sh                  # check and update
./update-hachimi.sh --reconfigure    # pick the game folder again
./update-hachimi.sh --force          # reinstall the latest release even if not newer

./install-schedule.sh                # check at login and every 12 hours
./install-schedule.sh --hours 3      # check every 3 hours instead
./install-schedule.sh --remove       # delete the schedule
```

- **First run:** it looks for the game in the usual Steam and CrossOver folders and asks if it found the right one.
  Otherwise paste the folder path (in Steam: right-click the game > Manage > Browse local files).
  The choice is saved in `config.txt`.
- **Requirements:** `curl` or `wget`. For the fastest download, install `aria2c`
  (`sudo apt install aria2`, `sudo pacman -S aria2`, `brew install aria2`...). If it isn't found or fails, the script
  falls back to `wget`, then `curl`.
- The schedule is a systemd user timer on Linux and a LaunchAgent on macOS. Neither needs root.
- On macOS, don't keep this folder in Desktop, Documents or Downloads: macOS blocks scheduled scripts from reading them.
- If you get "Permission denied", run `chmod +x *.sh` once.

## Notes

- This project is entirely useless since kairusds already have a built-in updater, I'm just annoyed at seeing the update popup and wanted to background update it.
- GitHub allows 60 unauthenticated API calls per hour per IP.
  If you hit the limit, set a `GITHUB_TOKEN` environment variable and the script will use it.
- Exit codes: `0` ok / up to date, `1` error, `2` game folder not set, `3` game running.
