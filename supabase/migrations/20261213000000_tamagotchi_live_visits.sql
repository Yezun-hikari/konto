-- Pixelpet (yezun.de/pixelpet): live visits – who of my friends is online, going over to a friend's room while both
-- are online, and duels (the four minigames, played by both at the same time).
--
-- * tamagotchi_presence      last heartbeat of an account (the game sends one about every minute while it is
--                            visible). No direct access: only the account itself writes it, only mutual friends read it.
--     tamagotchi_heartbeat()                 "I am here" (at most one write per 15 s; a no-op for guests,
--                                            unconfirmed accounts and anon)
--     tamagotchi_friend_presence()           seconds since the last heartbeat of each mutual friend with a visible
--                                            pet (friends who never sent one are missing). Nobody else can read it.
-- * tamagotchi_duels         each player's own result of a duel (one row per duel id and player, kept 3 days)
-- * tamagotchi_duel_scores   wins / losses / draws of a player against one friend (from that player's side)
--     tamagotchi_duel_result(friend, duel, outcome)  records the caller's result once per duel id (repeating it
--                                            returns the first answer) for a mutual friend; true = coins are paid:
--                                            only the first 3 results per day for each friend pair. At most 200
--                                            results per day and account.
--     tamagotchi_duel_tally(friend)          the caller's wins / losses / draws against that friend (no row: none yet)
--
-- Realtime: the game talks over PRIVATE channels named `pixelpet:visit:<host user id>` (Broadcast for moves and
-- greetings, Presence for who is in the room), with Realtime Authorization. This needs Realtime enabled for the
-- project (it is by default); the dashboard setting "Allow public access" (Realtime → Settings) may stay as it is,
-- since the game only joins private channels, and private channels are checked against the RLS policies on
-- realtime.messages. The two policies below let only the host itself and the host's mutual friends (confirmed
-- accounts, host's pet visible) join, receive and send on such a topic – for both extensions, broadcast and presence.
-- They grant nothing for any other topic (other apps' policies on realtime.messages are left alone).
--
-- Only registered accounts with a confirmed email take part. Account deletion removes everything (ON DELETE CASCADE).

-- ---------- helpers ----------

-- Internal: a and b are friends on both sides.
create function public.tamagotchi_mutual(a uuid, b uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.tamagotchi_friends where user_id = a and friend_id = b)
     and exists (select 1 from public.tamagotchi_friends where user_id = b and friend_id = a)
$$;
revoke execute on function public.tamagotchi_mutual(uuid, uuid) from public, anon, authenticated;

-- ---------- online status ----------

create table public.tamagotchi_presence (
  user_id uuid primary key references auth.users (id) on delete cascade,
  last_seen timestamptz not null default now()
);
alter table public.tamagotchi_presence enable row level security;
revoke all on public.tamagotchi_presence from public, anon, authenticated;
grant all on public.tamagotchi_presence to service_role;

create function public.tamagotchi_heartbeat() returns void
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null or not public.tamagotchi_active() then return; end if;
  insert into public.tamagotchi_presence as p (user_id) values (auth.uid())
    on conflict (user_id) do update set last_seen = now()
    where p.last_seen < now() - interval '15 seconds';
end $$;
revoke execute on function public.tamagotchi_heartbeat() from public, anon;
grant execute on function public.tamagotchi_heartbeat() to authenticated;

-- Seconds since the last heartbeat of the caller's mutual friends (only those with a visible pet).
create function public.tamagotchi_friend_presence()
returns table (user_id uuid, seconds_ago integer)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  if auth.uid() is null or not public.tamagotchi_active() then return; end if;
  return query
    select f.friend_id, greatest(0, floor(extract(epoch from now() - s.last_seen)))::integer
      from public.tamagotchi_friends f
      join public.tamagotchi_friends b on b.user_id = f.friend_id and b.friend_id = f.user_id
      join public.tamagotchi_presence s on s.user_id = f.friend_id
      join public.tamagotchi_profiles p on p.user_id = f.friend_id and p.listed
     where f.user_id = auth.uid();
end $$;
revoke execute on function public.tamagotchi_friend_presence() from public, anon;
grant execute on function public.tamagotchi_friend_presence() to authenticated;

-- ---------- duels ----------

create table public.tamagotchi_duels (
  duel_id uuid not null,
  user_id uuid not null references auth.users (id) on delete cascade,
  friend_id uuid not null references auth.users (id) on delete cascade,
  outcome text not null check (outcome in ('win', 'lose', 'draw')),
  paid boolean not null,
  day date not null default current_date,
  created_at timestamptz not null default now(),
  primary key (duel_id, user_id),
  check (user_id <> friend_id)
);
create index tamagotchi_duels_day on public.tamagotchi_duels (user_id, day, friend_id);
alter table public.tamagotchi_duels enable row level security;
revoke all on public.tamagotchi_duels from public, anon, authenticated;
grant all on public.tamagotchi_duels to service_role;

create table public.tamagotchi_duel_scores (
  user_id uuid not null references auth.users (id) on delete cascade,
  friend_id uuid not null references auth.users (id) on delete cascade,
  wins integer not null default 0 check (wins >= 0),
  losses integer not null default 0 check (losses >= 0),
  draws integer not null default 0 check (draws >= 0),
  primary key (user_id, friend_id),
  check (user_id <> friend_id)
);
alter table public.tamagotchi_duel_scores enable row level security;
revoke all on public.tamagotchi_duel_scores from public, anon, authenticated;
grant all on public.tamagotchi_duel_scores to service_role;

-- Records the caller's result of duel `p_duel` against `p_friend`. True = the client pays the coins (first 3 per day
-- and friend). The same duel id again returns the first answer and changes nothing.
create function public.tamagotchi_duel_result(p_friend uuid, p_duel uuid, p_outcome text) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  me uuid := auth.uid();
  prev public.tamagotchi_duels;
  pay boolean;
begin
  if me is null or not public.tamagotchi_active() then
    raise exception 'Nur für bestätigte Konten.' using errcode = 'insufficient_privilege', hint = 'tamagotchi_not_active';
  end if;
  if p_friend is null or p_duel is null or p_friend = me or p_outcome is null or p_outcome not in ('win', 'lose', 'draw') then
    raise exception 'Das geht nicht.' using errcode = 'check_violation', hint = 'tamagotchi_invalid';
  end if;
  if not public.tamagotchi_mutual(me, p_friend) then
    raise exception 'Duelle gehen nur mit Freunden.' using errcode = 'check_violation', hint = 'tamagotchi_not_friends';
  end if;
  -- the caller's own lock serialises their results, so the daily counts cannot be raced
  perform pg_advisory_xact_lock(hashtext('tamagotchi-duels:' || me::text));
  select * into prev from public.tamagotchi_duels where duel_id = p_duel and user_id = me;
  if prev.duel_id is not null then
    return prev.paid and prev.friend_id = p_friend;
  end if;
  if (select count(*) from public.tamagotchi_duels where user_id = me and day = current_date) >= 200 then
    raise exception 'Genug Duelle für heute.' using errcode = 'check_violation', hint = 'tamagotchi_quota';
  end if;
  pay := (select count(*) from public.tamagotchi_duels
           where user_id = me and friend_id = p_friend and day = current_date and paid) < 3;
  insert into public.tamagotchi_duels (duel_id, user_id, friend_id, outcome, paid) values (p_duel, me, p_friend, p_outcome, pay);
  insert into public.tamagotchi_duel_scores as s (user_id, friend_id, wins, losses, draws)
    values (me, p_friend, (p_outcome = 'win')::integer, (p_outcome = 'lose')::integer, (p_outcome = 'draw')::integer)
    on conflict (user_id, friend_id) do update
      set wins = s.wins + excluded.wins, losses = s.losses + excluded.losses, draws = s.draws + excluded.draws;
  -- keep the table small: only today's rows count, a few days are kept against repeated duel ids
  delete from public.tamagotchi_duels where user_id = me and day < current_date - 2;
  return pay;
end $$;
revoke execute on function public.tamagotchi_duel_result(uuid, uuid, text) from public, anon;
grant execute on function public.tamagotchi_duel_result(uuid, uuid, text) to authenticated;

-- The caller's wins / losses / draws against `p_friend` (no row: no duels yet).
create function public.tamagotchi_duel_tally(p_friend uuid)
returns table (wins integer, losses integer, draws integer)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  if auth.uid() is null or not public.tamagotchi_active() then return; end if;
  return query
    select s.wins, s.losses, s.draws from public.tamagotchi_duel_scores s
     where s.user_id = auth.uid() and s.friend_id = p_friend;
end $$;
revoke execute on function public.tamagotchi_duel_tally(uuid) from public, anon;
grant execute on function public.tamagotchi_duel_tally(uuid) to authenticated;

-- ---------- realtime: private visit channels ----------

-- May the caller use the Realtime topic `p_topic`? Only `pixelpet:visit:<host>`, only the host itself or a mutual
-- friend of the host whose pet is visible; confirmed accounts only. Used by the policies on realtime.messages.
create function public.tamagotchi_live_allowed(p_topic text) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare
  me uuid := auth.uid();
  host uuid;
begin
  if me is null or p_topic is null
     or p_topic !~ '^pixelpet:visit:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
     or not public.tamagotchi_active() then
    return false;
  end if;
  host := substr(p_topic, 16)::uuid;
  if host = me then
    return true;
  end if;
  return public.tamagotchi_mutual(me, host)
     and exists (select 1 from public.tamagotchi_profiles where user_id = host and listed);
end $$;
revoke execute on function public.tamagotchi_live_allowed(text) from public, anon;
grant execute on function public.tamagotchi_live_allowed(text) to authenticated;

-- receive broadcasts and presence of a visit channel
create policy tamagotchi_live_receive on realtime.messages
  for select to authenticated
  using (realtime.messages.extension in ('broadcast', 'presence') and (select public.tamagotchi_live_allowed(realtime.topic())));

-- send broadcasts and track presence on a visit channel
create policy tamagotchi_live_send on realtime.messages
  for insert to authenticated
  with check (realtime.messages.extension in ('broadcast', 'presence') and (select public.tamagotchi_live_allowed(realtime.topic())));
