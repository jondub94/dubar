#!/bin/bash
# Dubbelklicka i Finder. Första gången: högerklicka > Öppna om macOS varnar för okänd utvecklare.
cd "$(dirname "$0")" || exit 1
bash ./mac-linux/dubar.sh --lang sv "$@"
echo ""; read -n1 -r -p "  Tryck på valfri tangent för att stänga..."
