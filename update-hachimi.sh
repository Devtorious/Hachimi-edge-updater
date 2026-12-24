#!/usr/bin/env bash
# Linux/macOS version of HachimiUpdater.ps1. Works with the bash 3.2 that ships with macOS.
#
#   --silent        No prompts; output goes to updater.log only. Used by the schedule.
#   --reconfigure   Ask for the game folder again.
#   --force         Reinstall the latest release even if it is already installed.

# ---------------------------------------------------------------- settings
REPO='kairusds/Hachimi-Edge'
ASSET_NAME='hachimi.dll'
TARGET_NAME='cri_mana_vpx.dll'
GAME_EXE='UmamusumePrettyDerby.exe'

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 1
CONFIG_PATH="$SCRIPT_DIR/config.txt"
LOG_PATH="$SCRIPT_DIR/updater.log"
TEMP_DIR=''

# Scheduled runs get a minimal PATH, so add the usual Homebrew folders.
PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"

SILENT=0; RECONFIGURE=0; FORCE=0
for arg in "$@"; do
    case $arg in
        --silent)      SILENT=1 ;;
        --reconfigure) RECONFIGURE=1 ;;
        --force)       FORCE=1 ;;
        *) echo "Usage: $(basename "$0") [--silent] [--reconfigure] [--force]"; exit 1 ;;
    esac
done

# ---------------------------------------------------------------- helpers
log() {   # log LEVEL MESSAGE
    printf '%s [%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" "$2" >> "$LOG_PATH"
    [ "$SILENT" = 1 ] || printf '%s\n' "$2"
}

die() { log ERROR "$1"; exit "${2:-1}"; }

cleanup() {
    if [ -n "$TEMP_DIR" ]; then
        rm -f "$TEMP_DIR/hachimi.dll" "$TEMP_DIR/hachimi.dll.aria2"
        rmdir "$TEMP_DIR"
    fi
    # Keep the log small: last 500 lines.
    if [ -f "$LOG_PATH" ] && [ "$(wc -l < "$LOG_PATH")" -gt 500 ]; then
        tail -n 500 "$LOG_PATH" > "$LOG_PATH.new" && mv -f "$LOG_PATH.new" "$LOG_PATH"
    fi
}
trap cleanup EXIT
trap 'exit 1' INT TERM

has() { command -v "$1" > /dev/null 2>&1; }

run() {   # run a command, hiding its output in silent mode
    if [ "$SILENT" = 1 ]; then "$@" > /dev/null 2>&1; else "$@"; fi
}

read_config() { [ -f "$CONFIG_PATH" ] && sed -n "s/^$1=//p" "$CONFIG_PATH" | head -n 1; }

save_config() {
    printf 'GamePath=%s\nInstalledVersion=%s\n' "$GAME_PATH" "$INSTALLED_VERSION" > "$CONFIG_PATH" ||
        die "Could not write $CONFIG_PATH."
}

find_game_folders() {   # prints every game folder found in the usual Steam places
    local steam lib exe
    {
        for steam in \
            "$HOME/.local/share/Steam" \
            "$HOME/.steam/steam" \
            "$HOME/.var/app/com.valvesoftware.Steam/.local/share/Steam" \
            "$HOME/snap/steam/common/.local/share/Steam" \
            "$HOME/.wine/drive_c/Program Files (x86)/Steam" \
            "$HOME/Library/Application Support/CrossOver/Bottles"/*/"drive_c/Program Files (x86)/Steam"
        do
            [ -d "$steam" ] || continue
            echo "$steam"
            # Steam libraries on other drives
            sed -n 's/^[[:space:]]*"path"[[:space:]]*"\(\/.*\)".*/\1/p' "$steam/steamapps/libraryfolders.vdf" 2> /dev/null
        done
    } | while IFS= read -r lib; do
        for exe in "$lib/steamapps/common"/*/"$GAME_EXE"; do
            [ -f "$exe" ] && (cd "$(dirname "$exe")" && pwd -P)
        done
    done | sort -u
}

ask_game_folder() {   # sets GAME_PATH
    local found folder answer
    found=$(find_game_folders)
    while IFS= read -r folder <&3; do
        [ -n "$folder" ] || continue
        read -r -p "Found the game in '$folder'. Use it? [Y/n] " answer || return 1
        case $answer in [nN]*) ;; *) GAME_PATH=$folder; return 0 ;; esac
    done 3<<< "$found"

    while true; do
        echo "Paste (or drag in) the folder that contains $GAME_EXE (blank to cancel):"
        # No -r on purpose: dragging a folder into the macOS terminal escapes spaces with backslashes.
        # shellcheck disable=SC2162
        read folder || return 1
        folder=${folder#[\'\"]}; folder=${folder%[\'\"]}
        [ -n "$folder" ] || return 1
        case $folder in '~'*) folder=$HOME${folder#\~} ;; esac
        folder=${folder%"/$GAME_EXE"}
        if [ -f "$folder/$GAME_EXE" ]; then
            GAME_PATH=$(cd "$folder" && pwd) && return 0
        fi
        log WARN "$GAME_EXE was not found in '$folder'. Try again."
    done
}

is_newer() {   # is_newer LATEST INSTALLED
    [ -n "$2" ] || return 0
    local a=${1#[vV]} b=${2#[vV]} i x y
    a=${a%%[-+]*}; b=${b%%[-+]*}
    case $a$b in *[!0-9.]*) [ "$1" != "$2" ]; return ;; esac   # non-numeric tags: any change counts as new
    for i in 1 2 3 4; do
        x=$(echo "$a..." | cut -d. -f"$i"); y=$(echo "$b..." | cut -d. -f"$i")
        x=$((10#${x:-0})); y=$((10#${y:-0}))
        [ "$x" -gt "$y" ] && return 0
        [ "$x" -lt "$y" ] && return 1
    done
    return 1
}

dll_info() {   # dll_info FILE KEY: reads a value (e.g. ProductVersion) from the DLL's version info
    # The text is UTF-16, so each letter is followed by a zero byte. Turn those into '~' to make it greppable.
    # The \001 is the "text value" marker in front of every real entry; other mentions of the key don't have it.
    local key
    key=$(printf '\001~'; printf '%s' "$2" | sed 's/./&~/g')
    LC_ALL=C tr '\000' '~' < "$1" | LC_ALL=C grep -aoE "$key~~(~~)?([A-Za-z0-9. _-]~)+" | head -n 1 |
        sed "s/^$key//" | tr -d '~'
}

fetch() {   # fetch URL: prints the page
    if has curl; then
        curl -fsSL --connect-timeout 15 --max-time 30 -A HachimiUpdater \
            ${GITHUB_TOKEN:+-H "Authorization: Bearer $GITHUB_TOKEN"} "$1"
    else
        wget -qO- --tries=1 --timeout=15 -U HachimiUpdater \
            ${GITHUB_TOKEN:+--header="Authorization: Bearer $GITHUB_TOKEN"} "$1"
    fi
}

sha256() {
    if has sha256sum; then sha256sum < "$1"; else shasum -a 256 < "$1"; fi | cut -d' ' -f1
}

# ---------------------------------------------------------------- main
has curl || has wget || die 'curl or wget is needed. Install one of them first.'

GAME_PATH=$(read_config GamePath)
INSTALLED_VERSION=$(read_config InstalledVersion)

# --- 1. game folder
if [ "$RECONFIGURE" = 1 ] || [ ! -f "$GAME_PATH/$GAME_EXE" ]; then
    [ "$SILENT" = 0 ] || die 'Game folder is not set up yet. Run update-hachimi.sh once by hand first.' 2
    log INFO 'Setup: choose your game folder.'
    ask_game_folder || { log WARN 'No folder chosen. Nothing done.'; exit 2; }
    save_config
    log OK "Game folder saved: $GAME_PATH"
fi
TARGET_PATH="$GAME_PATH/$TARGET_NAME"

# --- 2. latest release
# A scheduled run right after login may start before the network is up, so try a few times.
for try in 1 2 3; do
    RELEASE=$(fetch "https://api.github.com/repos/$REPO/releases/latest") && break
    RELEASE=''
    [ "$try" = 3 ] || sleep 5
done
[ -n "$RELEASE" ] || die 'Could not reach the GitHub API (no network, or the hourly limit was hit).'

# One "key": value per line, then keep the lines that belong to hachimi.dll. This avoids needing jq.
FIELDS=$(printf '%s\n' "$RELEASE" | tr '{},' '[\n*]' | sed 's/^[[:space:]]*//')
TAG=$(printf '%s\n' "$FIELDS" | sed -n 's/^"tag_name": *"\([^"]*\)".*/\1/p' | head -n 1)
ASSET=$(printf '%s\n' "$FIELDS" | awk -v want="\"$ASSET_NAME\"" '/^"name":/ { on = index($0, want) } on')
asset_field() { printf '%s\n' "$ASSET" | sed -n "s/^\"$1\": *\"\{0,1\}\([^\"]*\).*/\1/p" | head -n 1; }
URL=$(asset_field browser_download_url)
SIZE=$(asset_field size | tr -cd '0-9')
EXPECTED_SHA=$(asset_field digest | sed -n 's/^sha256://p')
[ -n "$TAG" ] || die 'GitHub sent an unexpected answer.'
[ -n "$URL" ] || die "Release $TAG has no $ASSET_NAME asset."

# --- 3. compare release version with the installed one (no download unless newer)
#     The installed version is read from cri_mana_vpx.dll itself; config.txt is
#     only used if the DLL has no version info.
INSTALLED=''
if [ -f "$TARGET_PATH" ]; then
    PRODUCT=$(dll_info "$TARGET_PATH" ProductName)
    VERSION=$(dll_info "$TARGET_PATH" ProductVersion)
    case $PRODUCT in
        *Hachimi*|'') INSTALLED=${VERSION:+v${VERSION#[vV]}}; INSTALLED=${INSTALLED:-$INSTALLED_VERSION} ;;
        *) log WARN "$TARGET_NAME in the game folder is not Hachimi, it will be replaced." ;;
    esac
fi

if is_newer "$TAG" "$INSTALLED"; then
    if [ -f "$TARGET_PATH" ]; then
        log INFO "New release: ${INSTALLED:-unknown} -> $TAG"
    else
        log INFO "$TARGET_NAME is missing from the game folder, installing $TAG."
    fi
elif [ "$FORCE" = 1 ]; then
    log INFO "Reinstalling $TAG (--force)."
else
    log OK "Up to date ($INSTALLED, latest is $TAG)."
    exit 0
fi

# --- 4. game must be closed
if has pgrep && pgrep -f "${GAME_EXE%.exe}[.]exe" > /dev/null; then
    log WARN 'The game is running. Will try again next run.'
    exit 3
fi

# --- 5. download: aria2c (fastest: 16 connections), then wget, then curl
TEMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/hachimi.XXXXXX") || die 'Could not create a temporary folder.'
TMP_FILE="$TEMP_DIR/hachimi.dll"

download_with() {
    has "$1" || return 1
    log INFO "Downloading with $1: $URL"
    case $1 in
        aria2c) run aria2c --max-connection-per-server=16 --split=16 --min-split-size=1M \
                    --max-tries=5 --retry-wait=2 --connect-timeout=15 \
                    --allow-overwrite=true --auto-file-renaming=false --file-allocation=none \
                    --console-log-level=warn --summary-interval=0 --download-result=hide \
                    --dir="$TEMP_DIR" --out=hachimi.dll "$URL" ;;
        wget)   run wget --tries=5 --waitretry=2 --timeout=15 -O "$TMP_FILE" "$URL" ;;
        curl)   run curl -fL --retry 5 --retry-delay 2 --connect-timeout 15 -o "$TMP_FILE" "$URL" ;;
    esac && return 0
    log WARN "$1 failed."
    return 1
}

has aria2c || log WARN 'aria2c was not found on PATH, falling back to a single-connection download. Install it for faster updates.'
download_with aria2c || download_with wget || download_with curl || die 'Download failed.'

# --- 6. verify
[ -s "$TMP_FILE" ] || die 'Download produced no file.'
DL_SIZE=$(($(wc -c < "$TMP_FILE")))
[ -z "$SIZE" ] || [ "$DL_SIZE" = "$SIZE" ] || die "Size mismatch: got $DL_SIZE bytes, expected $SIZE."
if [ -n "$EXPECTED_SHA" ]; then
    DL_SHA=$(sha256 "$TMP_FILE")
    [ "$DL_SHA" = "$EXPECTED_SHA" ] || die "SHA-256 mismatch. Expected $EXPECTED_SHA, got $DL_SHA."
    log OK 'SHA-256 verified against GitHub.'
fi

# --- 7. install (keep a backup of the previous DLL)
if [ -f "$TARGET_PATH" ]; then
    cp -f "$TARGET_PATH" "$TARGET_PATH.bak" || die "Could not back up $TARGET_PATH."
fi
# Copy next to the target first, so a full disk can't leave a half-written DLL behind.
if ! { cp -f "$TMP_FILE" "$TARGET_PATH.new" && mv -f "$TARGET_PATH.new" "$TARGET_PATH"; }; then
    die "Could not write to $GAME_PATH."
fi

INSTALLED_VERSION=$TAG
save_config
log OK "Installed Hachimi-Edge $TAG as $TARGET_PATH"
