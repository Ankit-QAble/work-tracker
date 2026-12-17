# ActivityTracker

A native macOS menu bar app for personal, single-user activity tracking (à la
Hubstaff/RescueTime) with no cloud backend and no accounts. All tracking data
lives on disk under `~/Library/Application Support/ActivityTracker/`. The app
only uses the network for two optional features you set up yourself — emailed
reports and AI-written meeting minutes; see [Privacy](#privacy-what-stays-on-your-mac-and-what-doesnt).

## Features

- Active app tracking via `NSWorkspace` app-switch notifications
- Chrome tab URL/title polling via AppleScript (Automation permission)
- Window-title polling for any other app via the Accessibility API
- Idle detection (auto-pauses tracking after a configurable threshold, logs the
  idle gap as its own interval type)
- Idle-resume prompt: coming back from a long idle stretch pops up a small,
  auto-dismissing panel asking whether to count that time as work or leave it
  as idle (separately configurable threshold from auto-pause)
- A 0–100 per-minute "activity score" from a `CGEventTap` — counts input events
  only, never key content
- Meeting time tracking (currently Microsoft Teams): logs how long a call runs,
  independently of whatever app is frontmost — so a Teams call keeps counting
  while you're actively working in Chrome on a second monitor, for example.
  Best-effort (see "How meeting detection works" below for the exact heuristic
  and its known limitation)
- Optional periodic screenshots (off by default) via ScreenCaptureKit
- A SwiftUI dashboard: timeline, time-per-app/domain breakdown, activity score
  chart, screenshot strip
- CSV export (day/week/month) for spreadsheet analysis
- Optional emailed Excel reports, including a daily automatic send (see
  "Email reports")
- Optional meeting recording with on-device-where-possible transcription and
  Claude-written minutes (see "Meeting recording & minutes")
- Launch at login (on by default on first run; toggle in Settings)
- Menu bar controls: pause/resume, record meeting, open dashboard, settings, quit

## Tech stack

- Swift + SwiftUI/AppKit, macOS 14+
- SQLite via [GRDB.swift](https://github.com/groue/GRDB.swift)
- Built with Swift Package Manager — **no Xcode.app required** (Command Line
  Tools are enough), since the app is assembled into a `.app` bundle by hand.

## Install & set up (step by step)

### 1. Download

Get the latest `.dmg` from
[github.com/Ankit-QAble/work-tracker/releases](https://github.com/Ankit-QAble/work-tracker/releases),
open it, and **drag ActivityTracker into the Applications folder**.

### 2. Open it the first time (macOS security warning)

The app is not notarized (that needs a paid Apple Developer account), so macOS
shows *"Apple could not verify ActivityTracker is free of malware"*. It is safe
to override — you only do this once:

1. Open **Applications** and double-click **ActivityTracker**.
2. In the warning, click **Done** (not "Move to Trash").
3. Open **System Settings → Privacy & Security**, scroll to the bottom.
4. Next to *"ActivityTracker was blocked to protect your Mac"* click
   **Open Anyway**, then enter your password / Touch ID and click **Open**.

On macOS 14 and older you can instead right-click the app → **Open** → **Open**.
Still blocked? Run this in Terminal, then open the app again:

```bash
xattr -cr /Applications/ActivityTracker.app
```

### 3. Find the app

ActivityTracker has no Dock icon. Look for its **colored dot in the menu bar**
(top-right, near the clock). Click it for Pause/Resume, Dashboard and Settings.

### 4. Give it permissions

macOS blocks features until you allow them. The easy way:

1. Click the menu bar dot → **Settings… → Permissions**.
2. Click **Grant…** next to each permission you want. System Settings opens on
   the right page.
3. Switch **ActivityTracker** ON in the list. If it isn't listed, click the
   **+** button, choose ActivityTracker from Applications, and click Open.
   macOS may ask for your password.
4. If macOS says *"Quit & Reopen"*, click it. Otherwise **quit ActivityTracker
   from the menu bar and open it again** — most permissions only apply after a
   restart.
5. Back in Settings → Permissions, click **Recheck** — each row should say
   *Granted*.

| Permission | Where in System Settings | What it enables |
|---|---|---|
| Accessibility | Privacy & Security → Accessibility | Window titles, meeting detection |
| Input Monitoring | Privacy & Security → Input Monitoring | Activity score (event counts only — never what you type) |
| Automation | Privacy & Security → Automation → ActivityTracker → Google Chrome | Browser tab URL/title (macOS asks by itself the first time Chrome is tracked) |
| Screen Recording | Privacy & Security → Screen & System Audio Recording | Optional screenshots (off by default) |

You can skip any you don't need — that feature just stays empty.

### 5. Start at login

Enabled automatically on first launch. Turn it off any time in
**Settings → General → Launch ActivityTracker at login**.

## Running this on your own Mac

### Preconditions

- **macOS 14 (Sonoma) or later.**
- **Xcode Command Line Tools** (a full Xcode.app install is *not* required).
  Check with:
  ```bash
  xcode-select -p
  ```
  If that errors instead of printing a path, install them with:
  ```bash
  xcode-select --install
  ```
- **Internet access** the first time you build — Swift Package Manager needs
  to fetch the GRDB.swift dependency from GitHub. Every build after that works
  fine offline.
- **Git**, to clone the repo (comes with the Command Line Tools above).

### Setup

```bash
git clone https://github.com/Ankit-QAble/work-tracker.git
cd work-tracker
./Scripts/build_app.sh debug
open ~/Applications/ActivityTracker.app
```

What that does:

1. `swift build` compiles the executable (first run also downloads GRDB.swift —
   takes a minute or two; later runs are fast).
2. The script assembles a proper `.app` bundle (`Info.plist`, `LSUIElement`)
   around the compiled binary.
3. **First run only on a given Mac**: it generates a local, self-signed code
   -signing certificate and trusts it in your login keychain, so that macOS
   permission grants (see below) survive future rebuilds instead of resetting
   every time. This is fully automatic, scoped to your own login keychain, and
   never requires `sudo` or your password. See *"A note on code signing & TCC
   permissions"* below for exactly what it does and why.
4. It installs the built app to `~/Applications/ActivityTracker.app` and
   prints the `open` command to launch it.

After that first launch, look for a colored dot in your menu bar (near the
clock) — that's the app. Click it for Pause/Resume, Dashboard, and Settings.

### After first launch: grant permissions

The app works without any of these, but each feature it's missing will log a
one-line notice instead of crashing. Grant what you want to use — see the
**Permissions** table below for what each one enables, and use
**Settings → Permissions** in the app for a direct link to the right System
Settings pane.

A couple of things worth knowing up front, since they're easy to lose time to:

- **Accessibility prompts automatically** the first time the app needs it;
  the others (Input Monitoring, Automation, Screen Recording) don't — you
  need to open System Settings and add the app yourself for those.
- **Quit and relaunch the app after granting a permission.** macOS checks most
  of these once per process launch, so a permission granted while the app is
  already running often won't take effect until you restart it.

### Rebuilding after pulling changes

```bash
./Scripts/build_app.sh debug     # or `release` for an optimized build
```
Quit any running copy first (menu bar → Quit) so `open` launches the fresh
build rather than reusing the old process.

### Cutting a release

```bash
./Scripts/build_dmg.sh
```

Builds a release `.app` and packages it into `dist/ActivityTracker-<version>.dmg`
(version read from `Resources/Info.plist`'s `CFBundleShortVersionString`).
Bump that version first if this is a new release, then publish it:

```bash
git tag v<version> && git push origin v<version>
gh release create v<version> dist/ActivityTracker-<version>.dmg \
  --title "ActivityTracker v<version>" --notes "..."
```

## Email reports

**Settings → Email Report** emails a day's tracking data as an Excel file
(Summary, Apps, Websites, Timeline, Meetings) through your Microsoft
(Outlook / Microsoft 365) mailbox. Enter *From*, *To* and an
[app password](https://support.microsoft.com/account-billing/manage-app-passwords-for-two-step-verification-d6dc8c6d-4bf7-4851-ad95-6d07799387e4)
(kept in the macOS Keychain), pick a date, and click **Send Report**.

Turn on **Send yesterday's report automatically every day** and choose a time;
the app (which starts at login) sends it each morning, catching up after sleep.
If sign-in is rejected, your organisation may have disabled "Authenticated
SMTP" for the mailbox — ask your IT admin to enable it.

## Meeting recording & minutes

Menu bar → **Record Meeting** (or Settings → **Meeting Notes**). It records the
meeting's audio (whatever plays on this Mac — Teams, Meet, Zoom) plus your
microphone if one is connected, transcribes it with Apple's speech recognition
(on this Mac where supported — see Privacy), and has Claude write the Minutes
of Meeting. When you stop, the
meeting's folder opens with `meeting-audio.m4a`, `transcript.txt` and `mom.md`.

- **Dictation must be on** (System Settings → Keyboard → Dictation), or Apple's
  recognizer refuses to run. Audio is still saved; use *Transcribe again* later.
- **Claude access:** paste an API key, *or* leave it empty to use the `claude`
  command-line tool signed in on this Mac (your Claude plan), *or* press
  *Copy prompt* and paste it into the Claude app.
- A Mac mini has no built-in microphone — connect one to capture people talking
  in the room. Only transcript text is sent to Claude, never audio.
- **Recording captures other people's voices.** Rules on recording calls differ
  by country and company — tell participants, and get their consent where it's
  required, before you press Record.

## Privacy: what stays on your Mac, and what doesn't

Tracking itself is entirely local. App and website activity, window titles,
activity scores, screenshots and meeting recordings are stored on this Mac and
the app never uploads them on its own. There is no analytics or telemetry.

Only two features send anything off the Mac, and only after you set them up:

| Feature | What leaves your Mac | Where it goes |
|---|---|---|
| Email reports | The day's Excel report (apps, websites, timeline, meetings) as an attachment | Microsoft's mail servers (Outlook / Microsoft 365 SMTP), to the addresses you enter |
| Meeting minutes | The meeting **transcript text** (never the audio), plus the name and context you typed in Settings | Anthropic — directly with an API key, or via the `claude` command-line tool signed in on this Mac |

Notes:

- *Copy prompt* sends nothing; you paste the prompt into the Claude app yourself.
- Transcription uses Apple's speech recognition, which runs on-device when your
  Mac and language support it. Where they don't, macOS falls back to Apple's
  servers, which would mean the audio itself is processed by Apple.
- The API key and email app password are kept in the macOS Keychain.
- When the minutes are written through the `claude` command-line tool, the app
  turns off all of its tools (file access, shell), since the transcript contains
  whatever other people said.

## Permissions

The app needs, and gracefully degrades without, four permissions:

| Permission | Used for |
|---|---|
| Accessibility | Window titles for non-browser apps; meeting detection |
| Automation (Google Chrome) | Browser tab URL/title |
| Input Monitoring | The per-minute activity score |
| Screen Recording | Optional periodic screenshots |

Grant these in **System Settings → Privacy & Security**. If a feature isn't
tracking, check there first (Settings → Permissions tab in the app links
straight to it, and now shows a live Granted/Not Granted status for
Accessibility and Screen Recording — the two macOS provides a way to actually
check).

**Permissions are per-Mac, not part of the code.** If a teammate clones this
repo and builds it on their own machine, none of your grants apply to them —
they need to grant Accessibility/Input Monitoring/Automation/Screen Recording
themselves, the same way you did. The most common "it works for me but not for
my teammate" report is simply that they haven't granted Accessibility yet:
without it, window-title tracking *and* meeting detection both silently do
nothing — no crash, no visible error, the Dashboard just never gets that data.
Check Settings → Permissions on their machine first.

## How meeting detection works

There's no public, local API for "is this app currently in a call" — Teams
doesn't expose one to third-party tools. [MeetingDetector.swift](Sources/ActivityTracker/Tracking/MeetingDetector.swift)
uses a structural heuristic instead, derived from watching real Teams windows
across three states via the Accessibility API:

| State | Teams windows | Observed title |
|---|---|---|
| Not in a meeting | 1 | `"Chat \| ..."` |
| Scheduled channel meeting, live | 2 | one titled `"Meeting in <channel>..."` |
| Ad-hoc 1:1 call from a chat, live | 2 | one titled just the other person's name |

The exact wording varies a lot (no consistent "Meeting" keyword across meeting
types), but structurally, every meeting state opens a **second window**
distinct from the normal single "Chat | ..." browsing window. So the rule is:
*Teams has 2+ windows, and at least one of them isn't titled like a normal
"Chat | ..." view* → treat it as an active meeting, and log a `meeting_sessions`
row (a separate table from `app_intervals`, specifically because a meeting is
allowed to overlap with whatever app is actively being tracked — that's the
whole point).

**Known false-positive risk**: Teams lets you pop a chat out into its own
window without being in a call, which would also produce 2+ windows and could
be mistaken for a meeting. Hasn't been observed in practice yet, but worth
watching for. If it turns out to be a real problem, the fix is to also require
a positive signal (e.g. a window title containing "Meeting"), at the cost of
missing meeting types that don't happen to include that word.

Polls every 10 seconds, independent of whether Teams is frontmost. If this
misfires for you, it's a one-file heuristic to tune —
`MeetingDetector.looksLikeMeeting(windowTitles:)`.

## A note on code signing & TCC permissions

This app is **not notarized** (no paid Apple Developer account involved) — it's
signed with a locally-generated, self-signed certificate for personal use only.

This matters because of how macOS ties permission grants (Accessibility, Input
Monitoring, etc.) to a specific code signature:

- **Ad-hoc signing** (`codesign --sign -`) derives its designated requirement
  from the binary's content hash (`cdhash`). Every rebuild changes that hash,
  which silently invalidates every previously-granted permission — extremely
  disruptive during iterative development.
- **A bare self-signed certificate** (no trust chain) has the same problem by
  default: `codesign` still falls back to a `cdhash`-based requirement unless
  told otherwise.

The fix used here: `Scripts/build_app.sh` signs with a local certificate
(`ActivityTrackerLocalSigning`) **and** pins the designated requirement
explicitly to that certificate:

```
designated => identifier "com.ankit.activitytracker" and certificate leaf = H"<cert-sha1>"
```

With that in place, permission grants survive rebuilds.

**This is fully automatic.** The first time `Scripts/build_app.sh` runs on a
given Mac and doesn't find `ActivityTrackerLocalSigning` in the keychain, it
generates a self-signed code-signing certificate and trusts it — scoped to
your own login keychain, no `sudo`, no password prompt. Every build after that
reuses the same identity. If you ever want to do this by hand (or see exactly
what the script does), it's equivalent to:

```bash
# One-time: generate a self-signed code-signing cert and trust it for that purpose.
openssl req -x509 -newkey rsa:2048 -keyout key.pem -out cert.pem -days 3650 -nodes \
  -subj "/CN=ActivityTrackerLocalSigning" \
  -addext "keyUsage=critical,digitalSignature" \
  -addext "extendedKeyUsage=critical,codeSigning" \
  -addext "basicConstraints=critical,CA:false"
openssl pkcs12 -export -out cert.p12 -inkey key.pem -in cert.pem -passout pass:temp -name "ActivityTrackerLocalSigning"
security import cert.p12 -k ~/Library/Keychains/login.keychain-db -P temp -A -T /usr/bin/codesign -T /usr/bin/security
security add-trusted-cert -d -r trustRoot -p codeSign -k ~/Library/Keychains/login.keychain-db cert.pem
rm key.pem cert.p12  # cert.pem can stay; the private key/p12 no longer need to exist on disk
```

If this identity is somehow missing or unavailable at build time, the script
falls back to ad-hoc signing (with the rebuild caveat described above).

## Windows

A separate native Windows port lives in [`windows/`](windows/README.md) — a
first beta, built without access to a real Windows machine to test on. See
that README for what's implemented, what's still unverified, and what
feedback would help most.

## Non-goals

No cloud sync, no accounts, no multi-user support, no analytics or telemetry,
no keystroke content logging (event counts only), no App Store distribution.
The only network use is the two optional features listed under Privacy.
