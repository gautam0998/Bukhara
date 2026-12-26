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

### Scoring together (shared tables)

Every game scored on a phone with the family code is a **table** online. A phone
with an empty board opens it by itself. If that phone has its own game going, has left the
table, or there is more than one, it is on This game under **At the table now**: tap **Join**.
A game stays there until it is logged or discarded, even over several days. From then on every phone at the
table adds, edits and removes rounds, and each sees the others' changes within about three
seconds. The strip above the team cards says how many other phones are there.

- **This phone enters: Both / ♥ only / ♠ only.** Usually each pair scores on its own phone:
  pick your pair's suit and type only your own score. A round fills in as each pair adds
  theirs; until then it shows *waiting…* on the score pad and "waiting for ♥" on the entry
  panel. One phone can still enter both scores.
- Two phones on **Both** that add at the same moment make two rounds, not one lost one; remove
  the extra with its ×.
- **Finish & log game** on any phone logs it once and clears the board on every phone.
  **Discard** ends it for everyone too. **Leave** takes just this phone away.
- **Undo:** removing a round, changing a score, discarding a game or deleting a logged game
  shows an **Undo** button for 20 seconds. After that, a deleted game is still under
  **Deleted games** at the bottom of History, on every phone, with a **Restore** button; for
  the game on the board there are restore points in Settings. Deleting a player can't be undone.
- No signal: the phone keeps scoring and sends its rounds when it is back online.

Online this is `bk_table` and `bk_tables` in `supabase/schema.sql` (tables `tables`,
`table_rounds`, `table_ops`). Each change carries a key made on the phone, so a change sent
twice over bad signal still counts once. Ended tables are tidied away after two days. The older
watch-only live scoreboard (`live`, `bk_live_*`) is no longer used by the app.

### The family code

Nothing online can be read or changed without the family code. It is never in this repo.

- **Set or change it (once, by the owner):** Supabase → project Bukhara → SQL editor →
  paste and run `select public.bk_set_code('your code');` (at least 6 characters).
  Only a scrambled copy is stored, so nobody can look the code up later, not even in
  Supabase; if it is forgotten, set a new one. Changing it asks every phone for the new one.
- **On each phone (once):** the app shows "Type the family code" on This game. It is also
  under Settings → Online saving, where a phone that has the code can also show it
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

## Who is leading, and by how much

The only difference the app shows is the lead: how far ahead one pair is of the other on
running totals. It never shows the margin of a single round.

- **Under the two team cards:** who is ahead and by how much ("♥ Gautam & Radhika ahead · by 240"),
  with a bar that pulls towards the leading pair's card. Level scores read "All square".
- **After each round:** the round's card says who took it and where the lead stands now
  ("lead by 240", "take the lead by 30", "still ahead by 140").
- **In History:** each game says who won and by how much.
- **On the share image:** a **Lead** column says who led after every round and by how much,
  and the chart shades the space between the two lines in the leader's colour.

## Celebrations

- **A finished round** is dealt onto the table as a playing card: its rank is the round number and
  its suit the pair that took it, with both scores and where the lead now stands. The
  card then slides into that pair's team card, and the totals count up as it lands. Tap anywhere to
  skip it. On a shared table every phone shows it, also for a round finished on another phone.
  Joining a table, undoing a removed round, reopening a game and restore points show nothing.
- **A finished game** (Finish & log game) fills the screen: the winning pair's ace with a crown,
  the final score counting up, the margin, rounds won, and confetti. **Share scoreboard image**
  is right there. Every phone at the table sees it when one of them logs the game.
- **Reaching 1000** is on the round's card too. If both pairs get there in the same round the
  banner says so once ("Both pairs reached 1000 in round 5"), and one **Done** answers for both.
- A phone set to **reduce motion** gets none of the movement: a one-line message for the round,
  and a still screen for the end of a game.

A game is won by the higher total when it is logged; equal totals are "All square".

## Sharing vs backing up

These are two different jobs and the app treats them separately.

**Sharing** uses **Share scoreboard image**, which draws a PNG poster of one game. From the
top: who is in front (or who won) and by how much; both team cards with the lead on a brass
disc between them; a chart of both running totals with the lead shaded in the leader's colour;
every round with its scores, running totals and the lead after it; three facts (rounds won,
best round, biggest lead); and, once games are logged, this pairing's record against the other. The button
is on This game, on the end-of-game screen, and on every logged game in History (**Share
image**), so a game can still be shared after it is logged.
Photos appear straight in a WhatsApp chat, so nobody has to tap or open anything. On a
phone this opens the share sheet directly; on a desktop it downloads the image.

A picture cannot be read back in. WhatsApp recompresses images and strips metadata, so
anything hidden inside the file is destroyed. Never treat a screenshot as a backup.

## Settings (backup and the app's link)

Everything below lives in the **Settings** tab (it used to be called Backup). At the top, **The app's link** shows the address with **Copy link** and **Share link**, to send to family.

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
penalty. Negative numbers show in violet throughout, including running totals that dip
below zero.

The 1000 flag tracks where a team stands right now. If penalties drag them back under
1000 the flag clears and the acknowledgement resets, so crossing again prompts afresh.

## Dates

Each game carries a date, defaulting to the day it was played. Tap the date on the entry
panel to change it. Logged games have their own editable date in the History tab, useful
when you record a game the morning after.

## Typefaces

Fraunces (a classic serif, like the indices on a deck) for the wordmark, the team totals and
player names in Stats; IBM Plex Sans for text; IBM Plex Mono for the score pad and labels. Loaded from Google Fonts with `display=swap`, so a cold offline start falls back
to the system stack rather than showing nothing. The service worker caches the font files
after the first online visit, which is why its fetch handler stores opaque cross-origin
responses as well as same-origin ones.

## Changing the rules

Everything is in `index.html`:

- Target score: `var TARGET = 1000;` near the top of the script.
- Share image width: `var W=1080` inside `drawCard()`.
- How long a round's card stays up: the two `2010` timers in `startRound()`.
- Team names: editable in the app, tap them.
- Number of restore points: `var MAXSNAP = 20;`

After editing, bump the cache name in `sw.js` (`bukhara-v18` → `bukhara-v19`) so phones
pick up the new version instead of serving the cached old one.

The poster used to end with four series stat boxes and the last six games, controlled by
`arch.slice(-6)`. Both are gone: the picture is about one game, its three fact boxes are
about that game only, and the series win record is the only carry-over.

## Colours

A card table. The page is green baize; anything you score on (team cards, the score pad,
player cards in Stats, the family-code card) is cream card stock with ink on it. The two pairs
are the two colours of a deck.

| | | |
|---|---|---|
| `#0B2E23` | felt | the table everything sits on |
| `#F7F1E3` | card | paper surfaces |
| `#B81F2B` / `#FF8A91` | hearts | Pair 1, on paper / on the felt |
| `#1D1A16` / `#F3EBD8` | spades | Pair 2, on paper / on the felt |
| `#E4B95B` | brass | 1000, the main buttons, live tables |
| `#6A3BD0` / `#C9B0FF` | violet | negative numbers, on paper / on the felt |

Negatives are violet rather than orange so they never look like the red pair, and they always
carry a minus sign too. Every team colour comes with its suit (♥ or ♠) beside it, so nothing
depends on colour alone. In the CSS, paper surfaces carry the class `paper`, which re-declares
the colour variables, so the same `var(--t0)` is dark red on a card and light red on the felt.
