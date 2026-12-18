-- Kraterduell: Update für das neue Stufensystem (bis Stufe 100)
-- Einmal komplett in den Supabase SQL Editor einfügen und auf „Run“ tippen.
-- Es ändert nur zwei Funktionen. Konten, Fortschritt und Bestenliste bleiben erhalten.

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
