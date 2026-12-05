#!/bin/bash
# SUDO_ASKPASS helper: shows a macOS password dialog, prints the password on stdout.
# Exits non-zero if the user cancels.
pw=$(/usr/bin/osascript \
  -e 'display dialog "Software Migrator needs your administrator password to install software." default answer "" with hidden answer with title "Software Migrator" with icon caution' \
  -e 'text returned of result' 2>/dev/null) || exit 1
printf '%s\n' "$pw"
