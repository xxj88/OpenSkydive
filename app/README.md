<p align="center"><img src="../design/icon/OpenSkydive-1024.png" width="128" height="128" alt="OpenSkydive icon"></p>

# OpenSkydive for macOS

A Dock and menu bar app that owns the macOS permissions OpenSkydive needs (Screen Recording, Accessibility,
Microphone), hosts the local service and gives you a command bar to hand tasks to the built-in agent.

## What it does

| Part | Behaviour |
|---|---|
| Service | Probes `http://127.0.0.1:18790/health` for about 8 s. A service that answers (for example a LaunchAgent) is used as is. Otherwise the app starts its own copy (`Contents/Resources/runtime/node`, `Contents/Resources/service`), restarts it with back-off if it exits, and stops it with SIGTERM when you quit. Because the app starts it, macOS attributes its screen and accessibility use to OpenSkydive.app. |
| Onboarding | Three pages under pager dashes, each beside a live demo drawn in SwiftUI with the real pointers (the system arrow and the companion cursor): what OpenSkydive does (a task typed into the bar, the agent adding items in a window behind another while your pointer keeps working), the approvals (one row per approval with live status and Grant access, beside a demo of dragging the tile into a System Settings list; Continue unlocks once all are granted, Set up later moves on), and the keys that call it, read from Settings. Finishing opens the command bar. The Permissions… menu item, `openskydive://permissions` and Settings › Permissions open it on the approvals page. Screen Recording and Accessibility open their System Settings list; a helper panel docks on that window with a tile you drag into the list. |
| Command bar | ⌃Space opens or closes it (Settings warns when macOS's own ⌃Space "Select the previous input source" is on and can turn it off). Type a task and press Return, or click the waveform and speak. The voice key (Left ⌃ by default; Fn, Left ⌥, Right ⌥, Right ⌘ or off in Settings; many external keyboards never send Fn to the Mac) works anywhere: a tap opens the bar and starts listening and a second tap sends, or hold it while you talk and let go to send; a key pressed during the hold (a slow ⌃C) discards the take (Speech framework, on this Mac when supported); while listening the waveform turns into a stop button that sends what you said, and Esc discards it. While a task runs, typing again steers it; Esc, the stop button or ⌃⌥Esc stops it. Without a reachable agent loop the task is queued and sent once the service answers. Its size is one factor for text and layout together (70% to 160%): ⌘- / ⌘= / ⌘0 in the bar, Settings › General, or asking the command bar ("把这个输入框变小一点"), which opens `openskydive://scale?change=smaller|larger|reset[&steps=n]` or `?percent=n`. |
| Cursor companion | A click-through glass mark that glides to the screen point of each agent step (`GET /events`, `type: "step"`), with a caption. The real pointer never moves. |
| Dock | The app shows a Dock tile and a menu bar item. Clicking the tile toggles the command bar: the cursor (the white pointer) flies up out of the tile and opens into the bar while the tile switches to the check; closing folds the bar back into the cursor, which flies down into the tile, and the tile shows the pointer again. Settings › General › App can hide the tile (menu bar only). |
| Language | English, Simplified Chinese and Traditional Chinese, following macOS. Settings › General › App › Interface language picks one for this app and switches to it at once, without a relaunch (`AppLanguage.swift`; also saved as its own `AppleLanguages` for the next launch). Tables: `app/Resources/<lang>.lproj` (`Localizable.strings` keyed by the English text, `Runtime.strings` for words the service sends, `InfoPlist.strings`). `build.sh` has the compiler list every key and `app/l10n.js` reports the ones a table lacks; `-AppleLanguages "(zh-Hant)"` launches one language for a check. |
| Support | Contact Support… (menu bar item and app menu), Settings › General › Help, or `open openskydive://support` opens the Intercom web messenger in an app window. Each open asks the service for `GET /account/support-identity` ([account.md](../docs/account.md)); with a signed identity support sees the account, otherwise (401, 404, no service) it opens as a visitor. The Intercom JWT is signed by the account server, never in the app. Storage is per app session and per identity; links open in the default browser. The workspace is shared with Mars CRM, so its brand name in the messenger header is swapped (exact text match only) for “OpenSkydive Support” in the interface language. |
| Settings | Open it from the menu bar item (⌘,), with the gear capsule beside the command bar's status row, by asking the command bar ("open settings", "打开设置界面"), or with `open openskydive://settings`. A sidebar like System Settings, with search and drawn pane icons, picks the pane: General, Shortcuts, Voice, Model, Connected Agents, Service and Permissions; each pane opens with a header card saying what it covers. Shortcuts, focus and voice options, model provider, speed and custom instructions (written to `~/.config/openskydive/config.json`, unknown keys kept), reset memory, connected agents (from the service log) and service status. |
| What's New | One page that says what changed, newest release first, like Mars CRM's 最新动态: a `date • version` heading over one card per update with its kind (New, Improved, Fixed), heading, lead, details and a screenshot in the interface language (a click opens it full size). It opens by itself once per release after onboarding (a new install skips the release it starts on), and from the menu bar item, the app menu or `open openskydive://whats-new`. The updates live in `app/WhatsNew/whats-new.json` (copy in en, zh-Hans and zh-Hant); `openskydive queue -- node app/whats-new-shots.js` writes each update's `<slug>.<lang>.webp` from the launch options in its `shot`, using `app/build/OpenSkydive.app`; `test/whats-new.test.js` checks every update has its copy and pictures. |

## Build

```sh
app/build.sh                 # compile (through cpu-build-gate when present), bundle, sign
app/build.sh --notarize      # also notarize, staple and write app/build/OpenSkydive-<version>.zip
app/build.sh --install --open  # replace /Applications/OpenSkydive.app with the build and launch it
open -g app/build/OpenSkydive.app
```

`build.sh` signs with the first `Developer ID Application` identity in the keychain, else ad-hoc
(`--identity` or `--adhoc` to choose). Keep one identity: macOS ties permission grants to the
signature, so an ad-hoc build loses them on every rebuild. Notarization reads `NOTARY_PROFILE`, or
`NOTARY_KEY_PATH`, `NOTARY_KEY_ID` and `NOTARY_ISSUER_ID`. The bundled service is the committed `HEAD` of `bin`, `src` and `package.json`
(`--worktree-service` takes the working tree). `--no-node` skips the bundled Node runtime;
the app then looks for Node in `OPENSKYDIVE_NODE`, Homebrew, `/usr/local/bin` and `~/.local/bin`.

Requirements: macOS 14 or later (Liquid Glass on macOS 26 and later), Xcode command line tools,
Node 20 or later for the build.

For an Intel (x86_64) build use `--arch x86_64`; pass an x86_64 Node binary as `NODE` so the bundled
runtime matches (on an Intel Mac the defaults already are x86_64):

```sh
NODE=/path/to/node-v22-darwin-x64/bin/node app/build.sh --adhoc --arch x86_64
app/dmg.sh --adhoc           # ad-hoc signed image: app/build/OpenSkydive-<version>.dmg
```

## Environment and launch options

| Name | Effect |
|---|---|
| `OPENSKYDIVE_PORT` | Service port (default 18790) |
| `OPENSKYDIVE_CONFIG` | Config file the settings read and write |
| `OPENSKYDIVE_HOME` | Use a service checkout instead of the bundled copy |
| `--show onboarding\|hud\|listening\|running\|failed\|tasks\|settings\|whatsnew\|companion\|draghelper\|support` | Open one surface without activating the app |
| `--onboarding-page 0\|1\|2` | With `--show onboarding`, the page to open on (what it does, permissions, shortcuts) |
| `--settings-tab account\|general\|shortcuts\|voice\|model\|agents\|service\|permissions` | First settings pane |
| `--settings-search "<text>"` | Open Settings with that sidebar search typed |
| `--run "<task>"` | Send a task from the command bar (end-to-end checks; the bar does not take the keyboard) |
| `--voice` | Start voice mode in the command bar; with `OPENSKYDIVE_VOICE_FILE` (audio paths joined by `:`) each take plays the next file instead of the microphone |
| `--window-list <file>` | Write the app's visible window numbers, for `screencapture -l` |
| `OPENSKYDIVE_WHATS_NEW` | Read the What's New feed and screenshots from this folder (for example `app/WhatsNew`) instead of the bundle |

## Agent contract

The app uses the service's agent routes: `POST /agent {instruction}` returns `{run_id}`,
`POST /agent/steer {run_id, text}`, `POST /agent/stop {run_id}`, and `GET /events` (SSE, one JSON object
per `data:` line with `type` `status`, `step`, `text` or `final`). A step's target is `point: [x, y]` in
global screen points with a top-left origin; without one the companion goes to the centre of
`window_frame`.
