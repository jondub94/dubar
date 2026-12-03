#!/bin/bash
# Double-click in Finder. First time: right-click > Open if macOS warns about an unidentified developer.
cd "$(dirname "$0")" || exit 1
bash ./mac-linux/dubar.sh --lang en "$@"
echo ""; read -n1 -r -p "  Press any key to close..."
