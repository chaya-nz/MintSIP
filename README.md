# MintSIP

A simple, native softphone for the Mac. Connect your VoIP phone account and make and receive calls
from a familiar keypad, with your contacts on speed-dial keys beside it.

Written in Swift and SwiftUI on top of the [PJSIP](https://www.pjsip.org) SIP engine. Free and open source
under the GNU GPL v3.

![MintSIP with the keypad and contacts](docs/screenshot.jpg)

- **Requires:** macOS 26 Tahoe or later, Apple silicon
- **Privacy:** no account with us, no analytics, no telemetry. MintSIP only talks to your phone provider.
- **Distribution:** a drag-to-Applications installer from [Releases](https://github.com/chaya-nz/MintSIP/releases/latest). Not sandboxed, not on the Mac App Store.

## Features

- **Easy setup.** Paste the welcome email or settings page your provider gave you and MintSIP fills in the
  account for you, then tells you in plain English if something isn't right.
- **Keypad and recents.** Dial numbers or SIP addresses, redial, and see missed, incoming and outgoing calls.
- **Contacts as speed-dial keys,** with presence lights, favourites and CSV import/export.
- **Call controls.** Hold, mute, transfer (blind or attended), merge calls into a conference, and record calls to WAV.
- **Desk-phone keys.** Do Not Disturb, Away, Auto Answer and Call Forwarding, each with a status light.
- **Line quality warning** when packet loss or jitter makes a call sound bad.
- **Phone links.** `sip:`, `tel:` and `callto:` links open in MintSIP and dial.
- **Troubleshooting tools.** An optional SIP log and one-click packet capture to a `.pcap` file for Wireshark.
- **Menu bar extra** for status and Do Not Disturb.

MintSIP deliberately does voice calls only. There is no chat or messaging, so it doesn't compete with the
messaging apps you already use.

## Install

1. Download `MintSIP-x.y.z.dmg` from the [latest release](https://github.com/chaya-nz/MintSIP/releases/latest).
2. Open it and drag MintSIP to Applications.
3. Open MintSIP. The first time, macOS will stop it (see below).
4. Allow microphone access when asked.

### "MintSIP Not Opened": the macOS security warning

The first time you open MintSIP, macOS shows a message like this:

> **"MintSIP" Not Opened**
> Apple could not verify "MintSIP" is free of malware that may harm your Mac or compromise your privacy.

The MintSIP 1.0.0 download isn't notarized by Apple. Only choose **Open Anyway** if you downloaded it
from the [official MintSIP GitHub release](https://github.com/chaya-nz/MintSIP/releases/tag/v1.0.0)
and you trust the source. If you're unsure where it came from, don't open it.

If you decide to continue:

1. Click **Done**.
2. Open **System Settings › Privacy & Security** and scroll down to the **Security** section.
3. Next to *"MintSIP" was blocked to protect your Mac*, click **Open Anyway**, and enter your Mac password
   if asked.
4. Open MintSIP again and click **Open Anyway** in the box that appears.

You only need to do this once. The **Open Anyway** button only shows for about an hour after macOS blocks
the app, so if it isn't there, open MintSIP again and then check.

You'll also be asked to let MintSIP use the **microphone**, which it needs for calls, and the first time
you save an account, macOS may ask to let MintSIP use your **Keychain**, where your SIP password is stored.
Click **Allow** (or **Always Allow**) for both.

## Setting up your account

On first launch MintSIP walks you through it:

1. Find the SIP details from your provider (usually a welcome email, or a "SIP settings" page in their portal).
2. Copy and paste them into the box. MintSIP recognises the usual labels (username, user ID, extension,
   password, secret, server, registrar, domain, proxy, and `sip:user@host` addresses).
3. Check the boxes and press **Connect**.

If it can't connect, MintSIP explains why (wrong password, unknown username, server unreachable) and can
retry over TCP or TLS for networks that block the standard method. Every SIP option is still available under
**MintSIP › All Account Settings…** for people who need them.

## Security

- **Secure (TLS) connections** check the server's certificate against the Mac's trusted root certificates,
  and that it matches the server address. If it doesn't, MintSIP refuses to connect and says so, rather
  than reporting a password problem.
- **Media encryption (SRTP)** is only available with a TLS connection, because its keys travel in the
  signalling. Over UDP or TCP they'd be readable by anyone on the network.
- **Packet capture** records only SIP, MintSIP's call-audio ports and traffic to your provider's server,
  and stops by itself if MintSIP quits or crashes.

## Your data

| What | Where |
|---|---|
| Settings, contacts, call history | `~/Library/Application Support/MintSIP/` (JSON) |
| SIP password | macOS Keychain |
| Call recordings | `~/Music/MintSIP/` (changeable in Settings) |
| Packet captures | `~/Library/Application Support/MintSIP/Captures/` |

## Build from source

Requires Xcode 26 or later (Swift 6.2) and [Homebrew](https://brew.sh).

```bash
brew install pjproject      # also installs OpenSSL
swift test                  # parser and dial-plan tests
swift run MintSIP           # debug run
./build-app.sh              # dist/MintSIP.app and dist/MintSIP-1.0.0.dmg
```

PJSIP and OpenSSL are linked statically, so the built app runs on Macs without Homebrew.

`build-app.sh` signs ad hoc. To sign and notarize with your own Developer ID:

```bash
xcrun notarytool store-credentials <profile> --apple-id <you@example.com> --team-id <TEAMID>   # once
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" NOTARY_PROFILE=<profile> ./build-app.sh
```

That signs with the hardened runtime (see `Resources/MintSIP.entitlements`), submits the DMG to Apple, and staples
the result, so the app opens on other Macs without a warning.

The sounds and icon are generated, not drawn: `swift tools/make-sounds.swift Resources` and
`swift tools/make-icon.swift Resources/AppIcon.iconset && iconutil -c icns Resources/AppIcon.iconset`.

## Screenshots and demo mode

Screenshots use made-up sample data, never a real account:

```bash
swift tools/make-demo.swift          # add "dark" for dark mode
MINTSIP_DEMO=1 dist/MintSIP.app/Contents/MacOS/MintSIP      # or MINTSIP_DEMO=call for a call in progress
```

Demo mode reads `~/Library/Application Support/MintSIP Demo` and never connects to a server.

## Project layout

| Path | What it does |
|---|---|
| `Sources/CPJSIP/` | A small C layer over pjsua: accounts, calls, audio devices, recording, presence |
| `Sources/MintSIP/AppModel.swift` | App state and SIP event handling |
| `Sources/MintSIP/SetupWizard.swift`, `SetupParser.swift` | Guided setup and the paste parser |
| `Sources/MintSIP/MainView.swift`, `TabViews.swift` | Main window: sidebar, calls, keypad, recents, contacts |
| `Sources/MintSIP/SettingsViews.swift` | Settings window and full account editor |
| `Sources/MintSIP/PacketCapture.swift` | tcpdump-based SIP/RTP capture |
| `Tests/MintSIPTests/` | Unit tests |
| `tools/` | Icon, sound and demo-data generators |

## License

MintSIP is free software: you can redistribute it and/or modify it under the terms of the
[GNU General Public License](LICENSE) as published by the Free Software Foundation, either version 3 of the
License, or (at your option) any later version. It's GPL because the PJSIP engine it's built on is GPL; see
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

## Inspired by

[MicroSIP](https://www.microsip.org), the lightweight softphone for Windows, rebuilt independently for the Mac.
