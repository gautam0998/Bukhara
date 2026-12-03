# Plan: players, partner stats and online saving

Date: 2026-12-03. Design (APPROVED, not reopened here):
docs/superpowers/specs/2026-12-03-players-stats-online-design.md. Branch: players-and-stats.
main stays as it is (it is what Pages serves) until Gautam says it can go live.

Written in the shape of superpowers:writing-plans (that skill is not installed in the
building session, so this follows its structure by hand): goal, facts, file map, then
small tasks each with how it is checked.

## Goal

Bukhara keeps a list of players, sets up each game as 2 pairs of them, shows stats by
player and pair, and saves every finished game online (Supabase) so every family phone
sees the same record, while still working at a table with no signal.

## Facts and where each one lives

| Fact | Lives in | Written by |
|---|---|---|
| A player's name, hidden, deleted, merged-into | Supabase players row; copy in phone key bukhara.book.v1 | bk_push, bk_merge |
| A finished game (date, two pairs, rounds, deleted) | Supabase games row; copy in bukhara.book.v1 | bk_push |
| The game being scored and its four player ids | phone key bukhara.state.v1 (as today, plus lineup) | the Play screen |
| Changes not yet online | phone key bukhara.queue.v1 (ordered list) | every edit; emptied by the sender |
| Last time this phone fetched | inside bukhara.book.v1 (server clock) | the fetcher |
| The family code | phone key bukhara.code.v1; online only as a bcrypt hash in family | the code screen; bk_set_code |
| Wrong tries in the last hour | Supabase wrong_tries | bk_code_ok |
| Restore points | bukhara.snapshots.v1 as today, game in progress + lineup only | save() |

Stats are never stored: they are worked out from the book every time Stats is shown
(one family, hundreds of games: well under a millisecond per player).

## Online store (DONE 2026-12-03)

supabase/schema.sql, applied to project resznqexanlfbhhvdpqj. Tables locked; the public
key reaches only bk_hello, bk_pull, bk_push, bk_merge, each checking the family code.
Tested from outside with the public key: direct table reads and writes refused; set-code
and the code checker refused; wrong code returns nothing; 10 wrong tries lock everyone for
an hour; add-only never overwrites; a merged player's late offline game lands on the
merged-into player; a deleted game is not revived by a late edit; a game with one player
twice or an unknown player is refused and reported. Trial data and trial code removed.

The project link and the publishable key go in index.html (they are public by design).
The family code is never in the repo.

## File map

| File | Change |
|---|---|
| index.html | everything on the phone: players, picker, People, Stats, sync, carry-over |
| sw.js | cache name bukhara-v7 -> bukhara-v8; it already ignores POST, all Supabase calls are POST |
| supabase/schema.sql | the online store (done) |
| README.md | players, stats, online saving, family code, "Clear this phone", Supabase pause |

One file stays one file: no build step and no libraries (design constraint).

## Tasks

Each task ends with its check run in a real browser (Playwright, Chromium) at 390px,
then 1280px, against a disposable copy served locally, plus the live Supabase project
with a trial code that is removed afterwards.

1. **Book on the phone.** bukhara.book.v1 = {players:{id:row}, games:{id:row}, since}.
   Helpers: playerName(id) ("Former player" when deleted), sideLabel(ids)
   ("Ankit & Gautam"), liveGames(), livePlayers(). Check: unit run in the page.
2. **Queue and sender.** Every edit = apply to the book now + append {kind, payload}
   to the queue. Sender: on open, on "online" event, after each edit, every 60 s while
   items wait; sends in order; on network failure stops and retries later; on
   'wrong'/'locked' stops and asks for the code (never retries a wrong code, because
   every phone retrying would burn the 10 tries); on rejected ids shows them loudly.
   Status line: "Saved online" (green) vs "Saved on this phone, will send when online"
   (orange) vs "Family code needed" vs "Couldn't save N games: ..." Check: no signal
   (Playwright offline), queue grows, back online empties it, status words change.
3. **Fetcher.** bk_pull(since); merge by id, later updated_at wins; keep server "now" as
   since. Check: two browser contexts = two phones.
4. **Family code screen.** Shown once when a code is needed; bk_hello; wrong -> "That's
   not the code", locked -> "Too many wrong tries, try again in an hour". "Clear this
   phone" in Backup forgets book, queue and code (online untouched). Check: wrong,
   locked, right.
5. **Carry-over.** On first right code: restore point first; pull; for each old archive
   game split both team names on "&"; each name matches a player ignoring case and
   spaces, or becomes a new player with id "n:" + lowercased name (so two phones
   carrying over the same names make one player, not twins); a name that does not split
   into exactly two goes to a one-time "Who played?" screen before anything is sent;
   send with add_only, game id = old id. Check: run twice, and on two phones holding
   the same games -> online count equals the original count exactly, totals match.
6. **Picker.** Pick 4 -> two pairs (tap order: first two = gold pair); Swap partners;
   + New player with "Did you mean Ankit?"; hidden players under "Show hidden". New game
   starts with last line-up. Players button visible before round 1 only.
7. **Play cards.** Card names come from the line-up; the old free-text team name input
   becomes a label. A game cannot be logged without 4 players (button explains why).
8. **History card.** Names from the game's own players; "Edit players" opens the picker
   for that game; Reopen keeps the id; Delete marks deleted.
9. **People.** Add, rename, hide/show, delete (two confirms, says games played),
   merge X into Y (two confirms; refused with a plain reason if both played in one game).
10. **Stats.** Player table, pairs, pair vs pair, best partner (min 3 games); ties count
    as neither. Check against a hand-worked example.
11. **Backup.** File now {version:2, book, state}; Load adds only (bk_push add_only);
    restore points restore only the game in progress and line-up.
12. **Share image.** Four names; series line = this pair against this pair.
13. **sw.js** bump; check offline start still works with six cached files and that no
    Supabase answer is cached (cache keys listed).
14. **Full test pass** (see below), README, push branch players-and-stats.

## Tests that must pass before asking to go live

- 390px and 1280px screenshots of every screen; nothing wider than the screen.
- No signal: open, score, log, edit, see stats; status says it waits; back online sends.
- Two phones log different games at the same moment: both online, both phones show both.
- Two phones edit the same game: the later one wins on both.
- Carry-over of a copy of Gautam's real games (from his backup file, if he sends one; else
  a made-up set of the same shape): count, every round and every total identical before
  and after; run twice, no doubles.
- Wrong code: nothing read, nothing written.
- sw.js: offline cold start, and no Supabase response in the cache.

## Not built (and why)

- Live view of a game in progress: a design non-goal. Raised with Gautam separately as a
  new choice, not built unless he picks it.
- Real-time push from Supabase (websockets): not needed for finished games; fetching on
  open and every minute while open is enough for one family.
