# Connect IQ Store listing

Submitted 2026-12-06 as version 1.0.0 by developer "gerasghulyan":
https://apps.garmin.com/apps/0c34764d-3eb6-4c95-80f9-f0a07d953f0c

To release an update: raise the version, build the package below with the **same developer key**,
then on that page choose "Upload New Version".

## App name
Tesla Key

## Category
Tools

## Short description
Unlock, lock and drive your Tesla from your watch over Bluetooth — no phone, internet or Tesla account needed.

## Description
Your watch becomes a Bluetooth key for your Tesla. It talks to the car directly, the same way the Tesla phone key does, so it works when your phone's battery is dead or your phone is at home.

• START unlocks, UP locks
• Open trunk, open frunk, keyless drive, car status (locked, doors and trunks open)
• Several cars on one watch
• No phone, internet connection, Tesla account or third-party server involved

PAIRING: sit in the car with your key card, add the car with its VIN, and tap the card on the console when the watch asks. The watch creates its own key, which never leaves the watch; the car accepts it like a new phone key. You can remove it in the car under Controls → Locks.

Open the app a few seconds before you need it: it connects in the background, so a press takes 1–2 seconds. Connect IQ apps can't keep Bluetooth running in the background, so it is not hands-free like the phone key.

Tested on Instinct 3 Solar with a 2023 Model Y. Other Teslas using the same Bluetooth key protocol should work but are untested.

Open source (MIT): https://github.com/gerasghulyan/garmin-tesla-key

Unofficial: not affiliated with or endorsed by Tesla, Inc. Keep your key card as a backup.

## What's new
First release.

## Privacy
The app sends no data anywhere. It stores the car list, its own key and session state on the watch only, and communicates only with your car over Bluetooth.

## Support / website
https://github.com/gerasghulyan/garmin-tesla-key

## Permissions
Bluetooth Low Energy — to talk to the car.

## Files
- Package: bin/TeslaKey.iq (build: `monkeyc -e -f monkey.jungle -o bin/TeslaKey.iq -y ~/.garmin/developer_key.der -r`)
- Cover: store/cover.png (500×500)
- Screenshots: store/screen-home.png, store/screen-unlocked.png, store/screen-drive.png (352×352, the 176×176 screen at 2×); store/device-*.png (on the watch)
