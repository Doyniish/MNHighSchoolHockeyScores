# Barnburner (iOS)

Barnburner is the app's name; the Xcode project, targets and folders keep the internal name `MNHockey`.

A SwiftUI app for Minnesota high school boys hockey: live scores, box scores, standings, team pages,
news, favorite teams, goal alerts, and Live Activities on the Lock Screen and Dynamic Island.

It talks to the Vapor server in this repo (`/v1` API), which gets its data from:

- **SportsEngine (legacy.hockey)**: scores, schedules, box scores, standings. This is the official MSHSL stats platform.
- **Follow The Puck**: news and team section/class/conference.
- **Let's Play Hockey**: news, filtered to its boys high school categories (it also covers the Wild, PWHL, college and youth).

- **Legacy Hockey**: news from the RSS feed its homepage advertises. Its robots.txt allows general clients with
  `use=reference` but blocks AI agents, so the app only shows headlines and short excerpts that link back.

FTP and LPH are read through their public WordPress APIs; every article links back to the publisher.
To add another site, add a `WordPressNewsSource` (`NewsSources.swift`) or `RSSNewsSource` (`RSSNewsSource.swift`)
to `NewsSource.all`, and a case to `NewsSourceFilter` in the app.

## Run it in the Simulator

```bash
# 1. Start the server (from the repo root). Postgres isn't needed for /v1.
swift build && .build/debug/HockeyScoresAPI serve

# 2. Generate the Xcode project (needs: brew install xcodegen)
cd iOS && xcodegen generate

# 3. Open it and run the "MNHockey" scheme on an iPhone simulator
open MNHockey.xcodeproj
```

The scheme sets `API_BASE_URL=http://127.0.0.1:8080`. On a real device, enter your Mac's LAN
address (or your deployed server) in the app under **Settings → Server**.

> Repo lives in iCloud-synced `~/Documents`? iCloud can evict files in `.build/` and break SwiftPM
> builds. Move the repo somewhere like `~/Developer`, or build with
> `swift build --scratch-path ~/Library/Caches/MNHockeyBuild`.

## Run it on your iPhone

1. In Xcode → target **MNHockey** → Signing & Capabilities: choose your Team. Do the same for **MNHockeyWidgets**.
   (Or set `DEVELOPMENT_TEAM` in `project.yml` and re-run `xcodegen generate`.)
2. Change the bundle IDs in `project.yml` (`com.barnburnerhockey.app` / `.widgets`) to ones you own,
   and the App Group (`group.com.barnburnerhockey.app`) in both `.entitlements` files and `TeamLogoStore.swift`.
3. Push Notifications is already in `MNHockey.entitlements`. Xcode registers the App ID capability when you sign.

## Turn on live pushes (Live Activity updates and goal alerts)

Without APNs credentials, the server logs what it *would* send (`[push:dry-run] …`). To send for real:

1. developer.apple.com → Keys → create a key with **Apple Push Notifications service (APNs)**. Download the `.p8`.
2. Start the server with:

```bash
export APNS_KEY_ID=ABC123DEFG          # the key's ID
export APNS_TEAM_ID=XYZ987TEAM          # your Apple Developer team ID
export APNS_TOPIC=com.barnburnerhockey.app    # the app's bundle ID
export APNS_PRIVATE_KEY_PATH=/path/to/AuthKey_ABC123DEFG.p8
export APNS_ENV=development             # only for old app versions; current ones say which service they use
```

Live Activities can't download images, so the app saves team logos to the App Group and the widget reads them
from there. A logo that hasn't been saved yet shows as a monogram.

How live updates flow:

- **Follow Live** on a game starts a Live Activity. The app sends its push token to `POST /v1/live-activities`.
- **Following a team** registers the device (`POST /v1/devices`) with its push-to-start token (iOS 17.2+).
  When that team's game goes live, the server *starts* a Live Activity on the device automatically.
- The server's `LivePoller` checks SportsEngine every 30s while games are on. It only fetches box scores
  for games someone follows. When the score or clock changes, it sends updates. It ends the activity at the
  final horn, and it sends followers puck drop, goal, close game, overtime and final alerts (each has a switch in Settings).
- A close game is tied or within one goal with about 5 minutes left in the 3rd. SportsEngine clock times are typed in
  by scorekeepers, so when there's no recent clock the server estimates from when the 3rd started. See `GameAlerts.swift`.

## Debug launch arguments (Debug builds only)

```bash
xcrun simctl launch booted com.barnburnerhockey.app -debugTab standings
xcrun simctl launch booted com.barnburnerhockey.app -debugOpenGame 45925988
xcrun simctl launch booted com.barnburnerhockey.app -debugOpenTeam 9515810
xcrun simctl launch booted com.barnburnerhockey.app -debugFollowGame 45925988   # starts a Live Activity
```

## New season checklist

SportsEngine creates new IDs every season. Set these env vars on the server (the defaults are for 2026-27):

| Variable | 2026-27 value | Where to find it |
|---|---|---|
| `SE_LEAGUE_INSTANCE` | `230869` | legacy.hockey → Game Schedule URL |
| `SE_SUBSEASON` | `963021` | same URL, `?subseason=` |
| `SE_STANDINGS_PAGE` | `9515473` | legacy.hockey → Standings URL |
