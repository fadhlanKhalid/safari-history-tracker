# safari-history-tracker

Safari's History tells you *which* pages you opened, but not *how long* you
spent on them. This tool records that: every page you look at in Safari, with
the time it came to the front and the time you left it.

![Dashboard](docs/dashboard.png)

## How it works

A small background script (`tracker.sh`) runs every 5 seconds. When Safari is
the app in front and you are actually at the computer, it asks Safari for the
URL and title of the current tab. Consecutive checks of the same page are merged
into one visit with a start and end time, stored in a local SQLite database at
`~/.safari-time/history.db`.

Time is **not** counted when:

- another app is in front (Safari in the background doesn't count),
- you've been idle for 2 minutes or more (no keyboard or mouse input), unless
  Safari is playing a video,
- the screen is locked or the Mac is asleep,
- the tab is Safari's Start Page, a blank tab or a settings page.

It needs nothing beyond macOS: no Xcode, no Python, no browser extension. Your
data never leaves your Mac.

## Install

```bash
git clone https://github.com/fadhlanKhalid/safari-history-tracker.git
```

```bash
cd safari-history-tracker && ./install.sh
```

Then switch to Safari and open any page. macOS asks whether **bash** may
control **Safari**: click **Allow**. If you missed the prompt, enable it under
*System Settings → Privacy & Security → Automation*.

The tracker starts at every login. To have the `safari-time` command
everywhere, add this line to `~/.zshrc`:

```bash
alias safari-time="$HOME/.safari-time/safari-time"
```

## Use

| Command | What it does |
|---|---|
| `safari-time report` | Opens the dashboard: time per site, a timeline of each day, and every visit with its start and end time. `report 7` limits it to the last 7 days (default 90). |
| `safari-time today` | Time per site today, in the terminal |
| `safari-time week` | Time per site over the last 7 days |
| `safari-time log 50` | The last 50 visits, with start, end and duration |
| `safari-time export visits.csv` | Everything as CSV (opens in Numbers or Excel) |
| `safari-time status` | Whether the tracker is running and what it last recorded |

In the dashboard you can pick a range or a single day, click a site to filter
to it, search titles and URLs, and hover over the timeline to see each visit.

## Settings

Set these in the `EnvironmentVariables` section of
`~/Library/LaunchAgents/com.safari-time.tracker.plist`, then run `./install.sh`
again:

| Variable | Default | Meaning |
|---|---|---|
| `SAFARI_TIME_INTERVAL` | `5` | Seconds between checks |
| `SAFARI_TIME_IDLE_LIMIT` | `120` | Seconds without input before time stops counting |
| `SAFARI_TIME_COUNT_MEDIA` | `1` | `0` to stop counting idle time while a video plays |

## Notes

- **Private windows are recorded too.** AppleScript can't tell a private tab from
  a normal one.
- Only the tab in front counts. Audio playing in a background tab doesn't.
- Times are accurate to about the check interval (5 seconds).

## Uninstall

```bash
./uninstall.sh
```

This keeps your recorded history. Use `./uninstall.sh --purge` to delete it too.
