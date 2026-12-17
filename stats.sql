-- Dailies scorecard. Paste into Supabase → SQL Editor → Run. Counts only, no names.
-- Use it every Friday during the test week to decide what to keep, fix or kill.
select
  (select count(*) from public.profiles) as players,
  (select count(*) from public.leagues) as leagues,
  (select count(distinct player) from public.results where date >= current_date - 7) as active_last_7_days,
  (select count(distinct player) from public.results where date >= current_date - 1) as active_today_or_yesterday,
  (select count(*) from public.results) as scores_logged,
  (select round(avg(n), 1) from (select player, count(distinct date) n from public.results where date >= current_date - 7 group by player) x) as avg_days_played_per_active_player,
  (select string_agg(d || ': ' || n, '  ' order by d) from (select date d, count(distinct player) n from public.results where date >= current_date - 10 group by date) x) as players_by_day,
  (select string_agg(game || ' ' || n, ', ' order by n desc) from (select game, count(*) n from public.results where date >= current_date - 7 group by game) x) as most_played_games;
