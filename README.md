# Tesla Key for Garmin Instinct 3 Solar

> **Unofficial.** Not affiliated with, endorsed by or supported by Tesla, Inc. or Garmin Ltd.
> "Tesla" and "Garmin" are their owners' trademarks. This is a car key: use it at your own risk,
> keep your key card or phone key as a backup, and read [Security notes](#security-notes).

<p align="center">
  <img src="docs/tesla-key-home.png" alt="Tesla Key home screen: START unlocks, UP locks" width="300">
  <img src="docs/tesla-key-unlocked.png" alt="Tesla Key after unlocking: OK, Unlocked" width="300">
</p>
<p align="center"><sub>The app's screens on an Instinct 3 Solar, rendered from its layout with Garmin's own fonts.</sub></p>

A Connect IQ watch app that turns the watch into a Bluetooth key for a Tesla.
It talks to the car directly, the same way the Tesla phone key does, so it works
when your phone is off or dead. No phone, internet, Tesla account or third-party
server is involved.

Features: unlock (one press), lock, open trunk, open frunk, keyless drive,
lock/door status, and several cars per watch.

## Why this exists

A Tesla's everyday key is the phone. When the phone's battery dies, you're left with the key
card in your wallet. A Garmin watch is already on your wrist and its battery lasts weeks, so it
makes a good backup key, and with it, a good everyday key.

Watch apps that do this exist, but they are closed source. A car key is exactly the kind of
software you should be able to read before you trust it, so this one is open: it implements
Tesla's published protocol, every message it builds is checked against Tesla's own reference
code (`tools/vehicle-check`), and the watch keeps its private key to itself. No phone, internet
connection, Tesla account or third-party server is involved.

## How it works

![The watch talks to the car directly over Bluetooth; no phone, internet or Tesla servers are involved](docs/how-it-works.svg)

The app implements Tesla's published vehicle-command protocol
([teslamotors/vehicle-command](https://github.com/teslamotors/vehicle-command),
`pkg/protocol/protocol.md`) for the car's vehicle-security domain (VCSEC):

1. The watch creates its own P-256 key pair. The private key never leaves the watch.
2. Pairing: the watch asks the car to add its public key, and you approve by tapping
   your Tesla key card on the console. This is the same flow Tesla uses for phone keys.
3. Each command: the watch connects over BLE, does an ECDH handshake (authenticated
   with HMAC-SHA256), and sends the command encrypted with AES-128-GCM, bound to your
   VIN, a counter and a 5-second expiry. The car's replies are authenticated the same way.

Code map:

| File | Purpose |
|---|---|
| `source/Tesla.mc` | Protocol messages, handshake verification, response decryption |
| `source/Crypto.mc` | SHA/HMAC wrappers and AES-GCM (CTR + GHASH over the watch's AES) |
| `source/Ecc.mc` | P-256 ECDH, with automatic detection of Connect IQ's key byte order |
| `source/BleLink.mc` | BLE scan/connect, 20-byte chunked writes, message framing |
| `source/KeyController.mc` | Runs one operation end to end, including retries and pairing |
| `source/KeyStore.mc` | Watch key, calibration and car list in app storage |
| `source/SelfTest.mc` | Known-answer tests, also runnable on the watch |

## Build

Requirements: the Connect IQ SDK (`brew install --cask connectiq connectiq-sdk-manager`),
the **Instinct 3 Solar** device files from SDK Manager, and a developer key:

```sh
openssl genrsa -out ~/.garmin/developer_key.pem 4096
openssl pkcs8 -topk8 -inform PEM -outform DER -in ~/.garmin/developer_key.pem \
    -out ~/.garmin/developer_key.der -nocrypt
```

Build:

```sh
SDK="$(cat ~/Library/Application\ Support/Garmin/ConnectIQ/current-sdk.cfg)/bin"
"$SDK/monkeyc" -d instinct3solar45mm -f monkey.jungle -o bin/TeslaKey.prg \
    -y ~/.garmin/developer_key.der -r
```

Keep `developer_key.der` safe. Reinstall later builds with the same key.

## Install on the watch

The watch connects over MTP, not as a drive. `tools/watch-usb/install.sh` copies the app with
libmtp (`brew install libmtp`) and keeps macOS' camera services and Garmin Express off the watch
while it works:

```sh
tools/watch-usb/install.sh app     # copies bin/TeslaKey.prg to GARMIN/APPS
```

Then unplug: the watch installs the app on disconnect, as **Tesla Key**. The car, its pairing
and the saved session survive app updates and watch software updates; a factory reset or
deleting the app loses them (pair again). [OpenMTP](https://openmtp.ganeshrvel.com/) works as
a manual alternative: copy `bin/TeslaKey.prg` into `GARMIN/APPS/`.

USB troubleshooting:
- Never interrupt a running copy: that jams the watch's MTP service until it is unplugged.
- Watch in "Garmin mode" (USB product id 3 instead of 0x51e9) after a restart: replug it, or
  open Garmin Express once.

## First use

1. Open **Tesla Key**, press DOWN, choose **Self-test**. All checks must pass. This
   verifies the watch's own crypto against Tesla's published test vectors.
2. Sit in the car with your key card. Press START (or DOWN → Cars & pairing → Add car).
3. Enter the VIN: UP/DOWN change the character, START accepts it, BACK deletes.
4. Choose the key role. **Driver** is recommended: it can do everything this app does
   but cannot add or remove other keys.
5. Choose a name, then press START to begin pairing.
6. Tap your key card on the console when the watch asks. Confirm on the car screen
   if asked. The watch shows **Paired**.

Repeat for a second car (DOWN → Cars & pairing → Add car). Pick the default car in
the car's menu. Switch the active car with DOWN → Switch car.

## Daily use

- Open the app a few seconds before you need it: it connects in the background.
- **START** unlocks, **UP** locks, **DOWN** opens: Open trunk, Open frunk (asks to confirm,
  the frunk can't be closed remotely), Keyless drive (drive without a phone key for about
  2 minutes), Car status, Switch car, Cars & pairing, Self-test, Bluetooth scan.
- Lock, unlock, drive and status retry on their own (up to 3 connections); trunk and frunk
  don't, because a repeat could close what just opened. "Unlock sent" means the command went
  out but the car's reply was unreadable: check the car.

You need to be within Bluetooth range of the car (a few metres). The phone key is faster
because it stays connected; Connect IQ apps can't keep Bluetooth running in the background.

## Why it is built this way (findings from testing on an Instinct 3 Solar + 2023 Model Y)

- **The car's Bluetooth name never shows up** in Connect IQ scans (Tesla's own client scans
  actively; Connect IQ apparently doesn't get the scan response). The app connects to devices
  that advertise like a Tesla (key service or iBeacon frame), strongest first, and accepts
  only one whose handshake matches the car key pinned at pairing.
- **Connect IQ writes 20-byte chunks.** With write-with-response each takes ~0.75 s, so
  commands took 5-8 s and Tesla's 5 s command lifetime expired on the way. The app uses
  write-without-response (~0.1 s per message; refused writes are retried after 60 ms) and a
  20 s command lifetime, falling back to 5 s if the car answers TIME_TO_LIVE_TOO_LONG.
  Both modes are learned once and stored (`writeMode`, `rxMode` in app storage).
- **Replies** arrive as notifications (several chunks per interval) when the car sends them,
  else indications (~0.5 s per chunk); learned the same way.
- **Sessions are reused** (Tesla's "caching session state"): the handshake runs only when
  the car rejects the cached epoch/counter, which it answers with fresh session info.
- **The car broadcasts** a message every 1-2 s to connected keys; with 20-byte chunks it can
  interleave with a reply. Such garbled replies are detected and reported as "sent".
- **Reply timeouts start after the last chunk is written**, not when sending starts.

## Logs

Side-loaded apps write `System.println` output to `GARMIN/APPS/LOGS/TESLAKEY.TXT` when that file
exists. The app logs scan results, connection steps, every message to and from the car
(encrypted or public; never keys) and each decision:

```sh
tools/watch-usb/install.sh log-reset   # create an empty log (turns logging on)
tools/watch-usb/install.sh log-get     # after testing: save it to ./watch-log.txt
tools/watch-usb/install.sh log-off     # delete it: logging stops
```

Logs contain your car's public key, its Bluetooth name, lock state and the end of its VIN:
redact them before sharing (for example in an issue).


## Security notes

- The car only accepts commands signed with a key you approved with your key card.
  The app pins each car's public key when pairing completes and afterwards refuses
  to talk to a different key. Pair while sitting in your own car: during that one
  step the watch trusts whichever device answers to your car's Bluetooth name.
- Command results are verified when the car signs its reply (firmware 2024.38 and
  later). Older firmware replies unsigned; the watch then says so on the result screen.
- **Car status** (locked, doors open) is unauthenticated in Tesla's protocol, so treat
  it as informational. Lock/unlock commands themselves are always authenticated.
- Anyone holding your watch can open the app and unlock the car, as with a key card.
  If the watch is lost, remove its key in the car: **Controls → Locks → Keys**.
- Connect IQ has no secure key storage. Someone with your unlocked watch and a
  computer could copy the app's stored key. Use the Driver role to limit what such a
  copy could do, and remove the key from the car if the watch is lost.
- The car allows about three simultaneous BLE connections (phone keys and fobs
  share them). The app disconnects when a command finishes, and a background connection
  closes after a minute unused.

## Tests

Unit tests (simulator, `fenix7` or `instinct3solar45mm` device):

```sh
"$SDK/monkeyc" -d instinct3solar45mm -f monkey.jungle -o bin/TeslaKey-test.prg \
    -y ~/.garmin/developer_key.der --unit-test
"$SDK/connectiq" &   # start the simulator
"$SDK/monkeydo" bin/TeslaKey-test.prg instinct3solar45mm -t
```

Cross-check against Tesla's implementation (requires Go). Tesla's vehicle-side
`Verifier` checks the exact bytes the watch produces and generates the encrypted
car replies the unit tests decrypt:

```sh
tools/vehicle-check/run.sh
```

## Status and compatibility

Tested on one Garmin Instinct 3 Solar 45mm (software 15.19) with one 2023 Model Y: pairing,
unlock, lock, keyless drive and car status work. Other Garmin models need their device id in
`manifest.xml` and may differ in buttons, screen and Bluetooth behaviour; other Tesla models
and firmware are untested. Issues and pull requests with results from other watches and cars
are welcome.

## Support

Tesla Key is free and open source. If it got you into your car on a dead phone, you can say
thanks with a coffee: [ko-fi.com/gerasghulyan](https://ko-fi.com/gerasghulyan). A ⭐ on GitHub
helps others find it too.

## Credits and licence

- The protocol follows Tesla's open-source
  [vehicle-command](https://github.com/teslamotors/vehicle-command) (Apache-2.0): its protocol
  specification, `.proto` definitions and published test vectors. No code is copied from it;
  `tools/vehicle-check` runs its vehicle-side `Verifier` against this app's messages.
- This project is licensed under the [MIT licence](LICENSE).
