#!/bin/zsh
# Builds LockWatch and installs it to /Applications, then opens it.
# Your settings live in ~/Library/Application Support/LockWatch and are kept across reinstalls.
set -e
cd "$(dirname "$0")"

if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "Swift isn't installed. Run:  xcode-select --install   then run this script again."
  exit 1
fi

./build.sh

echo "Installing to /Applications…"
pkill -x LockWatch 2>/dev/null || true
# remove the old script-based version if present
launchctl bootout "gui/$(id -u)/local.lockwatch" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/local.lockwatch.plist"
rm -rf "$HOME/Applications/LockWatch.app"

rm -rf /Applications/LockWatch.app
cp -R build/LockWatch.app /Applications/LockWatch.app
open /Applications/LockWatch.app
echo
echo "✅ LockWatch is running — look for the lock icon in your menu bar."
echo "   Allow Camera and Location when asked, then fill in Settings."
