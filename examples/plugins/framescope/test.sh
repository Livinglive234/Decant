#!/bin/sh
# Decant runs this with "button", the app ID, the row ID and the button's index, 0 for the first.
# It also sets DECANT_APPID, DECANT_COMPATDATA, DECANT_TOOL and DECANT_TARGET.
echo "test.sh: $*, program: ${DECANT_TARGET:-none}"
osascript -e 'display dialog "Hello World" with title "Test" buttons {"OK"} default button "OK"' > /dev/null
