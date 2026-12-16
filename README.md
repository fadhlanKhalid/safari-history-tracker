# safari-history-tracker

Safari's History tells you *which* pages you opened, but not *how long* you
spent on them. This tool records that: every page you look at in Safari, with
the time it came to the front and the time you left it.

![Dashboard](docs/dashboard.png)

## How it works

A small background script checks every 5 seconds. When Safari is the app in
front and you're using the Mac, it asks Safari for the URL and title of the
current tab. Consecutive checks of the same page become one visit with a start
and end time, saved in a local database at `~/.safari-time/history.db`.

Time is **not** counted when:

- another app is in front (Safari in the background doesn't count),
- you've been idle for 2 minutes or more (no keyboard or mouse input). When
  that happens, the visit ends at your last input, not 2 minutes later. A
  **video** playing in Safari keeps time counting; background music doesn't.
- the screen is locked or the Mac is asleep,
- the tab is Safari's Start Page, a blank tab or a settings page.

It needs nothing beyond macOS: no Xcode, no Python, no browser extension. Your
data stays on your Mac, readable only by your user account.

## Install

```bash
git clone https://github.com/fadhlanKhalid/safari-history-tracker.git
```

```bash
cd safari-history-tracker && ./install.sh
```

The installer starts the tracker, adds a `safari-time` command and then waits
for you to switch to Safari. macOS will ask whether **"bash"** (or
**"osascript"**) may control **"Safari"**: click **OK**. The installer confirms
when recording works; press Enter to skip the wait. If `~/.local/bin` isn't on
your PATH yet, it offers to add it to your shell's startup file (the uninstaller
takes that line out again).

> **What that permission means.** The tracker is a script, so macOS names the
> program that runs it, not the tracker. The grant applies to that program, so
> other scripts it runs for your account could also control Safari. The tracker
> only reads the URL and title of the front tab.

The tracker starts by itself at every login.

## Use

| Command | What it does |
|---|---|
| `safari-time` | Today's time per site, in the terminal |
| `safari-time report` | Opens the dashboard for the last 90 days. `report 7` or `report all` change the period; `--no-open` only writes the file. |
| `safari-time today` / `yesterday` | Time per site today or yesterday, in the terminal |
| `safari-time week` | Time per site over the last 7 days |
| `safari-time day 2026-03-14` | Time per site on one day (`day yesterday`, `day -3`; no date = today) |
| `safari-time site youtube.com 30` | One site over the last 30 days (or `all`): total, each day, and its top pages |
| `safari-time log 50` | The last 50 visits, with start, end and duration |
| `safari-time export visits.csv` | Everything as CSV (opens in Numbers or Excel) |
| `safari-time status` | Is it running, is it allowed to read Safari, what it's recording right now, and today's total |
| `safari-time config` | Show the settings and the values in use; `config --edit` edits them and restarts the tracker |
| `safari-time restart` | Restart the tracker and confirm it came back |
| `safari-time uninstall` | Stop and remove the tracker; it asks whether to delete your history too |
| `safari-time version` | The installed version |

The dashboard is a snapshot: run `safari-time report` again to refresh it. In
it you can:

- pick a range or a single day (‹ › or the arrow keys step through days; a
  single day zooms in on the hours you were browsing),
- on "All" (or any range over a month), see every day as a square in a
  calendar, darker for more time, and click one to open that day,
- click a site (in the list or the legend) to focus on it, and press Esc to go back,
- search titles and URLs (a chip shows the search is on; × clears it),
- hover over the timeline to see each visit, or Tab into it and use the arrow keys,
- bookmark a view: the address keeps the filters.

## Settings

Pass them to the installer (re-running it keeps your history and your other
settings):

```bash
./install.sh --interval 10 --idle-limit 300
```

| Option | Default | Meaning |
|---|---|---|
| `--interval N` | `5` | Seconds between checks |
| `--idle-limit N` | `120` | Seconds without keyboard or mouse input before time stops counting |
| `--no-video` / `--video` | video on | Whether a playing video keeps time counting while you're idle |

They're saved in `~/.safari-time/config`; `safari-time config --edit` changes
them and restarts the tracker. Each line is `NAME=number` (any letter case), and
re-running the installer keeps your comments; the file is read as
settings, never run as a script. Invalid values fall back to the defaults, and
`safari-time status` shows exactly which line is wrong.

## Troubleshooting

Run `safari-time status`. It tells you:

- **"macOS is blocking access to Safari's tabs"**: open *System Settings →
  Privacy & Security → Automation*, find **bash** (or **osascript**), turn on
  **Safari**; recording resumes by itself within a few seconds. If **bash** isn't in that list,
  macOS hasn't asked yet: run `safari-time restart` and open a page in
  Safari. If you once clicked *Don't Allow* and it never asks again, run
  `tccutil reset AppleEvents` (this makes macOS ask again for **every** app's
  Automation permission), then restart the tracker and open a page.
- **"Some settings … are invalid"**: run `safari-time config --edit`. Each line
  is `NAME=number`, e.g. `INTERVAL=10`. Re-running `./install.sh` also resets
  invalid values to the defaults.
- **"Tracker not running"** or **"keeps restarting"**: run `./install.sh`
  again. Its log is `~/.safari-time/tracker.log`.

## Notes

- **Private windows are recorded too.** AppleScript can't tell a private tab
  from a normal one.
- Only the tab in front counts. Local files (`file://`) are listed as "Local
  files"; the dashboard itself is never counted.
- Times are accurate to a few seconds. While you stay on one page, its time is
  saved every 15 seconds; the commands and a fresh report still count it up to
  the moment you run them.
- The dashboard is a file in `~/.safari-time/dashboard.html`. If you reopen it
  more than an hour after making it, it tells you it's a snapshot, and "so far
  today" comparisons use the time it was made.

## Uninstall

```bash
safari-time uninstall
```

It asks whether to delete your recorded history too (`--purge` deletes it without asking). To withdraw
the Safari permission, turn it off under *System Settings → Privacy & Security
→ Automation → bash* (or *osascript*).
