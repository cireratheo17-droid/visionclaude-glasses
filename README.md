# VisionClaude — Glasses Edition

> **On Windows / no Mac?** Follow [WINDOWS.md](WINDOWS.md): cloud-built iPhone app + Sideloadly, Claude runs on your PC, and Tailscale lets you use it anywhere (cellular too).

**Talk to Claude through your Meta Ray-Ban glasses. Claude sees what you see and answers in your ear.**

The glasses' camera and mic go to an iPhone app, the iPhone sends them to a live **Claude Code** session on your Mac, and Claude's reply plays back through the glasses' speakers. Because it's your own Claude Code session, Claude has every MCP tool and skill you've set up.

```
Glasses ──Bluetooth──▶ iPhone app ──home Wi-Fi──▶ Claude Code on your Mac
 (camera + mic)        (VisionClaude)              (your tools + skills)
     ▲                                                     │
     └─────────────── spoken reply ◀──────────────────────┘
```

This is a fixed and updated version of [VisionClaude](https://github.com/mrdulasolutions/visionclaude) by [@mrdulasolutions](https://github.com/mrdulasolutions) (MIT). The original no longer builds against Meta's current glasses SDK, so the glasses code was rewritten and a lot of bugs were fixed along the way. Tested end to end on **Ray-Ban Meta Gen 2** (no display).

---

## What's fixed in this version

- **Works with Meta's current glasses SDK (Wearables Device Access Toolkit 1.1).** The original targeted pre-1.0 versions whose camera API has since been renamed and restructured.
- **Developer Mode works without registering an app with Meta.** Uses Meta's documented development setup (`MetaAppID` = `0`), so you can test on your own glasses without the Wearables Developer Center.
- **Works with a free Apple ID.** Video streams over Bluetooth Classic, so no paid Apple Developer account is needed. A paid account can switch on Wi-Fi video with one setting, at the glasses' full 720×1280 resolution.
- **No more "Device unavailable" loop.** The app kept reconfiguring the Bluetooth audio while the glasses session started, which made the glasses refuse to connect. Audio is now set up once and allowed to settle first, as Meta's docs require.
- **No race on startup.** The session waits until the SDK has actually found your glasses (the original failed with `noEligibleDevice`).
- **Automatic retries,** clear error messages (firmware update needed, power-cycle the glasses), and the camera source is remembered between launches.
- **No launch crash.** The original had the author's computer name hard-coded as the server and force-unwrapped it. The host now starts blank, and pasted values like `http://192.168.1.20:18790/` are cleaned up.
- **Security fixes on the Mac server.** The channel token could be read by any device on your Wi-Fi by faking a `Host: localhost` header. That's fixed, the files endpoint now requires the token, and the iMessage endpoint sanitizes recipients.
- **No one else's secrets or settings.** The original repo shipped the author's Claude Code permissions file and MCP config (including a live API key). None of that is here; your own settings live in files git ignores.
- **One setup script** that checks your tools, finds your Apple Team ID, generates the Xcode project, sets up Claude Code, and can install the app on your iPhone.

---

## What you need

| | |
|---|---|
| **Mac** | Xcode **26.4 or later** (needs macOS 26.2+). Homebrew. |
| **Claude Code** | Installed and signed in: [claude.com/claude-code](https://claude.com/claude-code) |
| **iPhone** | iOS 17.2+, plus a USB cable that carries data (not charge-only) |
| **Glasses** | Ray-Ban Meta (Gen 1 or Gen 2), Ray-Ban Meta Optics, Oakley Meta HSTN or Vanguard, or Meta Ray-Ban Display. Glasses firmware **V130+**, Meta AI app **V292+** (Meta's minimums for SDK 1.1). Only Gen 2 has been tested. |
| **Apple ID** | A free one works. See [Free vs paid Apple account](#free-vs-paid-apple-account). |

`setup.sh` installs Bun and XcodeGen for you if they're missing.

---

## Setup

### 1. Mac

```bash
git clone https://github.com/nathanbolda/visionclaude-glasses.git
cd visionclaude-glasses
./setup.sh
```

Before running it, open Xcode once (accept the license and install the iOS platform) and sign in under **Xcode → Settings → Accounts**. The script asks for:
- **Your Apple Team ID.** It offers the one it finds in your keychain.
- **A bundle ID** unique to you, like `com.yourname.visionclaude`.
- **Whether you have a paid Apple Developer account.**

Your answers go in `ClaudeVision/ios/Config/Local.xcconfig`, which never gets committed.

### 2. iPhone

1. Plug the iPhone in, unlock it, and tap **Trust**.
2. Turn on **Developer Mode** (Settings → Privacy & Security → Developer Mode). The phone restarts.
3. Re-run `./setup.sh` and say yes to installing the app (or open `ClaudeVision/ios/ClaudeVision.xcodeproj` in Xcode and press Run).
4. First launch only: on the iPhone, go to Settings → General → **VPN & Device Management**, tap your Apple ID, then **Trust**.

### 3. Meta AI app and glasses

1. In Meta AI: **Settings → App Info → tap the app version 5 times**, then turn on **Developer Mode** for your glasses.
2. Power-cycle the glasses with the **power switch**: off, wait 5 seconds, on.

> **Heads-up:** starting December 9, 2026, Meta requires a verified developer account (business or ID verification at [wearables.developer.meta.com](https://wearables.developer.meta.com/)) and a designated test account before Developer Mode can be used.

### 4. Connect

1. On the Mac, run **`./start.sh`**. Accept Claude Code's development-channel prompt, and if macOS asks, allow **bun** to accept incoming connections. The dashboard opens at **http://localhost:18790** and shows your Mac's IP and token.
2. In the app's **Settings**, enter:
   - **Host:** your Mac's IP
   - **Port:** `18790`
   - **Channel Token:** from the dashboard
   
   Tap **Connect** and allow **Local Network** access. You should get a green dot.
3. Tap **Connect Glasses via Meta AI** and approve in Meta AI.
4. Set **Camera Source → Meta Ray-Ban**. The first time, Meta AI asks for camera permission. Wear the glasses with the arms unfolded.

Now look at something and say *"What am I looking at?"*

---

## Using it

- **No button.** The app listens all the time. When you pause for about a second and a half, it sends what you said plus what the glasses see.
- **Tap the phone screen** to interrupt Claude mid-sentence.
- **"Hey Meta" and the glasses' button still go to Meta AI,** not Claude.
- **Claude still asks permission on your Mac** before doing anything beyond replying. Only VisionClaude's own reply tools are pre-approved (`session/.claude/settings.local.json`). Keep the terminal visible.

## Free vs paid Apple account

| | Free Apple ID (Personal Team) | Paid Apple Developer Program ($99/yr) |
|---|---|---|
| Glasses video | Bluetooth Classic, 504×896 at 15 fps (plenty: Claude samples about 1 frame per second) | Wi-Fi, full 720×1280 at 30 fps (sharper for reading small text) |
| App keeps working for | **7 days**, then re-run `./setup.sh` with the iPhone plugged in (about a minute, settings are kept) | 1 year |
| Setup | Default | Answer "yes" to the paid-account question in `./setup.sh` |

Apple only grants the Hotspot and Wi-Fi Info capabilities that Meta's SDK uses for Wi-Fi video to paid teams.

## Limitations

- **Home only, as set up.** The iPhone must be on the same Wi-Fi as the Mac, and the Mac must be awake with `./start.sh` running. Using it elsewhere needs a private VPN back to your network (for example Tailscale). Don't expose port 18790 to the internet; the connection isn't encrypted.
- **The app has to be open on screen.** Video pauses when it's in the background.
- **It's a developer setup** built on Meta's developer toolkit and Claude Code's development channels, not an App Store app.

## Troubleshooting

| Problem | Fix |
|---|---|
| "Device unavailable" / "session keeps stopping" | Turn the glasses off and on **with the power switch**, then reselect Meta Ray-Ban. |
| Registration fails | Check Developer Mode is still on in Meta AI (updates can turn it off). Meta AI keeps only one Developer Mode app at a time. |
| Stuck on "Connecting…" to the Mac | Host must be your Mac's IP, not `localhost`. Same Wi-Fi network. Allow Local Network for VisionClaude (iPhone Settings → Privacy → Local Network). Allow bun in the macOS firewall. |
| iPhone not found by `setup.sh` / Xcode | Use a data cable, unlock the phone, tap Trust, turn on Developer Mode. |
| "Personal development teams do not support the Hotspot…" | You turned on Wi-Fi video with a free Apple ID. Re-run `./setup.sh` and answer "no" to the paid-account question. |
| App stops opening after a week | Free Apple ID signing expired. Plug in and re-run `./setup.sh`. |
| "Glasses firmware update required" | Update the glasses in Meta AI (needs V130+). |

---

## How it's put together

```
ClaudeVision/
├── channel/      Mac side: MCP channel server + WebSocket + dashboard (Bun)
├── ios/          iPhone app (SwiftUI) — generated with XcodeGen from project.yml
│   └── Config/   Base.xcconfig (defaults) + your Local.xcconfig (ignored)
└── server/       Gateway Mode (standalone, uses an Anthropic API key) — unchanged from the original, not tested here
setup.sh          one-time setup
start.sh          starts Claude Code with the VisionClaude channel
```

See [ARCHITECTURE.md](ARCHITECTURE.md) for details.

## Security notes

- The channel server listens on your local network so the phone can reach it. Every endpoint except `/health` and `/local-ip` needs the token, which is stored at `~/.claude/channels/visionclaude/.channel-token` (owner-only).
- `start.sh` runs with normal approval prompts. Running Claude Code with permission checks bypassed would let anyone who has your token (or can talk near your glasses) act on your Mac without asking. Not recommended.

## License and credits

MIT. Based on [VisionClaude](https://github.com/mrdulasolutions/visionclaude) by [@mrdulasolutions](https://github.com/mrdulasolutions). Uses Meta's [Wearables Device Access Toolkit](https://github.com/meta/meta-wearables-dat-ios). By using it you agree to the [Meta Wearables Developer Terms](https://wearables.developer.meta.com/terms) and [Acceptable Use Policy](https://wearables.developer.meta.com/acceptable-use-policy).

Not affiliated with, endorsed by, or connected to Anthropic, PBC or Meta Platforms, Inc. Claude is a trademark of Anthropic. Meta and Ray-Ban are trademarks of their owners.
