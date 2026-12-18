-- Kraterduell: Exklusiver Titel „Entwickler“ nur für das Konto „Faddri“
-- Einmal komplett in den Supabase SQL Editor einfügen und auf „Run“ tippen.
-- Behebt außerdem: Nach einer abgelaufenen PIN-Sperre gibt es wieder 5 Versuche.
-- Konten, Fortschritt und Bestenliste bleiben erhalten. Wer Entwickler ist, steht nur hier
-- in der Datenbank. Im Spiel kann sich das niemand selbst geben.

alter table public.kd_players add column if not exists dev boolean not null default false;

-- nur dein Konto bekommt den Titel
update public.kd_players set dev = (name_key = 'faddri');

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
                           'hits', pl.hits, 'wins', pl.wins, 'games', pl.games, 'dev', pl.dev);
end $$;

create or replace function public.kd_me(p_token text)
returns json language plpgsql security definer set search_path = public, extensions as $$
declare pl public.kd_players;
begin
  select p.* into pl from public.kd_players p join public.kd_sessions s on s.player_id = p.id
    where s.token_hash = encode(digest(coalesce(p_token, ''), 'sha256'), 'hex');
  if not found then return json_build_object('ok', false, 'err', 'session'); end if;
  return json_build_object('ok', true, 'name', pl.name, 'data', pl.data,
                           'hits', pl.hits, 'wins', pl.wins, 'games', pl.games, 'dev', pl.dev);
end $$;

create or replace function public.kd_board(p_limit int default 50, p_names text[] default '{}')
returns json language sql stable security definer set search_path = public, extensions as $$
  with r as (
    select name, name_key, hits, wins, level, dev, created_at,
           rank() over (order by hits desc, wins desc) as rk
    from public.kd_players
    where hits > 0 or games > 0
  )
  select json_build_object(
    'top', coalesce((select json_agg(json_build_object('r', rk, 'n', name, 'h', hits, 'w', wins, 'l', level, 'd', dev) order by rk, created_at)
                     from (select * from r order by rk, created_at limit greatest(1, least(coalesce(p_limit, 50), 100))) t), '[]'::json),
    'me', coalesce((select json_agg(json_build_object('r', rk, 'n', name, 'h', hits, 'w', wins, 'l', level, 'd', dev))
                    from r where name_key = any (select lower(btrim(x)) from unnest(coalesce(p_names, '{}'::text[])) x)), '[]'::json),
    'total', (select count(*) from r)
  )
$$;

notify pgrst, 'reload schema';

-- Kontrolle: hier sollte genau eine Zeile mit deinem Konto stehen.
-- Steht hier nichts, gibt es das Konto „Faddri“ noch nicht (oder es heißt anders).
select name, level, dev from public.kd_players where dev;
