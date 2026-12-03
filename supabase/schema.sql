-- Bukhara Scores: the online store. Applied to the Supabase project "Bukhara"
-- (ref resznqexanlfbhhvdpqj) on 2026-12-03. This file is the record of what is there;
-- it holds NO family code. The code is set separately with public.bk_set_code (see
-- the bottom of this file), typed by Gautam in the Supabase SQL editor.
--
-- Design: docs/superpowers/specs/2026-12-03-players-stats-online-design.md
--
-- Access model: the four tables are locked (row security on, no policies, all
-- privileges revoked from the public roles). The public ("anon") key can only call
-- the bk_hello / bk_pull / bk_push / bk_merge functions, and each one checks the
-- family code first. A wrong code gets nothing back but an error word.

create extension if not exists pgcrypto with schema extensions;

-- A player. Deleting sets deleted=true and clears the name, so games they played
-- show "Former player". merged_into points at the player they were merged into;
-- bk_push follows it, so a game logged offline on an old id lands on the right one.
create table public.players(
  id          text primary key check (length(id) between 1 and 64),
  name        text not null default '' check (length(name) <= 60),
  hidden      boolean not null default false,
  deleted     boolean not null default false,
  merged_into text references public.players(id),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index players_updated_at on public.players(updated_at);

-- A finished game. id is the number the phone gave it when it was logged (the old
-- archive id for carried-over games), so the same game can never be added twice.
-- rounds is [[a,b],...], a = side_a's score for that round.
create table public.games(
  id         bigint primary key,
  played_on  date not null,
  side_a     text[] not null check (array_length(side_a,1) = 2),
  side_b     text[] not null check (array_length(side_b,1) = 2),
  rounds     jsonb not null default '[]' check (jsonb_typeof(rounds) = 'array'),
  ended_at   timestamptz,
  deleted    boolean not null default false,
  updated_at timestamptz not null default now()
);
create index games_updated_at on public.games(updated_at);

-- The family code, only as a bcrypt hash. One row at most.
create table public.family(
  only_row  boolean primary key default true check (only_row),
  code_hash text not null
);

-- One row per wrong code, kept for an hour. Ten in the last hour locks everyone out
-- until the oldest one ages out, so the code cannot be found by trying.
create table public.wrong_tries(at timestamptz not null default now());
create index wrong_tries_at on public.wrong_tries(at);

alter table public.players     enable row level security;
alter table public.games       enable row level security;
alter table public.family      enable row level security;
alter table public.wrong_tries enable row level security;
revoke all on public.players, public.games, public.family, public.wrong_tries
  from anon, authenticated;

-- 'ok' | 'wrong' | 'locked' | 'not_set'. Records a wrong try. Never raises, because a
-- raise would roll back the wrong-try row and make guessing free.
create function public.bk_code_ok(p_code text) returns text
language plpgsql security definer set search_path = public, extensions as $$
declare h text;
begin
  delete from wrong_tries where at < now() - interval '1 hour';
  if (select count(*) from wrong_tries) >= 10 then return 'locked'; end if;
  select code_hash into h from family;
  if h is null then return 'not_set'; end if;
  if p_code is not null and crypt(trim(p_code), h) = h then return 'ok'; end if;
  insert into wrong_tries default values;
  return 'wrong';
end $$;

-- Where a player id ends up after merges (follows at most 20 hops).
create function public.bk_follow(p_id text) returns text
language plpgsql stable security definer set search_path = public as $$
declare cur text := p_id; nxt text; i int := 0;
begin
  loop
    select merged_into into nxt from players where id = cur;
    exit when nxt is null or i >= 20;
    cur := nxt; i := i + 1;
  end loop;
  return cur;
end $$;

-- Is the code right? Used when it is typed.
create function public.bk_hello(p_code text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare s text := bk_code_ok(p_code);
begin
  return jsonb_build_object('ok', s = 'ok', 'error', case when s = 'ok' then null else s end);
end $$;

-- Everything changed since p_since (null = everything). The 5-minute overlap covers
-- a write that committed just after the last pull's clock reading; the phone merges
-- by id, so seeing a row twice is harmless.
create function public.bk_pull(p_code text, p_since timestamptz) returns jsonb
language plpgsql security definer set search_path = public as $$
declare s text := bk_code_ok(p_code);
begin
  if s <> 'ok' then return jsonb_build_object('ok', false, 'error', s); end if;
  return jsonb_build_object('ok', true, 'now', now(),
    'players', coalesce((select jsonb_agg(to_jsonb(p)) from players p
                 where p_since is null or p.updated_at > p_since - interval '5 minutes'), '[]'),
    'games',   coalesce((select jsonb_agg(to_jsonb(g)) from games g
                 where p_since is null or g.updated_at > p_since - interval '5 minutes'), '[]'));
end $$;

-- Save players and games. Later to arrive wins (updated_at is the server's clock).
-- p_add_only: carry-over and Load backup file; adds what is missing, changes nothing.
-- A deleted player or game is never brought back by a late edit.
-- Returns the ids it could not take, with the reason, so the phone can say so.
create function public.bk_push(p_code text, p_players jsonb, p_games jsonb,
                               p_add_only boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
declare s text := bk_code_ok(p_code); r record; a text[]; b text[];
        bad jsonb := '[]';
begin
  if s <> 'ok' then return jsonb_build_object('ok', false, 'error', s); end if;

  for r in select * from jsonb_to_recordset(coalesce(p_players, '[]'))
           as x(id text, name text, hidden boolean, deleted boolean) loop
    insert into players(id, name, hidden, deleted)
    values (r.id, case when coalesce(r.deleted,false) then '' else coalesce(trim(r.name),'') end,
            coalesce(r.hidden,false), coalesce(r.deleted,false))
    on conflict (id) do update set
      name = case when excluded.deleted then '' else excluded.name end,
      hidden = excluded.hidden, deleted = excluded.deleted, updated_at = now()
    where not players.deleted and not p_add_only;
  end loop;

  for r in select * from jsonb_to_recordset(coalesce(p_games, '[]'))
           as x(id bigint, played_on date, side_a text[], side_b text[], rounds jsonb,
                ended_at timestamptz, deleted boolean) loop
    if coalesce(array_length(r.side_a,1),0) <> 2 or coalesce(array_length(r.side_b,1),0) <> 2 then
      bad := bad || jsonb_build_object('id', r.id, 'why', 'not_four_players'); continue;
    end if;
    a := array[bk_follow(r.side_a[1]), bk_follow(r.side_a[2])];
    b := array[bk_follow(r.side_b[1]), bk_follow(r.side_b[2])];
    if (select count(distinct v) from unnest(a || b) v) <> 4 then
      bad := bad || jsonb_build_object('id', r.id, 'why', 'same_player_twice'); continue;
    end if;
    if (select count(*) from players where id = any(a || b)) <> 4 then
      bad := bad || jsonb_build_object('id', r.id, 'why', 'unknown_player'); continue;
    end if;
    if jsonb_typeof(r.rounds) <> 'array' or jsonb_array_length(r.rounds) > 500 then
      bad := bad || jsonb_build_object('id', r.id, 'why', 'bad_rounds'); continue;
    end if;
    insert into games(id, played_on, side_a, side_b, rounds, ended_at, deleted)
    values (r.id, r.played_on, a, b, r.rounds, r.ended_at, coalesce(r.deleted,false))
    on conflict (id) do update set
      played_on = excluded.played_on, side_a = excluded.side_a, side_b = excluded.side_b,
      rounds = excluded.rounds, ended_at = excluded.ended_at, deleted = excluded.deleted,
      updated_at = now()
    where not games.deleted and not p_add_only;
  end loop;

  return jsonb_build_object('ok', true, 'rejected', bad);
end $$;

-- Merge player p_from into p_into: every game moves across, then p_from is removed.
-- Refused if both played in the same game (the game would have one person twice).
create function public.bk_merge(p_code text, p_from text, p_into text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare s text := bk_code_ok(p_code); n int;
begin
  if s <> 'ok' then return jsonb_build_object('ok', false, 'error', s); end if;
  p_into := bk_follow(p_into);
  if p_from = p_into
     or not exists (select 1 from players where id = p_from and not deleted)
     or not exists (select 1 from players where id = p_into and not deleted) then
    return jsonb_build_object('ok', false, 'error', 'no_such_player');
  end if;
  if exists (select 1 from games where not deleted
             and p_from = any(side_a || side_b) and p_into = any(side_a || side_b)) then
    return jsonb_build_object('ok', false, 'error', 'same_game');
  end if;
  update games set side_a = array_replace(side_a, p_from, p_into),
                   side_b = array_replace(side_b, p_from, p_into), updated_at = now()
   where p_from = any(side_a || side_b) and not deleted;
  get diagnostics n = row_count;
  update players set merged_into = p_into, deleted = true, name = '', updated_at = now()
   where id = p_from;
  return jsonb_build_object('ok', true, 'moved', n);
end $$;

-- Set or change the family code. Only callable from the SQL editor, never by the app.
create function public.bk_set_code(p_code text) returns text
language plpgsql security definer set search_path = public, extensions as $$
begin
  if p_code is null or length(trim(p_code)) < 6 then
    raise exception 'The family code needs at least 6 characters';
  end if;
  insert into family(only_row, code_hash) values (true, crypt(trim(p_code), gen_salt('bf')))
  on conflict (only_row) do update set code_hash = excluded.code_hash;
  delete from wrong_tries;
  return 'Family code saved';
end $$;

revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function public.bk_hello(text), public.bk_pull(text, timestamptz),
  public.bk_push(text, jsonb, jsonb, boolean), public.bk_merge(text, text, text)
  to anon;

-- To set or change the family code, paste this ONE line in the Supabase SQL editor,
-- with your code between the quotes (at least 6 characters):
--   select public.bk_set_code('your code here');

-- ---- Added 2026-12-03 (Gautam chose a live scoreboard and keep-awake) ----

-- The game being scored right now, one row per phone. names are the two side labels
-- as the scoring phone shows them, so watchers need not have synced new players.
-- Rows older than 2 days are removed by bk_live_put, so the table stays tiny.
create table public.live(
  device     text primary key check (length(device) between 1 and 64),
  game_id    bigint not null,
  names      text[] not null check (array_length(names,1) = 2),
  rounds     jsonb not null default '[]' check (jsonb_typeof(rounds) = 'array'),
  played_on  date,
  ended      boolean not null default false,
  updated_at timestamptz not null default now()
);
alter table public.live enable row level security;
revoke all on public.live from anon, authenticated;

create function public.bk_live_put(p_code text, p_device text, p_game_id bigint, p_names text[],
                                   p_rounds jsonb, p_played_on date, p_ended boolean) returns jsonb
language plpgsql security definer set search_path = public as $$
declare s text := bk_code_ok(p_code);
begin
  if s <> 'ok' then return jsonb_build_object('ok', false, 'error', s); end if;
  if jsonb_typeof(p_rounds) <> 'array' or jsonb_array_length(p_rounds) > 500 then
    return jsonb_build_object('ok', false, 'error', 'bad_rounds');
  end if;
  delete from live where updated_at < now() - interval '2 days';
  insert into live(device, game_id, names, rounds, played_on, ended)
  values (p_device, p_game_id, p_names, p_rounds, p_played_on, coalesce(p_ended,false))
  on conflict (device) do update set game_id = excluded.game_id, names = excluded.names,
    rounds = excluded.rounds, played_on = excluded.played_on, ended = excluded.ended,
    updated_at = now();
  return jsonb_build_object('ok', true);
end $$;

-- Live games from the last 6 hours that have not ended, newest first.
create function public.bk_live_get(p_code text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare s text := bk_code_ok(p_code);
begin
  if s <> 'ok' then return jsonb_build_object('ok', false, 'error', s); end if;
  return jsonb_build_object('ok', true, 'now', now(), 'live',
    coalesce((select jsonb_agg(to_jsonb(l) order by l.updated_at desc) from live l
              where not l.ended and l.updated_at > now() - interval '6 hours'), '[]'));
end $$;

-- Keep-awake knock from GitHub. Touches the database, returns nothing private, and does
-- not take a family code, so it never counts as a wrong try.
create function public.bk_ping() returns text
language sql security definer set search_path = public as $$
  select case when count(*) >= 0 then 'awake' end from games;
$$;

revoke execute on function public.bk_live_put(text, text, bigint, text[], jsonb, date, boolean),
  public.bk_live_get(text), public.bk_ping() from public, anon, authenticated;
grant execute on function public.bk_live_put(text, text, bigint, text[], jsonb, date, boolean),
  public.bk_live_get(text), public.bk_ping() to anon;
