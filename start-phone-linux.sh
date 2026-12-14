#!/bin/bash
# Run: bash start-phone-linux.sh   (the phone must be on USB; Android needs adb, iPhone needs libimobiledevice)
bash "$(dirname "$0")/phone/dubar-phone.sh" --lang en "$@"
