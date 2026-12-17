-- Dailies database setup. Paste all of this into Supabase > SQL Editor > New query, then click Run.
-- Safe to run more than once.

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  name text not null check (char_length(name) between 1 and 24),
  tz text default '',
  streak int not null default 0,
  best int not null default 0,
  last_date date,
  joined date not null default current_date
);

create table if not exists public.leagues (
  code text primary key check (code ~ '^[A-Z0-9]{6}$'),
  name text not null check (char_length(name) between 1 and 30),
  owner uuid not null references public.profiles(id) on delete cascade default auth.uid(),
  games text[] not null check (cardinality(games) between 1 and 12),
  mult jsonb not null default '{}',
  custom jsonb not null default '{}',
  period text not null default 'week' check (period in ('week','day')),
  created date not null default current_date
);

create table if not exists public.members (
  league text not null references public.leagues(code) on delete cascade,
  player uuid not null references public.profiles(id) on delete cascade default auth.uid(),
  joined_at timestamptz not null default now(),
  primary key (league, player)
);

create table if not exists public.results (
  player uuid not null references public.profiles(id) on delete cascade default auth.uid(),
  date date not null,
  game text not null check (char_length(game) <= 40),
  label text not null check (char_length(label) <= 40),
  pts int not null check (pts between 0 and 100),
  rank numeric not null default 0,
  num text,
  grid text not null default '' check (char_length(grid) <= 400),
  solved boolean not null default true,
  at timestamptz not null default now(),
  primary key (player, date, game),
  -- the puzzle day must be today somewhere on Earth (covers every time zone)
  check (date between (now() at time zone 'utc')::date - 1 and (now() at time zone 'utc')::date + 1)
);

create table if not exists public.reactions (
  reactor uuid not null references public.profiles(id) on delete cascade default auth.uid(),
  target uuid not null references public.profiles(id) on delete cascade,
  date date not null,
  game text not null,
  emoji text not null check (char_length(emoji) <= 8),
  at timestamptz not null default now(),
  primary key (reactor, target, date, game)
);

create table if not exists public.comments (
  id bigint generated always as identity primary key,
  author uuid not null references public.profiles(id) on delete cascade default auth.uid(),
  target uuid not null references public.profiles(id) on delete cascade,
  date date not null,
  game text not null,
  body text not null check (char_length(body) between 1 and 140),
  at timestamptz not null default now()
);

-- A league's game list can't change after it's made.
create or replace function public.lock_league_games() returns trigger language plpgsql as $$
begin
  if new.games is distinct from old.games or new.custom is distinct from old.custom
     or new.code <> old.code or new.owner <> old.owner then
    raise exception 'A league''s games are locked once it is created';
  end if;
  return new;
end $$;
drop trigger if exists lock_league_games on public.leagues;
create trigger lock_league_games before update on public.leagues for each row execute function public.lock_league_games();

alter table public.profiles enable row level security;
alter table public.leagues enable row level security;
alter table public.members enable row level security;
alter table public.results enable row level security;
alter table public.reactions enable row level security;
alter table public.comments enable row level security;

do $$ declare t text; begin
  foreach t in array array['profiles','leagues','members','results','reactions','comments'] loop
    execute format('drop policy if exists "read %1$s" on public.%1$I', t);
    execute format('create policy "read %1$s" on public.%1$I for select to authenticated using (true)', t);
  end loop;
end $$;

drop policy if exists "own profile insert" on public.profiles;
create policy "own profile insert" on public.profiles for insert to authenticated with check (id = auth.uid());
drop policy if exists "own profile update" on public.profiles;
create policy "own profile update" on public.profiles for update to authenticated using (id = auth.uid()) with check (id = auth.uid());

drop policy if exists "make league" on public.leagues;
create policy "make league" on public.leagues for insert to authenticated with check (owner = auth.uid());
drop policy if exists "commissioner edits" on public.leagues;
create policy "commissioner edits" on public.leagues for update to authenticated using (owner = auth.uid()) with check (owner = auth.uid());

drop policy if exists "join" on public.members;
create policy "join" on public.members for insert to authenticated with check (player = auth.uid());
drop policy if exists "leave" on public.members;
create policy "leave" on public.members for delete to authenticated using (player = auth.uid());

-- Scores: you can add your own, and nobody can edit or delete them afterwards.
drop policy if exists "post score" on public.results;
create policy "post score" on public.results for insert to authenticated with check (player = auth.uid());

drop policy if exists "react" on public.reactions;
create policy "react" on public.reactions for insert to authenticated with check (reactor = auth.uid());
drop policy if exists "change reaction" on public.reactions;
create policy "change reaction" on public.reactions for update to authenticated using (reactor = auth.uid()) with check (reactor = auth.uid());
drop policy if exists "remove reaction" on public.reactions;
create policy "remove reaction" on public.reactions for delete to authenticated using (reactor = auth.uid());

drop policy if exists "comment" on public.comments;
create policy "comment" on public.comments for insert to authenticated with check (author = auth.uid());
drop policy if exists "delete own comment" on public.comments;
create policy "delete own comment" on public.comments for delete to authenticated using (author = auth.uid());

-- Live updates
do $$ declare t text; begin
  foreach t in array array['profiles','leagues','members','results','reactions','comments'] loop
    begin execute format('alter publication supabase_realtime add table public.%I', t);
    exception when duplicate_object then null; end;
  end loop;
end $$;

-- Newer Supabase projects don't give signed-in users access to tables automatically.
-- The row-level security policies above still decide which rows each person can see or change.
grant usage on schema public to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
grant usage, select on all sequences in schema public to authenticated;

-- Finished weeks (seasons). Saved once by a league member after the week ends, then never changed,
-- so later multiplier changes can't rewrite old daily winners or season champions.
create table if not exists public.seasons (
  league text not null references public.leagues(code) on delete cascade,
  week date not null check (extract(isodow from week) = 1),
  winners uuid[] not null default '{}',
  wins jsonb not null default '{}',
  pts jsonb not null default '{}',
  days jsonb not null default '{}',
  top_wins int not null default 0,
  saved_by uuid default auth.uid() references public.profiles(id) on delete set null,
  saved_at timestamptz not null default now(),
  primary key (league, week),
  -- only after the week's Sunday has ended somewhere on Earth
  check (week + 7 <= (now() at time zone 'utc')::date + 1)
);
alter table public.seasons enable row level security;
drop policy if exists "read seasons" on public.seasons;
create policy "read seasons" on public.seasons for select to authenticated using (true);
drop policy if exists "lock season" on public.seasons;
create policy "lock season" on public.seasons for insert to authenticated
  with check (saved_by = auth.uid() and exists (select 1 from public.members m where m.league = seasons.league and m.player = auth.uid()));
grant select, insert on public.seasons to authenticated;
do $$ begin alter publication supabase_realtime add table public.seasons; exception when duplicate_object then null; end $$;

-- Games each player picked for their own Today screen (besides their leagues' games)
alter table public.profiles add column if not exists games text[] not null default '{}';
alter table public.profiles drop constraint if exists profiles_games_size;
alter table public.profiles add constraint profiles_games_size check (cardinality(games) <= 30);

-- Privacy: you can only see yourself and people who share a league with you.
-- Leagues, members and seasons are visible only to that league's members (and its owner).
create index if not exists members_player_idx on public.members (player);

create or replace function public.my_leagues() returns text[]
language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(league), '{}') from members where player = auth.uid();
$$;

create or replace function public.my_mates() returns uuid[]
language sql stable security definer set search_path = public as $$
  select array_append(coalesce(array_agg(distinct b.player), '{}'), auth.uid())
  from members a join members b on b.league = a.league
  where a.player = auth.uid();
$$;

-- Lets someone with an invite code see the league's name and games before joining.
create or replace function public.league_preview(lg text)
returns table (code text, name text, games text[], custom jsonb, players int)
language sql stable security definer set search_path = public as $$
  select l.code, l.name, l.games, l.custom, (select count(*)::int from members m where m.league = l.code)
  from leagues l where l.code = upper(lg);
$$;

revoke execute on function public.my_leagues() from public, anon;
revoke execute on function public.my_mates() from public, anon;
revoke execute on function public.league_preview(text) from public, anon;
grant execute on function public.my_leagues() to authenticated;
grant execute on function public.my_mates() to authenticated;
grant execute on function public.league_preview(text) to authenticated;

drop policy if exists "read profiles" on public.profiles;
create policy "read profiles" on public.profiles for select to authenticated using (id = any (coalesce((select public.my_mates()), '{}')));
drop policy if exists "read leagues" on public.leagues;
create policy "read leagues" on public.leagues for select to authenticated using (owner = (select auth.uid()) or code = any (coalesce((select public.my_leagues()), '{}')));
drop policy if exists "read members" on public.members;
create policy "read members" on public.members for select to authenticated using (league = any (coalesce((select public.my_leagues()), '{}')));
drop policy if exists "read results" on public.results;
create policy "read results" on public.results for select to authenticated using (player = any (coalesce((select public.my_mates()), '{}')));
drop policy if exists "read reactions" on public.reactions;
create policy "read reactions" on public.reactions for select to authenticated using (target = any (coalesce((select public.my_mates()), '{}')));
drop policy if exists "read comments" on public.comments;
create policy "read comments" on public.comments for select to authenticated using (target = any (coalesce((select public.my_mates()), '{}')));
drop policy if exists "read seasons" on public.seasons;
create policy "read seasons" on public.seasons for select to authenticated using (league = any (coalesce((select public.my_leagues()), '{}')));
-- Players can add their own daily games; leagues can add games later (never remove).
alter table public.profiles add column if not exists custom jsonb not null default '{}';
alter table public.leagues add column if not exists added jsonb not null default '{}';

-- A league's games can grow but never shrink, so past days and locked seasons stay fair.
-- "added" records the day each later game was added; it only counts from that day on.
create or replace function public.lock_league_games() returns trigger language plpgsql as $$
begin
  if not (new.games @> old.games) or not (new.custom @> old.custom) or not (new.added @> old.added)
     or new.code <> old.code or new.owner <> old.owner then
    raise exception 'A league can add games, but never remove them';
  end if;
  return new;
end $$;
-- Each player's chosen animal (profile picture)
alter table public.profiles add column if not exists avatar text;
alter table public.profiles drop constraint if exists profiles_avatar_ok;
alter table public.profiles add constraint profiles_avatar_ok check (avatar is null or avatar in ('fox','cat','owl','frog','bunny','bear','penguin','raccoon'));

-- More animals
alter table public.profiles drop constraint if exists profiles_avatar_ok;
alter table public.profiles add constraint profiles_avatar_ok check (avatar is null or avatar in ('fox','cat','owl','frog','bunny','bear','penguin','raccoon','axolotl','duck','panda','tiger','octopus','shark'));

-- v7: presents and hats. opened = how many presents you've opened, hat = the one you wear.
alter table public.profiles add column if not exists opened int not null default 0;
alter table public.profiles add column if not exists hat text;
alter table public.profiles drop constraint if exists profiles_hat_check;
alter table public.profiles add constraint profiles_hat_check check (hat is null or hat in ('party','beanie','cap','bow','phones','flowers','cowboy','tophat','viking','wizard','astro','laurel'));
alter table public.profiles drop constraint if exists profiles_opened_check;
alter table public.profiles add constraint profiles_opened_check check (opened between 0 and 12);

-- v8: the hat inside each present is random, so keep the list of hats you own.
alter table public.profiles add column if not exists hats text[] not null default '{}';
alter table public.profiles drop constraint if exists profiles_hats_check;
alter table public.profiles add constraint profiles_hats_check check (hats <@ array['party','beanie','cap','bow','phones','flowers','cowboy','tophat','viking','wizard','astro','laurel']::text[] and cardinality(hats) <= 12);

-- v9: streak freezes. Every 7 days in a row earns one (hold up to 2); one is used automatically if you miss a single day.
alter table public.profiles add column if not exists freezes int not null default 0;
alter table public.profiles drop constraint if exists profiles_freezes_check;
alter table public.profiles add constraint profiles_freezes_check check (freezes between 0 and 2);

-- v10: league chat (ready-made messages only) and a weekly vote for next season's new game.
create table if not exists public.chat (
  id bigint generated always as identity primary key,
  league text not null references public.leagues(code) on delete cascade,
  player uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  msg text not null check (msg in ('gl','gg','first','hard','easy','lead','coming','streak','nice','close','rematch','lucky','wow','bless','hi')),
  at timestamptz not null default now()
);
create index if not exists chat_league_at on public.chat (league, at);
create table if not exists public.votes (
  league text not null references public.leagues(code) on delete cascade,
  week date not null check (extract(isodow from week) = 1),
  player uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  game text not null check (char_length(game) between 1 and 40),
  at timestamptz not null default now(),
  primary key (league, week, player)
);
alter table public.chat enable row level security;
alter table public.votes enable row level security;
grant select, insert, update, delete on public.chat, public.votes to authenticated;
drop policy if exists "read chat" on public.chat;
create policy "read chat" on public.chat for select to authenticated using (league = any (coalesce((select public.my_leagues()), '{}')));
drop policy if exists "send chat" on public.chat;
create policy "send chat" on public.chat for insert to authenticated with check (player = auth.uid() and league = any (coalesce((select public.my_leagues()), '{}')));
drop policy if exists "delete own chat" on public.chat;
create policy "delete own chat" on public.chat for delete to authenticated using (player = auth.uid());
drop policy if exists "read votes" on public.votes;
create policy "read votes" on public.votes for select to authenticated using (league = any (coalesce((select public.my_leagues()), '{}')));
drop policy if exists "vote" on public.votes;
create policy "vote" on public.votes for insert to authenticated with check (player = auth.uid() and league = any (coalesce((select public.my_leagues()), '{}')));
drop policy if exists "change vote" on public.votes;
create policy "change vote" on public.votes for update to authenticated using (player = auth.uid()) with check (player = auth.uid() and league = any (coalesce((select public.my_leagues()), '{}')));
do $$ begin
  begin alter publication supabase_realtime add table public.chat; exception when duplicate_object then null; end;
  begin alter publication supabase_realtime add table public.votes; exception when duplicate_object then null; end;
end $$;

-- v11: security hardening (Dec 17)
-- 1. Game links must be real https web links (blocks script links in league or personal games).
create or replace function public.links_ok(c jsonb) returns boolean language sql immutable as $$
  select coalesce(bool_and((e.value->>'url') ~ '^https://[^\s"''<>]+$'), true) from jsonb_each(coalesce(c, '{}'::jsonb)) e
$$;
alter table public.leagues drop constraint if exists leagues_links_ok;
alter table public.leagues add constraint leagues_links_ok check (public.links_ok(custom));
alter table public.profiles drop constraint if exists profiles_links_ok;
alter table public.profiles add constraint profiles_links_ok check (public.links_ok(custom));

-- 2. Streaks are worked out by the server when a score is posted; players can't set them directly.
create or replace function public.guard_profile_stats() returns trigger language plpgsql as $$
begin
  if coalesce(current_setting('dailies.sys', true), '') <> '1' then
    if tg_op = 'INSERT' then
      new.streak := 0; new.best := 0; new.last_date := null; new.freezes := 0; new.opened := 0; new.hats := '{}'; new.hat := null;
    else
      new.streak := old.streak; new.best := old.best; new.last_date := old.last_date; new.freezes := old.freezes;
    end if;
  end if;
  return new;
end $$;
drop trigger if exists guard_profile_stats on public.profiles;
create trigger guard_profile_stats before insert or update on public.profiles for each row execute function public.guard_profile_stats();

create or replace function public.bump_streak() returns trigger language plpgsql security definer set search_path = public as $$
declare p public.profiles; s int; f int;
begin
  select * into p from public.profiles where id = new.player for update;
  if not found or (p.last_date is not null and new.date <= p.last_date) then return new; end if;
  f := coalesce(p.freezes, 0);
  if p.last_date = new.date - 1 then s := p.streak + 1;
  elsif p.last_date = new.date - 2 and f > 0 then s := p.streak + 1; f := f - 1;
  else s := 1; end if;
  if s % 7 = 0 and f < 2 then f := f + 1; end if;
  perform set_config('dailies.sys', '1', true);
  update public.profiles set streak = s, best = greatest(p.best, s), last_date = new.date, freezes = f where id = new.player;
  perform set_config('dailies.sys', '', true);
  return new;
end $$;
revoke execute on function public.bump_streak() from public, anon, authenticated;
drop trigger if exists bump_streak on public.results;
create trigger bump_streak after insert on public.results for each row execute function public.bump_streak();

-- 3. A season can only be saved after its week is over, and only league members can be its winners.
drop policy if exists "lock season" on public.seasons;
create policy "lock season" on public.seasons for insert to authenticated
  with check (saved_by = auth.uid()
    and exists (select 1 from public.members m where m.league = seasons.league and m.player = auth.uid())
    and week + 7 <= (now() at time zone 'utc')::date + 1
    and winners <@ coalesce((select array_agg(m.player) from public.members m where m.league = seasons.league), '{}'));

-- v12: bug reports. Players can send them; nobody can read them through the site (only us, in the Supabase dashboard).
create table if not exists public.bug_reports (
  id bigint generated always as identity primary key,
  player uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  kind text not null check (kind in ('broken','score','looks','idea')),
  body text not null check (char_length(body) between 1 and 1000),
  info jsonb not null default '{}' check (pg_column_size(info) < 2000),
  at timestamptz not null default now()
);
alter table public.bug_reports enable row level security;
grant insert on public.bug_reports to authenticated;
create or replace function public.my_bug_count() returns int language sql stable security definer set search_path = public as $$
  select count(*)::int from public.bug_reports where player = auth.uid() and at > now() - interval '1 day'
$$;
revoke execute on function public.my_bug_count() from public, anon;
grant execute on function public.my_bug_count() to authenticated;
drop policy if exists "send bug report" on public.bug_reports;
create policy "send bug report" on public.bug_reports for insert to authenticated
  with check (player = auth.uid() and public.my_bug_count() < 20);
