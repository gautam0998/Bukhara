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
-- A deleted player or game is never brought back by a late edit. A game comes back only
-- when the phone says so (restore: Undo, or Restore in History).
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
                ended_at timestamptz, deleted boolean, restore boolean) loop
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
    where (not games.deleted or coalesce(r.restore, false)) and not p_add_only;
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
-- ---- Added 2026-12-17: shared tables, so several phones score one game at once ----
--
-- A "table" is the game being scored, online. Any phone with the family code can join it
-- and add rounds. Rounds are rows with a stable key; a phone can enter both pairs' scores
-- (a whole round) or only its own pair's (one side), which fills the earliest round still
-- waiting for that side. Every change is an op with a key made on the phone, so an op
-- that is sent twice (a reply lost to bad signal) is only applied once.
create table public.tables(
  game_id    bigint primary key,
  lineup     text[] check (lineup is null or array_length(lineup,1) = 4),
  names      text[] not null default array['',''] check (array_length(names,1) = 2),
  played_on  date,
  ended      boolean not null default false,
  seen       jsonb not null default '{}',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table public.table_rounds(
  id      bigserial primary key,
  game_id bigint not null references public.tables(game_id) on delete cascade,
  key     text not null unique check (length(key) between 1 and 64),
  a       int check (a between -100000 and 100000),
  b       int check (b between -100000 and 100000),
  gone    boolean not null default false,   -- removed; kept so Undo can put it back
  check (a is not null or b is not null)
);
create index table_rounds_game on public.table_rounds(game_id, id);
create table public.table_ops(
  key      text primary key check (length(key) between 1 and 64),
  game_id  bigint not null references public.tables(game_id) on delete cascade,
  round_id bigint
);
alter table public.tables       enable row level security;
alter table public.table_rounds enable row level security;
alter table public.table_ops    enable row level security;
revoke all on public.tables, public.table_rounds, public.table_ops from anon, authenticated;

-- The whole state of one table, as the phones read it.
create function public.bk_table_state(p_game bigint) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('ok', true, 'now', now(),
    'table', jsonb_build_object('game_id', t.game_id, 'lineup', t.lineup, 'names', t.names,
       'played_on', t.played_on, 'ended', t.ended, 'updated_at', t.updated_at,
       'phones', (select count(*) from jsonb_each_text(t.seen) e
                  where e.value::timestamptz > now() - interval '40 seconds')),
    'rounds', coalesce((select jsonb_agg(jsonb_build_object('k', r.key, 'a', r.a, 'b', r.b) order by r.id)
                        from table_rounds r where r.game_id = t.game_id and not r.gone), '[]'))
  from tables t where t.game_id = p_game;
$$;

-- One call does everything: p_meta (optional) creates or updates the table; p_ops
-- (in order) are add / set / del / undel; the answer is the table as it now stands.
--   meta: {lineup:[4 ids], names:[2], played_on, rounds:[{k,a,b}] (replaces all), ended}
--   add:  {op:'add', key, a, b}   both given: a new round. One given: fills that side
--                                 in the earliest round missing it, else a new round.
--   set:  {op:'set', key, side:'a'|'b', v}   key is the round's key or the add's key
--   del:  {op:'del', key}
--   undel:{op:'undel', key, a, b}   takes a del back, in its old place; a and b are only
--                                 used if the round is no longer there at all
-- Ops sent to a table that has ended are dropped; the answer says ended.
create function public.bk_table(p_code text, p_game bigint, p_device text, p_meta jsonb, p_ops jsonb)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare s text := bk_code_ok(p_code); t record; o jsonb; r jsonb; rid bigint; va int; vb int;
        side text; n int; dropped int := 0;
begin
  if s <> 'ok' then return jsonb_build_object('ok', false, 'error', s); end if;
  if p_device is null or length(p_device) not between 1 and 64 then
    return jsonb_build_object('ok', false, 'error', 'bad_device');
  end if;
  if p_ops is not null and (jsonb_typeof(p_ops) <> 'array' or jsonb_array_length(p_ops) > 200) then
    return jsonb_build_object('ok', false, 'error', 'bad_ops');
  end if;

  if p_meta is not null and jsonb_typeof(p_meta) = 'object' then
    insert into tables(game_id) values (p_game) on conflict do nothing;
    perform 1 from tables where game_id = p_game for update;
    if p_meta ? 'lineup' and jsonb_typeof(p_meta->'lineup') = 'array'
       and jsonb_array_length(p_meta->'lineup') = 4 then
      update tables set lineup = array(select jsonb_array_elements_text(p_meta->'lineup'))
       where game_id = p_game;
    end if;
    if p_meta ? 'names' and jsonb_typeof(p_meta->'names') = 'array'
       and jsonb_array_length(p_meta->'names') = 2 then
      update tables set names = array(select left(x, 140) from jsonb_array_elements_text(p_meta->'names') x)
       where game_id = p_game;
    end if;
    if p_meta ? 'played_on' and (p_meta->>'played_on') ~ '^\d{4}-\d{2}-\d{2}$' then
      update tables set played_on = (p_meta->>'played_on')::date where game_id = p_game;
    end if;
    if p_meta ? 'ended' then
      update tables set ended = coalesce((p_meta->>'ended')::boolean, false) where game_id = p_game;
    end if;
    if p_meta ? 'rounds' and jsonb_typeof(p_meta->'rounds') = 'array'
       and jsonb_array_length(p_meta->'rounds') <= 500 then
      delete from table_rounds where game_id = p_game;
      delete from table_ops where game_id = p_game;
      for r in select * from jsonb_array_elements(p_meta->'rounds') loop
        if (r->>'a') is null and (r->>'b') is null then continue; end if;
        insert into table_rounds(game_id, key, a, b)
        values (p_game, r->>'k', (r->>'a')::int, (r->>'b')::int)
        on conflict (key) do nothing;
      end loop;
    end if;
  end if;

  select * into t from tables where game_id = p_game for update;
  if not found then return jsonb_build_object('ok', false, 'error', 'no_table'); end if;

  update tables set seen = coalesce((select jsonb_object_agg(e.key, e.value) from jsonb_each_text(seen) e
                                     where e.value::timestamptz > now() - interval '10 minutes'), '{}')
                           || jsonb_build_object(p_device, now()),
                    updated_at = case when p_meta is not null or coalesce(jsonb_array_length(p_ops),0) > 0
                                      then now() else updated_at end
   where game_id = p_game;

  for o in select * from jsonb_array_elements(coalesce(p_ops, '[]')) loop
    if t.ended then
      dropped := dropped + 1; continue;
    end if;
    if (o->>'key') is null or length(o->>'key') > 64 then continue; end if;
    if o->>'op' = 'add' then
      if exists (select 1 from table_ops where key = o->>'key') then continue; end if;
      va := (o->>'a')::int; vb := (o->>'b')::int;
      if va is null and vb is null then continue; end if;
      if abs(coalesce(va,0)) > 100000 or abs(coalesce(vb,0)) > 100000 then continue; end if;
      select count(*) into n from table_rounds where game_id = p_game and not gone;
      rid := null;
      if va is null then
        select id into rid from table_rounds where game_id = p_game and not gone and b is null order by id limit 1;
        if rid is not null then update table_rounds set b = vb where id = rid; end if;
      elsif vb is null then
        select id into rid from table_rounds where game_id = p_game and not gone and a is null order by id limit 1;
        if rid is not null then update table_rounds set a = va where id = rid; end if;
      end if;
      if rid is null then
        if n >= 500 then continue; end if;
        insert into table_rounds(game_id, key, a, b) values (p_game, o->>'key', va, vb)
        on conflict (key) do nothing returning id into rid;
      end if;
      insert into table_ops(key, game_id, round_id) values (o->>'key', p_game, rid) on conflict do nothing;
    elsif o->>'op' in ('set', 'del', 'undel') then
      select id into rid from table_rounds where game_id = p_game and key = o->>'key';
      if rid is null then
        select round_id into rid from table_ops where game_id = p_game and key = o->>'key';
      end if;
      if o->>'op' = 'undel' then
        update table_rounds set gone = false where id = rid;
        if not found then
          va := (o->>'a')::int; vb := (o->>'b')::int;
          select count(*) into n from table_rounds where game_id = p_game and not gone;
          if (va is null and vb is null) or n >= 500
             or abs(coalesce(va,0)) > 100000 or abs(coalesce(vb,0)) > 100000 then continue; end if;
          insert into table_rounds(game_id, key, a, b) values (p_game, o->>'key', va, vb)
          on conflict (key) do nothing;
        end if;
        continue;
      end if;
      if rid is null then continue; end if;
      if o->>'op' = 'del' then
        update table_rounds set gone = true where id = rid;
      else
        side := o->>'side';
        if (o->>'v') is null or abs((o->>'v')::int) > 100000 then continue; end if;
        if side = 'a' then update table_rounds set a = (o->>'v')::int where id = rid;
        elsif side = 'b' then update table_rounds set b = (o->>'v')::int where id = rid; end if;
      end if;
    end if;
  end loop;

  return bk_table_state(p_game) || jsonb_build_object('dropped', dropped);
end $$;

-- Tables still being played (not ended), newest first. A game with rounds is listed until it
-- is finished, since games run over several days; one with no rounds only for 12 hours.
-- (Changed 2026-12-22: every table used to drop off the list after 12 hours.)
-- Also tidies up: ended tables go after 2 days, ones never scored after 30. An unfinished
-- game with scores is never removed.
create function public.bk_tables(p_code text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare s text := bk_code_ok(p_code);
begin
  if s <> 'ok' then return jsonb_build_object('ok', false, 'error', s); end if;
  delete from tables t where (t.ended and t.updated_at < now() - interval '2 days')
    or (not t.ended and t.updated_at < now() - interval '30 days'
        and not exists (select 1 from table_rounds r where r.game_id = t.game_id and not r.gone));
  return jsonb_build_object('ok', true, 'now', now(), 'tables',
    coalesce((select jsonb_agg(x.j order by x.u desc) from (
      select t.updated_at u, jsonb_build_object('game_id', t.game_id, 'lineup', t.lineup, 'names', t.names,
        'played_on', t.played_on, 'updated_at', t.updated_at,
        'phones', (select count(*) from jsonb_each_text(t.seen) e
                   where e.value::timestamptz > now() - interval '40 seconds'),
        'rounds', coalesce((select jsonb_agg(jsonb_build_object('k', r.key, 'a', r.a, 'b', r.b) order by r.id)
                            from table_rounds r where r.game_id = t.game_id and not r.gone), '[]')) j
      from tables t where not t.ended
        and (t.updated_at > now() - interval '12 hours'
             or exists (select 1 from table_rounds r where r.game_id = t.game_id and not r.gone))) x), '[]'));
end $$;

revoke execute on function public.bk_table_state(bigint),
  public.bk_table(text, bigint, text, jsonb, jsonb), public.bk_tables(text)
  from public, anon, authenticated;
grant execute on function public.bk_table(text, bigint, text, jsonb, jsonb), public.bk_tables(text) to anon;
