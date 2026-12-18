# HockeyScoresAPI

💧 A project built with the Vapor web framework.

## Overview

This API fetches Minnesota high school hockey scores from [legacy.hockey](https://legacy.hockey) and provides multiple endpoints for querying games by date and team. Scores are persisted in PostgreSQL for historical reference.

## Database Setup

### Using Docker (Recommended)

For local development with PostgreSQL running in Docker:

```bash
# Start PostgreSQL container
docker compose up -d

# Run database migrations
./.build/debug/HockeyScoresAPI migrate
```

### Manual PostgreSQL Setup

If you have PostgreSQL installed locally:

```bash
# Create a database and user
createdb vapor_database
createuser vapor_username
psql -U postgres -d vapor_database -c "ALTER USER vapor_username WITH PASSWORD 'vapor_password';"
psql -U postgres -d vapor_database -c "GRANT ALL PRIVILEGES ON DATABASE vapor_database TO vapor_username;"

# Run migrations
./.build/debug/HockeyScoresAPI migrate
```

### Environment Variables

Configure the database connection using environment variables:

```bash
export DATABASE_HOST=localhost
export DATABASE_PORT=5432
export DATABASE_USERNAME=vapor_username
export DATABASE_PASSWORD=vapor_password
export DATABASE_NAME=vapor_database
```

## Building

To build the project, run the build script from the root:

```bash
./build.sh
```

This script handles C++ SDK configuration needed for dependencies like swift-nio-ssl. If using Linux/other platforms, `swift build` should work without the script.

## Running

### Start the server:

```bash
./.build/debug/HockeyScoresAPI
```

The server will start on `http://127.0.0.1:8080`

### Or use the build script's convenience option:

```bash
./build.sh run
```

## API Endpoints

### Get today's scores
```
GET /scores
```
Returns all games for today, fetching fresh data from legacy.hockey and saving to the database.

### Get scores for a specific date
```
GET /scores/:year/:month/:day
```
Returns games stored in the database for the requested date. Dates must be in YYYY/MM/DD format (e.g., `/scores/2026/04/09`).

**Historical Data Note:** The legacy.hockey API only provides the current day's schedule. Games are automatically saved to the database when `/scores` is called or at server startup. To see games for past dates, the app must have been running on those dates previously, or you can manually populate the database.

### Filter by team (today's games)
```
GET /scores/team/:name
```
Returns today's games filtered by team name (case-insensitive contains match).

### Filter by multiple teams (URL-encoded)
```
GET /scores/teams?names=Team1,Team2,Team3
```
Returns today's games for the specified teams.

## v1 API & iOS app

The `/v1` API powers the native iOS app in [`iOS/`](iOS/README.md). It's a Pucks-style app with live scores,
box scores, standings, team pages, news, favorites, goal alerts and Live Activities. The v1 API keeps its data
in memory and doesn't need Postgres.

| Endpoint | Description |
|---|---|
| `GET /v1/scoreboard?date=YYYY-MM-DD` | Games for a day (Central time), live first |
| `GET /v1/games/:id` | Box score: periods, shots, power plays, goals, penalties, skaters, goalies |
| `GET /v1/standings` | Conference standings |
| `GET /v1/teams` | Minnesota teams with section, class, conference, logo (`?all=true` adds out-of-state) |
| `GET /v1/teams/:id` | Team info, season schedule, related news |
| `GET /v1/news?team=&source=&limit=&page=` | Follow The Puck + Let's Play Hockey (boys HS) + Legacy Hockey articles, newest first; `source=ftp\|lph\|legacy`, `limit` is per source |
| `GET /v1/news/sources` | Available news sources |
| `POST /v1/devices` | Register push tokens and favorite teams |
| `POST/DELETE /v1/live-activities` | Register a Live Activity push token for a game |

Scores and stats come from SportsEngine (legacy.hockey). News comes from the public WordPress APIs of
[Follow The Puck](https://followthepuck.com) and [Let's Play Hockey](https://letsplayhockey.com) (filtered to boys
high school categories), plus [Legacy Hockey](https://www.legacy.hockey)'s RSS news feed. Team section, class and conference come from Follow The Puck's team directory.
Season IDs and APNs settings are environment variables; see [`iOS/README.md`](iOS/README.md).

Parser tests (no DB needed): `swift test --filter V1ParserTests`

## Deploying to Fly.io

The `/v1` API (what the iOS app uses) runs as **one always-on machine** with a small volume for
device registrations. It doesn't need Postgres. Config lives in [fly.toml](fly.toml); the image is
built from the [Dockerfile](Dockerfile).

Why one machine: the live poller sends goal alerts and Live Activity updates, and all caches are
in memory. A second machine would send every push twice and double requests to source sites.

### First deploy

```bash
brew install flyctl
fly auth signup            # or: fly auth login

# Creates the app from fly.toml without deploying. If "barnburner-api" is taken, pick another
# name and update it in fly.toml *and* iOS/project.yml (API_BASE_URL for Release).
fly launch --no-deploy --copy-config --name barnburner-api

# 1 GB volume in the same region as the app (iad) for Storage/devices.json
fly volumes create barnburner_data --region iad --size 1

fly deploy --ha=false      # --ha=false: exactly one machine
fly scale count 1          # make sure it stays at one
```

Check it: `curl https://barnburner-api.fly.dev/v1/news/sources`, and `fly logs` to watch it run.

### Push notifications (APNs)

Without these the server runs fine but only logs the pushes it would send.
Create a key under Apple Developer → Keys (enable APNs), then:

```bash
fly secrets set \
  APNS_KEY_ID=XXXXXXXXXX \
  APNS_TEAM_ID=YYYYYYYYYY \
  APNS_TOPIC=com.barnburnerhockey.app \
  APNS_ENV=production \
  APNS_PRIVATE_KEY="$(cat AuthKey_XXXXXXXXXX.p8)"
```

The app tells the server which of Apple's push services its build uses (development when run from Xcode,
production from TestFlight or the App Store), so both kinds of build work at once. `APNS_ENV` is only the default
for older app versions that don't say. The key must be allowed to use both environments. Never commit the `.p8` file (it's in `.gitignore` and `.dockerignore`).

### Later deploys

```bash
fly deploy --ha=false
```

New season: set the SportsEngine IDs as env vars instead of changing code, e.g.
`fly secrets set SE_LEAGUE_INSTANCE=... SE_SUBSEASON=... SE_STANDINGS_PAGE=... SE_SEASON_START_YEAR=...`
(see `iOS/README.md` for how to find them).

### What the public server exposes

Only `/v1` (plus a plain "Barnburner API" at `/`). The older endpoints (`/scores`, `/stats`, `/ai`,
`/teams`, `/todos` and the old web page in `Public/`) are **off in production**, and so is the
startup fetch of today's scores. Several of them fetch source sites on every request without
caching. They stay on when you run the server locally without `--env production`.
`LEGACY_ROUTES=on|off` overrides either way.

### Limits that protect source sites

| Setting | Default | What it does |
|---|---|---|
| `UPSTREAM_RATE` / `UPSTREAM_BURST` | 2 per second / 30 | Most requests the server makes to each source site (legacy.hockey, followthepuck.com, letsplayhockey.com), however much the API is used. Extra requests wait up to 5 s, then get a 503 (cached data is served instead when there is any). |
| `CLIENT_RATE_PER_MINUTE` / `CLIENT_BURST` | 300 / 120 | `/v1` requests per client IP. Over the limit gets 429 with `Retry-After`. Generous because many phones can share one school or rink Wi-Fi address. |

Scoreboard dates outside the configured season (Aug 1 – Jul 31) return an empty list without
asking upstream, so nobody can use the API to sweep old or future dates.

### Notes

- Release builds of the iOS app use `https://barnburner-api.fly.dev`; Debug builds use your local
  server at `http://127.0.0.1:8080`.

## Response Format

```json
[
  {
    "id": "game_list_row_45205875",
    "visitorTeam": "Mahtomedi",
    "visitorScore": 4,
    "homeTeam": "Delano",
    "homeScore": 3,
    "status": "completed",
    "statusLabel": "Final/OT",
    "location": "Grand Casino Arena, St. Paul",
    "gameURL": "https://www.legacy.hockey/game/show/45205875",
    "rawLine": "Mahtomedi 4 - 3 Delano"
  }
]
```

## Testing

To execute tests:

```bash
swift test
```

## See More

- [Vapor Website](https://vapor.codes)
- [Vapor Documentation](https://docs.vapor.codes)
- [Vapor GitHub](https://github.com/vapor)
- [Vapor Community](https://github.com/vapor-community)
