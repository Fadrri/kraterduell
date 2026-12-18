-- Kraterduell: Online-Konten (Name + 4-stellige PIN) und Bestenliste
-- Einmal komplett im Supabase SQL Editor ausführen ("Run").
-- Die PIN wird nur als bcrypt-Hash gespeichert. Tabellen sind von außen nicht lesbar;
-- das Spiel greift ausschließlich über die Funktionen unten zu.

create extension if not exists pgcrypto with schema extensions;

create table if not exists public.kd_players (
  id bigint generated always as identity primary key,
  name text not null,
  name_key text not null unique,
  pin_hash text not null,
  data jsonb not null default '{}'::jsonb,
  hits integer not null default 0,
  wins integer not null default 0,
  games integer not null default 0,
  level integer not null default 1,
  fails integer not null default 0,
  locked_until timestamptz,
  created_at timestamptz not null default now(),
  saved_at timestamptz not null default now()
);

create table if not exists public.kd_sessions (
  token_hash text primary key,
  player_id bigint not null references public.kd_players(id) on delete cascade,
  created_at timestamptz not null default now()
);

create index if not exists kd_players_board on public.kd_players (hits desc, wins desc);
create index if not exists kd_sessions_player on public.kd_sessions (player_id);

alter table public.kd_players enable row level security;
alter table public.kd_sessions enable row level security;
revoke all on table public.kd_players from anon, authenticated;
revoke all on table public.kd_sessions from anon, authenticated;

-- neues Konto
create or replace function public.kd_register(p_name text, p_pin text, p_data jsonb default '{}'::jsonb)
returns json language plpgsql security definer set search_path = public, extensions as $$
declare
  n text := btrim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g'));
  pl public.kd_players;
  tok text;
  lv int := 1;
begin
  if n !~ '^[A-Za-zÄÖÜäöüß0-9 ._-]{2,14}$' then return json_build_object('ok', false, 'err', 'name'); end if;
  if coalesce(p_pin, '') !~ '^[0-9]{4}$' then return json_build_object('ok', false, 'err', 'pin'); end if;
  if p_data is null or jsonb_typeof(p_data) <> 'object' or length(p_data::text) > 20000 then p_data := '{}'::jsonb; end if;
  if coalesce(p_data->>'lv', '') ~ '^[0-9]{1,3}$' then lv := greatest(1, least(100, (p_data->>'lv')::int)); end if;
  if exists (select 1 from public.kd_players where name_key = lower(n)) then
    return json_build_object('ok', false, 'err', 'taken');
  end if;
  insert into public.kd_players (name, name_key, pin_hash, data, level)
    values (n, lower(n), crypt(p_pin, gen_salt('bf', 8)), p_data, lv)
    returning * into pl;
  tok := encode(gen_random_bytes(24), 'hex');
  insert into public.kd_sessions (token_hash, player_id) values (encode(digest(tok, 'sha256'), 'hex'), pl.id);
  return json_build_object('ok', true, 'token', tok, 'name', pl.name, 'data', pl.data,
                           'hits', pl.hits, 'wins', pl.wins, 'games', pl.games);
exception when unique_violation then
  return json_build_object('ok', false, 'err', 'taken');
end $$;

-- anmelden; nach 5 falschen PINs ist das Konto 5 Minuten gesperrt
create or replace function public.kd_login(p_name text, p_pin text)
returns json language plpgsql security definer set search_path = public, extensions as $$
declare
  k text := lower(btrim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g')));
  pl public.kd_players;
  tok text;
begin
  select * into pl from public.kd_players where name_key = k for update;
  if not found then return json_build_object('ok', false, 'err', 'unknown'); end if;
  if pl.locked_until is not null and pl.locked_until > now() then
    return json_build_object('ok', false, 'err', 'locked', 'wait', ceil(extract(epoch from pl.locked_until - now())));
  end if;
  -- Sperre abgelaufen: wieder volle 5 Versuche
  if pl.locked_until is not null then
    update public.kd_players set fails = 0, locked_until = null where id = pl.id;
    pl.fails := 0;
  end if;
  if coalesce(p_pin, '') !~ '^[0-9]{4}$' or crypt(p_pin, pl.pin_hash) <> pl.pin_hash then
    update public.kd_players
      set fails = fails + 1,
          locked_until = case when fails + 1 >= 5 then now() + interval '5 minutes' else null end
      where id = pl.id;
    if pl.fails + 1 >= 5 then
      return json_build_object('ok', false, 'err', 'locked', 'wait', 300);
    end if;
    return json_build_object('ok', false, 'err', 'pin', 'left', 4 - pl.fails);
  end if;
  update public.kd_players set fails = 0, locked_until = null where id = pl.id;
  delete from public.kd_sessions s where s.player_id = pl.id and s.token_hash not in
    (select token_hash from public.kd_sessions where player_id = pl.id order by created_at desc limit 9);
  tok := encode(gen_random_bytes(24), 'hex');
  insert into public.kd_sessions (token_hash, player_id) values (encode(digest(tok, 'sha256'), 'hex'), pl.id);
  return json_build_object('ok', true, 'token', tok, 'name', pl.name, 'data', pl.data,
                           'hits', pl.hits, 'wins', pl.wins, 'games', pl.games);
end $$;

-- Daten zur gespeicherten Anmeldung abholen
create or replace function public.kd_me(p_token text)
returns json language plpgsql security definer set search_path = public, extensions as $$
declare pl public.kd_players;
begin
  select p.* into pl from public.kd_players p join public.kd_sessions s on s.player_id = p.id
    where s.token_hash = encode(digest(coalesce(p_token, ''), 'sha256'), 'hex');
  if not found then return json_build_object('ok', false, 'err', 'session'); end if;
  return json_build_object('ok', true, 'name', pl.name, 'data', pl.data,
                           'hits', pl.hits, 'wins', pl.wins, 'games', pl.games);
end $$;

-- Fortschritt speichern; Treffer, Siege und Spiele werden nur in kleinen Schritten hochgezählt
create or replace function public.kd_save(p_token text, p_data jsonb, p_hits int default 0, p_wins int default 0, p_games int default 0)
returns json language plpgsql security definer set search_path = public, extensions as $$
declare
  pid bigint;
  h int;
  lv int := null;
begin
  select player_id into pid from public.kd_sessions
    where token_hash = encode(digest(coalesce(p_token, ''), 'sha256'), 'hex');
  if pid is null then return json_build_object('ok', false, 'err', 'session'); end if;
  if p_data is null or jsonb_typeof(p_data) <> 'object' or length(p_data::text) > 20000 then
    return json_build_object('ok', false, 'err', 'data');
  end if;
  if coalesce(p_data->>'lv', '') ~ '^[0-9]{1,3}$' then lv := greatest(1, least(100, (p_data->>'lv')::int)); end if;
  update public.kd_players set
      data = p_data,
      hits = hits + greatest(0, least(coalesce(p_hits, 0), 120)),
      wins = wins + greatest(0, least(coalesce(p_wins, 0), 3)),
      games = games + greatest(0, least(coalesce(p_games, 0), 3)),
      level = coalesce(lv, level),
      saved_at = now()
    where id = pid
    returning hits into h;
  return json_build_object('ok', true, 'hits', h);
end $$;

create or replace function public.kd_logout(p_token text)
returns json language plpgsql security definer set search_path = public, extensions as $$
begin
  delete from public.kd_sessions where token_hash = encode(digest(coalesce(p_token, ''), 'sha256'), 'hex');
  return json_build_object('ok', true);
end $$;

-- gibt es den Namen schon? (für den Anmeldedialog)
create or replace function public.kd_exists(p_name text)
returns json language sql stable security definer set search_path = public, extensions as $$
  select json_build_object('ok', true, 'exists', exists (
    select 1 from public.kd_players where name_key = lower(btrim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g')))))
$$;

-- Bestenliste: meiste Treffer insgesamt
create or replace function public.kd_board(p_limit int default 50, p_names text[] default '{}')
returns json language sql stable security definer set search_path = public, extensions as $$
  with r as (
    select name, name_key, hits, wins, level, created_at,
           rank() over (order by hits desc, wins desc) as rk
    from public.kd_players
    where hits > 0 or games > 0
  )
  select json_build_object(
    'top', coalesce((select json_agg(json_build_object('r', rk, 'n', name, 'h', hits, 'w', wins, 'l', level) order by rk, created_at)
                     from (select * from r order by rk, created_at limit greatest(1, least(coalesce(p_limit, 50), 100))) t), '[]'::json),
    'me', coalesce((select json_agg(json_build_object('r', rk, 'n', name, 'h', hits, 'w', wins, 'l', level))
                    from r where name_key = any (select lower(btrim(x)) from unnest(coalesce(p_names, '{}'::text[])) x)), '[]'::json),
    'total', (select count(*) from r)
  )
$$;

revoke execute on function public.kd_register(text, text, jsonb) from public;
revoke execute on function public.kd_login(text, text) from public;
revoke execute on function public.kd_me(text) from public;
revoke execute on function public.kd_save(text, jsonb, int, int, int) from public;
revoke execute on function public.kd_logout(text) from public;
revoke execute on function public.kd_board(int, text[]) from public;
revoke execute on function public.kd_exists(text) from public;
grant execute on function public.kd_register(text, text, jsonb) to anon, authenticated;
grant execute on function public.kd_login(text, text) to anon, authenticated;
grant execute on function public.kd_me(text) to anon, authenticated;
grant execute on function public.kd_save(text, jsonb, int, int, int) to anon, authenticated;
grant execute on function public.kd_logout(text) to anon, authenticated;
grant execute on function public.kd_board(int, text[]) to anon, authenticated;
grant execute on function public.kd_exists(text) to anon, authenticated;
grant usage on schema public to anon, authenticated;

-- Supabase-API die neuen Funktionen sofort bekannt machen
notify pgrst, 'reload schema';
