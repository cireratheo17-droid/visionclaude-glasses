# VisionClaude on Windows (no Mac needed), usable anywhere

What runs where:

```
Glasses --Bluetooth--> iPhone app --Tailscale (Wi-Fi or cellular)--> Claude Code on your Windows PC
```

- **iPhone app:** built for you on GitHub's free Mac computers, installed with **Sideloadly**.
- **Claude side:** runs on your PC (`windows\start.cmd`).
- **Tailscale:** a free private network between your phone and PC, so it works away from home and the connection is encrypted.

Your PC has to be **on, awake, and running `start.cmd`** whenever you use the glasses.

---

## Do this first: Meta Developer Mode (deadline: Dec 9, 2026)

From **December 9, 2026**, Meta requires a verified developer account before Developer Mode can be turned on. Turn it on **before** then:

1. Meta AI app → **Settings → App Info → tap the version number 5 times**.
2. Turn on **Developer Mode** for your glasses.
3. Power-cycle the glasses with the **power switch**: off, wait 5 s, on.

---

## 1. PC setup (about 15 min)

1. Unzip this folder somewhere permanent, e.g. `C:\Users\<you>\visionclaude-glasses`.
2. Install Claude Code if you don't have it. In PowerShell: `irm https://claude.ai/install.ps1 | iex`, then run `claude` once and sign in.
3. Double-click **`windows\setup.cmd`**. It installs Bun, the server, and Tailscale (say yes), and adds a firewall rule (click **Yes** on the admin prompt).
4. Open **Tailscale** from the Start menu and sign in (Google or Microsoft account is fine). Re-run `setup.cmd` and it prints your PC's Tailscale address (`100.x.x.x`).

## 2. Build the iPhone app (about 15 min, once)

1. Make a free account at **github.com** if you don't have one.
2. Click **+ → New repository**. Name it `visionclaude-glasses`, set it to **Public** (Mac build minutes are free for public repos; nothing secret is in here), and click Create.
3. On the new repo page click **"uploading an existing file"**. Drag **everything inside** the unzipped folder onto the page, including the `.github` folder, then click **Commit changes**.
   - Check that `.github/workflows/build-ios.yml` shows up in the repo. If it doesn't: **Add file → Create new file**, name it `.github/workflows/build-ios.yml`, and paste in the file's contents.
4. Go to the **Actions** tab. If asked, click **"I understand my workflows, enable them"**.
5. Click **Build iPhone app → Run workflow**. Set **Bundle ID** to something unique, like `com.theo.visionclaude`. Click **Run workflow**.
6. Wait about 10 minutes for a green check. Open the run and download **ClaudeVision-ipa** from Artifacts, then unzip it to get `ClaudeVision.ipa`.

## 3. Install on your iPhone with Sideloadly

1. On the PC install **iTunes and iCloud from apple.com** (not the Microsoft Store versions; Sideloadly needs the apple.com ones), then **Sideloadly** from sideloadly.io.
2. Plug in the iPhone with a data cable, unlock it, and tap **Trust**.
3. iPhone: **Settings → Privacy & Security → Developer Mode → On** (it restarts).
4. Sideloadly: drag in `ClaudeVision.ipa`, enter your Apple ID, and click **Start**.
   - Under Advanced Options, make sure the bundle ID stays the one you chose (don't let it auto-change it).
5. iPhone: **Settings → General → VPN & Device Management →** your Apple ID → **Trust**.

**Free Apple IDs expire apps after 7 days.** Turn on Sideloadly's **auto-refresh** (PC and phone on the same Wi-Fi, PC on), or just plug in and click Start again each week. Your settings are kept.

## 4. Connect

1. iPhone: install **Tailscale** from the App Store and sign in with the **same account** as the PC. Leave it on.
2. PC: double-click **`windows\start.cmd`**. Accept the development-channel prompt. The dashboard opens with your **Host** and **Token**.
3. iPhone app → **Settings**: Host = your PC's **100.x.x.x** Tailscale address, Port = `18790`, Token = from the dashboard. Tap **Connect** and allow Local Network. You should get a green dot.
4. **Connect Glasses via Meta AI** → approve. Set **Camera Source → Meta Ray-Ban**, unfold the glasses arms, and say *"What am I looking at?"*

## Using it away from home

- **Phone:** Tailscale on, VisionClaude open on screen (video pauses when the app is in the background).
- **PC:** on, online, `start.cmd` running. While it runs, the PC won't sleep on its own. **Closing the laptop lid will still sleep it**: Control Panel → Power Options → "Choose what closing the lid does" → **Do nothing** (when plugged in).
- If you switch from Wi-Fi to cellular, the app reconnects by itself.
- Claude still asks before doing anything beyond replying, so approve those requests in the PC window. When you're away from the PC, only ask for things that don't need approval (looking, reading, answering questions).

## Troubleshooting

| Problem | Fix |
|---|---|
| App stuck on "Connecting…" | Tailscale ON on both devices, same account. Host must be the `100.x` address. Re-run `setup.cmd` and click Yes on the firewall prompt. |
| Connected, but Claude never answers | Look at the PC window: it may be waiting for approval. Update Claude Code with `claude update` (older versions on Windows dropped channel messages). After 90 s the app gives up and starts listening again. |
| "Device unavailable" from the glasses | Power-cycle the glasses with the switch, then reselect Meta Ray-Ban. |
| Glasses registration fails | Developer Mode still on in Meta AI? Then re-run the GitHub build with your **Team ID** filled in (Sideloadly shows it in its log when signing), and reinstall. |
| App won't open after a week | Free Apple ID expired. Run Sideloadly again. |
| GitHub build fails | Open the failed step and send me the red error text. |
