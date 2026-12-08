# Architecture

## Data flow (Channel Mode)

```
Meta glasses ──BT Classic or Wi-Fi──▶ iPhone app ──WebSocket (LAN)──▶ channel/server.ts ──MCP (stdio)──▶ Claude Code
  camera frames                        RayBanManager                    ws://<mac-ip>:18790/ws            your session
  mic (Bluetooth HFP)                  SpeechManager (on-device STT)    token required                    tools + skills
                                                                              │
  speakers ◀── Apple TTS / ElevenLabs ◀── reply tool ◀───────────────────────┘
```

1. **Glasses → iPhone.** Meta's Wearables Device Access Toolkit (`MWDATCore`, `MWDATCamera`, v1.1) streams camera frames. Audio uses the glasses as a normal Bluetooth headset (HFP).
2. **iPhone → Mac.** When you pause speaking (`speechPauseThreshold`, default 1.5 s), the app sends the transcript plus the latest JPEG frame (`POST /upload`, multipart) to the channel server.
3. **Mac → Claude.** `channel/server.ts` is an MCP server started by Claude Code (`start.sh` → `claude --dangerously-load-development-channels "server:visionclaude"`). It saves the image to `~/.claude/channels/visionclaude/inbox/` and pushes a channel notification into the running session.
4. **Claude → glasses.** Claude calls the `reply` tool. The server broadcasts it over the WebSocket, optionally with ElevenLabs audio served from `/files/` (token required). Otherwise the phone speaks it with Apple TTS.

## Glasses lifecycle (`ios/ClaudeVision/Services/RayBanManager.swift`)

1. **Register once.** `Wearables.shared.startRegistration()` opens Meta AI. Meta AI calls back via `claudevision://…?metaWearablesAction=register`, handled in `ClaudeVisionApp.onOpenURL`. With Developer Mode on and `MetaAppID = 0`, attestation is skipped.
2. **Wait for a device.** An `AutoDeviceSelector` yields from `activeDeviceStream()`. A session is created only once a device is active; creating one earlier throws `noEligibleDevice`.
3. **Let audio settle.** Wait until the input route is the glasses' HFP mic and has been stable for 2 s. Changing the audio route during session start makes the glasses answer "Device unavailable" until they're power-cycled.
4. **Session → camera → stream.** `createSession` → `start()` → on `.started`, check/request camera permission → `addCamera(config:)` → `camera.stream.start()`.
5. **Retry.** If the session stops on its own, retry up to 4 times (the counter resets after a successful stream), then show the power-cycle hint.

## Transport choice

Meta's SDK uses Wi-Fi for camera streaming only when the app has the Hotspot Configuration + Wi-Fi Info entitlements **and** declares `_bonjour._tcp` in `NSBonjourServices`. Free Apple IDs can't get those entitlements, so by default the app leaves them out and the SDK streams over Bluetooth Classic (`com.meta.ar.wearable` external accessory). `VC_WIFI_STREAMING = YES` in `Config/Local.xcconfig` switches the entitlements file. `Base.xcconfig` turns it into `VC_WIFI_BONJOUR_SERVICE` (`_bonjour._tcp`, or a harmless duplicate `_http._tcp`), which Xcode writes into Info.plist's `NSBonjourServices` along with `VCWiFiStreaming`. This happens while Xcode processes the Info.plist, not in a script, so it can't be overwritten. At runtime `RayBanManager.usesWiFiStreaming` reads `VCWiFiStreaming`: Wi-Fi builds request 720×1280 at 30 fps, Bluetooth builds 504×896 at 15 fps. The SDK lowers resolution, then frame rate, on its own if the link can't keep up.

## Configuration

- `ios/project.yml`: XcodeGen spec. Run `xcodegen generate` (setup.sh does this).
- `ios/Config/Base.xcconfig`: defaults (blank team, `com.example.visionclaude`, Bluetooth mode).
- `ios/Config/Local.xcconfig`: your team, bundle ID and Wi-Fi option. Ignored by git.
- `session/`: written by setup.sh with `.mcp.json` (absolute path to the channel server) and a minimal `.claude/settings.local.json`. Ignored by git.

## Channel server endpoints

| Path | Auth | Purpose |
|---|---|---|
| `/health`, `/local-ip` | none | status, Mac IP for the dashboard |
| `/token` | loopback peer only | dashboard reads the token |
| `/ws` | token | phone ↔ Claude messages |
| `/upload`, `/message` | token | phone → Claude |
| `/files/<name>` | token | TTS audio for the phone |
| `/activity`, `/config/tts`, `/send-sms` | token | dashboard features |

## Gateway Mode (`server/`)

A standalone Express server that calls the Anthropic API directly instead of going through Claude Code. It's unchanged from the original project and wasn't tested in this edition.
