# Bukhara Scores

A scorekeeper for the card game Bukhara. Two teams, one score each per round,
running totals, and a flag when a team reaches 1000 and has to change their game.

Plain HTML, CSS and JavaScript. No build step, no framework, no backend.

**Live:** https://gautam0998.github.io/Bukhara/

Note the capital B. GitHub Pages URLs are case-sensitive in the path, and this repo
is called `Bukhara`.

That link is shareable - WhatsApp, anywhere. Anyone can open it, no account needed.

## How it is deployed

Pages serves `main` from `/ (root)`. Every push rebuilds it; the run shows up under
**Actions** as *pages build and deployment*, and takes about a minute. There is no
build step, so what is in the repo is exactly what is served.

Everything uses relative paths, which is why it works from a project subpath like
`/Bukhara/` with no configuration.

## Install it on your phone

Open the URL in Safari → Share → **Add to Home Screen**. It launches fullscreen with
no browser chrome and works offline, including at a table with no signal.

Chrome on Android offers **Install app** in the menu.

⚠️ **Offline needs all six files present.** `sw.js` installs by calling
`cache.addAll(ASSETS)`, and that call rejects as a whole if a single file 404s, which
silently means no service worker and no offline at all. `icon-512.png` is on that list,
so it has to exist even though nothing on the page displays it. Verified: serving the
app without it leaves zero caches and no registration; with it, six entries and an
active worker.

## Players, stats and saving online

Each game is two pairs picked from a list of players (People tab). Stats are worked out
on the phone from every logged game. Logged games are saved online in a Supabase project
(Bukhara, ref `resznqexanlfbhhvdpqj`), so every family phone sees the same record. The
phone keeps a full copy, so the app works with no signal and sends changes when it can.
The game being scored is also sent after every round, so other phones can watch it live.

### The family code

Nothing online can be read or changed without the family code. It is never in this repo.

- **Set or change it (once, by the owner):** Supabase → project Bukhara → SQL editor →
  paste and run `select public.bk_set_code('your code');` (at least 6 characters).
  Only a scrambled copy is stored, so nobody can look the code up later, not even in
  Supabase; if it is forgotten, set a new one. Changing it asks every phone for the new one.
- **On each phone (once):** the app shows "Type the family code" on This game. It is also
  under Backup → Online saving, where a phone that has the code can also show it
  ("Show the family code"), to read out to someone. A phone without it has nothing to show.
- Ten wrong tries in an hour pause online saving for everyone for that hour.

`supabase/schema.sql` is the record of the online store. The free plan sleeps after 7 days
unused; `.github/workflows/keep-awake.yml` knocks four times a day so it does not, and switches itself back on so GitHub never turns it off.

## How scores are stored (before players, kept for reference)

Scores live in `localStorage` on the device that entered them. Nothing is uploaded
anywhere and there is no account.

That means **each phone keeps its own scores**. Sharing the link lets other people use
the app; it does not show them your game. A shared live scoreboard would need a backend
such as Supabase.

## Sharing vs backing up

These are two different jobs and the app treats them separately.

**Sharing** uses **Share scoreboard image**, which draws a PNG poster of the game just
played: both team cards with their rails, a running-totals chart, and the round-by-round
table. Once games are logged it also carries the series win record, one line of context.
Photos appear straight in a WhatsApp chat, so nobody has to tap or open anything. On a
phone this opens the share sheet directly; on a desktop it downloads the image.

A picture cannot be read back in. WhatsApp recompresses images and strips metadata, so
anything hidden inside the file is destroyed. Never treat a screenshot as a backup.

## Backup

Everything below lives in the **Backup** tab.

| | What it does | Survives |
|---|---|---|
| **Download backup file** | Saves a `.json` file. On iPhone, save to Files or send it to yourself. | A lost or wiped phone |
| **Load a file** | Reads a backup file back in | - |
| **Restore points** | The last 20 states, kept automatically | Accidental deletes and bad edits |
| **Copy & paste** | Backup as text | Moving between devices quickly |

Restore points are stored on the same device, so they don't protect against losing the
phone. Download a file every so often - the status line reminds you after a month.

**Clearing your browser's site data erases everything.** So does deleting the home-screen
app on iOS in some cases. The downloaded file is the only real backup.

## Negative rounds

Each score box has a `+` / `−` picker to its left, defaulting to `+`. Tap it to enter a
penalty. Negative numbers show in orange throughout, including running totals that dip
below zero.

The 1000 flag tracks where a team stands right now. If penalties drag them back under
1000 the flag clears and the acknowledgement resets, so crossing again prompts afresh.

## Dates

Each game carries a date, defaulting to the day it was played. Tap the date on the entry
panel to change it. Logged games have their own editable date in the History tab, useful
when you record a game the morning after.

## Typefaces

Bricolage Grotesque for the wordmark, IBM Plex Sans for text, IBM Plex Mono for every
number. Loaded from Google Fonts with `display=swap`, so a cold offline start falls back
to the system stack rather than showing nothing. The service worker caches the font files
after the first online visit, which is why its fetch handler stores opaque cross-origin
responses as well as same-origin ones.

## Changing the rules

Everything is in `index.html`:

- Target score: `var TARGET = 1000;` near the top of the script.
- Share image width: `var W=1080` inside `drawCard()`.
- Team names: editable in the app, tap them.
- Number of restore points: `var MAXSNAP = 20;`

After editing, bump the cache name in `sw.js` (`bukhara-v7` → `bukhara-v8`) so phones
pick up the new version instead of serving the cached old one.

The poster used to end with four stat boxes and the last six games, controlled by
`arch.slice(-6)`. Both are gone: the picture is about the game just played, and the
series win record is the only carry-over. That knob no longer exists.

## Colours

Taken from the app icon, so the home-screen tile and the app are the same object.

| | | |
|---|---|---|
| `#0E1A18` | felt | the dark green everything sits on |
| `#E8B04B` | gold | team one |
| `#57C4B0` | jade | team two |
| `#E8734A` | flag | reaching 1000, and every negative number |

Gold and jade stay distinguishable under protanopia and deuteranopia, and both carry a
name label beside them, so nothing depends on colour alone.
