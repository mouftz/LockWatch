#!/bin/zsh
# Removes LockWatch. Add --purge to also delete your settings, photos and log.
pkill -x LockWatch 2>/dev/null || true
launchctl bootout "gui/$(id -u)/local.lockwatch" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/local.lockwatch.plist"
rm -rf /Applications/LockWatch.app "$HOME/Applications/LockWatch.app"
if [[ "$1" == "--purge" ]]; then
  rm -rf "$HOME/Library/Application Support/LockWatch" "$HOME/Library/Logs/LockWatch.log"
  defaults delete io.github.mouftz.LockWatch 2>/dev/null || true
  echo "LockWatch removed, including settings and photos."
else
  echo "LockWatch removed. Settings and photos kept in ~/Library/Application Support/LockWatch (use --purge to delete)."
fi
