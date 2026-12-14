#!/bin/bash
# Double-click in Finder. First time: right-click > Open if macOS warns about an unidentified developer.
# Checks a phone cabled by USB (Android, GrapheneOS or iPhone). It only reads the phone and changes nothing.
cd "$(dirname "$0")" || exit 1
bash ./phone/dubar-phone.sh --lang en "$@"
echo ""; read -n1 -r -p "  Press any key to close..."
