#!/bin/bash
# Dubbelklicka i Finder. Första gången: högerklicka > Öppna om macOS varnar för okänd utvecklare.
# Kollar en telefon som sitter i USB (Android, GrapheneOS eller iPhone). Läser bara av den, ändrar ingenting.
cd "$(dirname "$0")" || exit 1
bash ./phone/dubar-phone.sh --lang sv "$@"
echo ""; read -n1 -r -p "  Tryck på valfri tangent för att stänga..."
