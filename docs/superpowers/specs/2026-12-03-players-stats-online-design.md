# Bukhara Scores: players, partner stats and online saving

Date: 2026-12-03. Owner: Gautam. Status: APPROVED by Gautam 2026-12-03 (after the builder check). Next: an
implementation plan (superpowers:writing-plans).

## Why

Today the app knows two team names ("Ankit & Gautam", "Nidhi & Mummy") and keeps
every score only on the phone that entered it. The family plays with changing
partners, so Gautam wants:

1. A list of **players**, kept over time, with players added, renamed, hidden
   and deleted.
2. Each game set up by **picking 4 players into two pairs**.
3. **Stats** by player and by pairing ("anything that can be useful").
4. Scores **saved properly**: they survive a lost or wiped phone, and every
   phone with the link sees the same record.

## Goals

- Always 2 vs 2. A team has no name of its own; it is shown as its two players
  ("Ankit & Gautam").
- Add a player in two places: inside the game picker (+ New player, name only)
  and in a People list. A name matching an existing one, ignoring case and
  surrounding spaces, prompts "Did you mean Ankit?" instead of creating a twin.
- Hide a player (drops out of the picker, keeps stats, can be brought back).
- Delete a player with **two confirmations**. A player who never played is
  removed outright. A player who played keeps every game; their name is
  removed and they show as "Former player" (Gautam chose this over erasing
  their games, 2026-12-03). The confirm text says how many games they played.
- **Merge two players** (Gautam, 2026-12-03): in People, "Merge X into Y" with
  two confirmations. Every game of X is moved to Y, then X is removed. Needed
  because two phones adding the same name offline makes twins the "Did you
  mean" prompt cannot catch.
- **Edit players on a logged game** (Gautam, 2026-12-03): an "Edit players"
  button on each History game opens the same picker, so a wrong pick can be
  fixed and the stats follow.
- New game starts with the last game's line-up; Swap partners and Change people
  are one tap each.
- A Stats tab:
  | For | Shows |
  |---|---|
  | Each player | games, wins, win %, average final score of their side, best round, minus rounds, current win streak |
  | Each pair | games together, wins, win % |
  | Pair against pair | head-to-head record |
  | Each player | best partner: the partner they have the highest win % with, minimum 3 games together |
- A game is won by the side with the higher final total, the rule the app uses
  today. Equal totals are a tie and count as neither win nor loss.
- All existing games carry across the first time the new version runs.

## Non-goals

- No live shared view of a game in progress. The game being scored lives on
  the scoring phone and goes online when "Finish & log game" is tapped.
- No accounts, logins, emails or phone numbers.
- No change to scoring rules, the 1000 flag, colours or typefaces.
- No other game sizes (1 v 1, 3 players, 3 v 3).

## Anti-goals (a failure even if it works)

- Losing or double-counting any existing game in the carry-over.
- Anyone who finds the public link being able to read or change the scores.
- The app becoming unusable at a table with no signal.
- Anything shared with PhotoStorii: separate Supabase account, separate code,
  nothing in common (Gautam, 2026-12-02).

## Constraints

- GitHub Pages, free plan, so the repo stays **public**. Nothing secret can be
  in the code. The Supabase project link and its public ("anon") key are made
  to be public; the family code is not in the code.
- Plain HTML/JS, no build step, as today. No new libraries: talk to Supabase
  with plain fetch calls.
- Supabase free tier. The scale is one family: tens of players, hundreds of
  games. All stats are worked out on the phone from the full list.

## Approaches considered (for saving)

| | Option | Outcome |
|---|---|---|
| 1 | Cloudflare store | Recommended at first: least extra account work |
| 2 | Google Sheet | Slower, a hand edit to the sheet can break the app |
| 3 | **Supabase** | **Chosen by Gautam**, to keep this completely separate from PhotoStorii |

## How it works

### Where each fact lives

- A player's name and hidden/deleted state: `players` row, written by the
  People screen and the picker.
- A finished game (date, the two pairs, every round): `games` row, written
  when a game is logged or a logged game is edited.
- The game in progress: on the scoring phone only (`bukhara.state.v1`, as today,
  plus the four chosen player ids).
- The family code: on each phone after it is typed once; online only as a hash.
- Restore points: on the phone, as today.

### Online store (Supabase)

- `players`: id, name, hidden, deleted, created_at, updated_at.
- `games`: id (keeps the existing numeric game id so a carried-over game can
  never be added twice), played_on date, side_a two player ids, side_b two
  player ids, rounds as a list of [a, b] pairs, ended_at, updated_at, deleted.
- The tables cannot be read or written directly with the public key. Every read
  and write goes through a small set of database functions that first check
  the family code against its stored hash; a wrong code gets nothing.
- Deleting a logged game marks it deleted (so other phones learn of it) rather
  than erasing the row.
- One scorebook. Gautam sets the family code once during setup by pasting one
  prepared block into the Supabase SQL editor.

### On the phone

- The phone keeps a full copy of players and games, so the app opens and
  shows stats with no signal.
- Changes made offline wait in a queue and are sent when the phone is back
  online; the status line says "Saved on this phone, will send when online"
  versus "Saved online". The two states never look the same.
- On open and when back online, the phone fetches everything changed since its
  last fetch.
- If two phones edit the same logged game, the later edit wins.
- The offline helper (sw.js) must never store or replay Supabase answers. All
  Supabase calls are POSTs, which it already ignores; bump its cache name.

### Carry-over of existing games

- On first connection with the family code, each local game's two team names
  are split on "&" into two players, trimmed, and matched to existing players
  ignoring case; unknown names become new players.
- A team name that does not split into exactly two names (for example a single
  name) is shown on a one-time screen asking which two players it was, before
  anything is uploaded.
- Games are uploaded by their existing id, so running it twice, or on two
  phones holding the same games, adds nothing twice.
- Before carry-over the phone saves a restore point.

### Screens

- Play: the two team cards show the four player names. Before round 1, a
  "Players" button opens the picker. "Reopen game" brings back that game's
  players.
- Picker: pick 4, split into two pairs, + New player.
- History: each game card names its players (already partly true).
- Stats: new tab, layout above.
- People: list with add, rename, hide/show, delete (double confirm).
- Backup: download/load file now includes players. Restore points unchanged.
- Share image: shows the four names; the series line becomes this pairing's
  record against this opposing pairing.

### Calls made after the builder check (Claude's calls, Gautam can overrule)

- **The online record is the master.** Nothing done on one phone can silently
  remove games another phone logged.
  - Restore points restore only this phone's game in progress and line-up.
  - Load a backup file adds games and players not already online (by id); it
    never removes or rolls back anything.
  - "Erase everything" becomes "Clear this phone": it empties this phone's copy
    and the family code; logged games return from online when the code is
    typed again. Nothing in the app erases the online record.
- **Family code:** at least 6 characters, chosen by Gautam. The check function
  refuses after 10 wrong tries in an hour, for everyone, so it cannot be
  guessed by trying. Gautam can change it by pasting a prepared block in
  Supabase; every phone is then asked for the new one.
- **A phone with no code** still scores and logs games on the phone, exactly as
  today; they go online once the code is typed.
- **Reopen game** keeps the game's id. Other phones keep showing the old
  version until it is logged again, which replaces it.
- **"Later edit wins"** means later to arrive at Supabase (its own clock, not the
  phone's). An edit to a game another phone deleted does not bring it back.

## Left to the builder

- Exact layout and wording of the new screens, within the app's existing look.
- The sync queue's internals and retry timing.
- Tab order and whether People sits inside Stats or Backup.

## Decisions after the picture (Gautam, 2026-12-03)

- **People is its own tab**: This game, History, Stats, People, Backup.
- **Live scoreboard: yes, "updates every few seconds".** This replaces the non-goal above.
  The scoring phone sends the score after each round. Other phones see "Live now" on
  This game and can open Watch, which refreshes about every 5 seconds. Behind the same
  family code. One live game per phone; with no signal the watchers see how old the
  last update is.
- **Keep Supabase awake automatically**: a scheduled GitHub run knocks on the project
  every 3 days (the free plan sleeps after 7 days unused). It reads nothing.
