#!/usr/bin/env bash
# Linux/macOS version of Install-Schedule.ps1: runs update-hachimi.sh silently
# at login and every N hours (systemd on Linux, launchd on macOS). No root needed.
#
#   --hours N   How often to check, 1 to 23. Default 12.
#   --remove    Delete the schedule.

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 1
UPDATER="$SCRIPT_DIR/update-hachimi.sh"
HOURS=12; REMOVE=0

while [ $# -gt 0 ]; do
    case $1 in
        --hours)  HOURS=$2; [ $# -gt 1 ] && shift ;;
        --remove) REMOVE=1 ;;
        *) echo "Usage: $(basename "$0") [--hours N] [--remove]"; exit 1 ;;
    esac
    shift
done
case $HOURS in
    [1-9]|1[0-9]|2[0-3]) ;;
    *) echo '--hours must be a number from 1 to 23.'; exit 1 ;;
esac
if [ "$REMOVE" = 0 ] && [ ! -f "$SCRIPT_DIR/config.txt" ]; then
    echo 'Run update-hachimi.sh once first so it can ask for your game folder.'
    exit 1
fi

if [ "$(uname)" = Darwin ]; then
    # ------------------------------------------------------------ macOS: launchd
    AGENTS="$HOME/Library/LaunchAgents"
    PLIST="$AGENTS/hachimi-edge-updater.plist"
    [ -f "$PLIST" ] && launchctl unload "$PLIST" 2> /dev/null
    if [ "$REMOVE" = 1 ]; then
        rm -f "$AGENTS/hachimi-edge-updater.plist"
        echo 'Schedule removed.'
        exit 0
    fi

    XML_PATH=$(printf '%s' "$UPDATER" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g')
    mkdir -p "$AGENTS"
    cat > "$PLIST" << PLIST_END || exit 1
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>hachimi-edge-updater</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/bash</string>
        <string>$XML_PATH</string>
        <string>--silent</string>
    </array>
    <key>RunAtLoad</key><true/>
    <key>StartInterval</key><integer>$((HOURS * 3600))</integer>
</dict>
</plist>
PLIST_END
    launchctl load "$PLIST" || exit 1
else
    # ------------------------------------------------------------ Linux: systemd user timer
    UNIT_DIR="$HOME/.config/systemd/user"
    if ! systemctl --user show-environment > /dev/null 2>&1; then
        echo 'systemd is not available here. Use "crontab -e" and add (or remove) this line instead:'
        echo "0 */$HOURS * * * /bin/bash '$UPDATER' --silent"
        exit 1
    fi
    if [ "$REMOVE" = 1 ]; then
        systemctl --user disable --now hachimi-edge-updater.timer 2> /dev/null
        rm -f "$UNIT_DIR/hachimi-edge-updater.service" "$UNIT_DIR/hachimi-edge-updater.timer"
        systemctl --user daemon-reload
        echo 'Schedule removed.'
        exit 0
    fi

    # % $ \ and " have a special meaning in unit files
    UNIT_PATH=$(printf '%s' "$UPDATER" | sed 's/[\\"]/\\&/g; s/%/%%/g; s/\$/$$/g')
    mkdir -p "$UNIT_DIR"
    cat > "$UNIT_DIR/hachimi-edge-updater.service" << UNIT_END || exit 1
[Unit]
Description=Hachimi-Edge Updater

[Service]
Type=oneshot
ExecStart=/bin/bash "$UNIT_PATH" --silent
# 3 = the game is running, which is not an error
SuccessExitStatus=3
UNIT_END
    # Persistent: a check missed while the computer was off runs as soon as it is back.
    cat > "$UNIT_DIR/hachimi-edge-updater.timer" << UNIT_END || exit 1
[Unit]
Description=Hachimi-Edge Updater schedule

[Timer]
OnStartupSec=1min
OnCalendar=*-*-* 0/$HOURS:00:00
Persistent=true

[Install]
WantedBy=timers.target
UNIT_END
    if ! { systemctl --user daemon-reload && systemctl --user enable hachimi-edge-updater.timer &&
           systemctl --user restart hachimi-edge-updater.timer; }; then
        exit 1
    fi
fi

echo "Schedule installed: at login and every $HOURS hour(s)."
echo "Log file: $SCRIPT_DIR/updater.log"
