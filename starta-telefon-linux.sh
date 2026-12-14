#!/bin/bash
# Kör: bash starta-telefon-linux.sh   (telefonen ska sitta i USB; Android behöver adb, iPhone behöver libimobiledevice)
bash "$(dirname "$0")/phone/dubar-phone.sh" --lang sv "$@"
