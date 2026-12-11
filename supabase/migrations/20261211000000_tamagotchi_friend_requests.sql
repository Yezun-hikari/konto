-- Tamagotchi (yezun.de/pixelpet): friendships are mutual and start with a request.
--
-- * tamagotchi_friend_requests  open, declined and withdrawn requests. No direct access, only through the RPCs below.
-- * tamagotchi_friends          now always holds both directions of a friendship (one row per side), so the
--                               existing reads (own rows) and the marriage check keep working unchanged.
--
--   tamagotchi_add_friend(username)          sends a request; if the other side already asked → both are friends.
--                                            Returns 'requested' | 'pending' | 'accepted' | 'friends'.
--   tamagotchi_friend_requests()             open requests, incoming and outgoing
--   tamagotchi_accept_friend(from)           both become friends
--   tamagotchi_decline_friend(from)          the sender may ask again after 24 h
--   tamagotchi_cancel_friend_request(to)     the sender may ask that person again after 1 h
--   tamagotchi_remove_friend(friend)         ends the friendship for both
-- Limits: 100 friends, 50 open outgoing requests, 20 requests per day (counted in tamagotchi_friend_request_log,
-- so withdrawing does not give requests back).
-- Existing one-sided entries become open requests (the other side can accept them).

create table public.tamagotchi_friend_requests (
  sender uuid not null references auth.users (id) on delete cascade,
  recipient uuid not null references auth.users (id) on delete cascade,
  status text not null default 'open' check (status in ('open', 'declined', 'cancelled')),
  created_at timestamptz not null default now(),
  decided_at timestamptz,
  primary key (sender, recipient),
  check (sender <> recipient)
);
create index tamagotchi_friend_requests_recipient on public.tamagotchi_friend_requests (recipient) where status = 'open';
create index tamagotchi_friend_requests_sent on public.tamagotchi_friend_requests (sender, created_at);
alter table public.tamagotchi_friend_requests enable row level security;
revoke all on public.tamagotchi_friend_requests from public, anon, authenticated;
grant all on public.tamagotchi_friend_requests to service_role;

-- every request sent, for the daily limit (rows older than a day are removed on the next request)
create table public.tamagotchi_friend_request_log (
  id bigint generated always as identity primary key,
  sender uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now()
);
create index tamagotchi_friend_request_log_sender on public.tamagotchi_friend_request_log (sender, created_at);
alter table public.tamagotchi_friend_request_log enable row level security;
revoke all on public.tamagotchi_friend_request_log from public, anon, authenticated;
grant all on public.tamagotchi_friend_request_log to service_role;

-- one-sided entries → open requests; only mutual pairs stay friends
insert into public.tamagotchi_friend_requests (sender, recipient, created_at)
select f.user_id, f.friend_id, f.created_at
  from public.tamagotchi_friends f
 where not exists (select 1 from public.tamagotchi_friends r where r.user_id = f.friend_id and r.friend_id = f.user_id);
delete from public.tamagotchi_friends f
 where not exists (select 1 from public.tamagotchi_friends r where r.user_id = f.friend_id and r.friend_id = f.user_id);

-- removing goes through tamagotchi_remove_friend (both sides at once)
drop policy tamagotchi_friends_delete on public.tamagotchi_friends;
revoke delete on public.tamagotchi_friends from authenticated;

-- Internal: locks two accounts' friend lists in a fixed order (no deadlocks between two requests of the same pair).
create function public.tamagotchi_lock_pair(a uuid, b uuid) returns void
language plpgsql set search_path = '' as $$
begin
  perform pg_advisory_xact_lock(hashtext('tamagotchi-friends:' || least(a, b)::text));
  perform pg_advisory_xact_lock(hashtext('tamagotchi-friends:' || greatest(a, b)::text));
end $$;
revoke execute on function public.tamagotchi_lock_pair(uuid, uuid) from public, anon, authenticated;

-- Internal: `acceptor` accepts `requester` (both locked). Both rows, requests of the pair removed.
create function public.tamagotchi_link_friends(acceptor uuid, requester uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if (select count(*) from public.tamagotchi_friends where user_id = acceptor) >= 100 then
    raise exception 'Höchstens 100 Freunde.' using errcode = 'check_violation', hint = 'tamagotchi_quota';
  end if;
  if (select count(*) from public.tamagotchi_friends where user_id = requester) >= 100 then
    raise exception 'Die Freundesliste der anderen Person ist voll.' using errcode = 'check_violation', hint = 'tamagotchi_partner_full';
  end if;
  if not exists (select 1 from public.tamagotchi_profiles where user_id = acceptor)
     or not exists (select 1 from public.tamagotchi_profiles where user_id = requester) then
    raise exception 'Dieses Haustier gibt es nicht mehr.' using errcode = 'no_data_found', hint = 'tamagotchi_not_found';
  end if;
  insert into public.tamagotchi_friends (user_id, friend_id) values (acceptor, requester), (requester, acceptor)
    on conflict do nothing;
  delete from public.tamagotchi_friend_requests
   where (sender = acceptor and recipient = requester) or (sender = requester and recipient = acceptor);
end $$;
revoke execute on function public.tamagotchi_link_friends(uuid, uuid) from public, anon, authenticated;

-- The old version returned the friend's id and added one-sidedly.
drop function public.tamagotchi_add_friend(text);

create function public.tamagotchi_add_friend(p_username text) returns text
language plpgsql security definer set search_path = '' as $$
declare
  me uuid := auth.uid();
  fid uuid;
  req public.tamagotchi_friend_requests;
begin
  if me is null or not public.tamagotchi_active() then
    raise exception 'Nur für bestätigte Konten.' using errcode = 'insufficient_privilege', hint = 'tamagotchi_not_active';
  end if;
  select user_id into fid from public.tamagotchi_profiles where username = lower(trim(p_username)) and listed;
  if fid is null then
    raise exception 'Unter diesem Namen gibt es kein Haustier.' using errcode = 'no_data_found', hint = 'tamagotchi_not_found';
  end if;
  if fid = me then
    raise exception 'Du kannst dich nicht selbst hinzufügen.' using errcode = 'check_violation', hint = 'tamagotchi_self';
  end if;
  if not exists (select 1 from public.tamagotchi_profiles where user_id = me) then
    raise exception 'Dein Haustier ist noch nicht online. Versuch es gleich noch einmal.' using errcode = 'check_violation', hint = 'tamagotchi_no_profile';
  end if;
  perform public.tamagotchi_lock_pair(me, fid);
  if exists (select 1 from public.tamagotchi_friends where user_id = me and friend_id = fid) then
    return 'friends';
  end if;
  -- the other side asked already: that is a yes
  if exists (select 1 from public.tamagotchi_friend_requests where sender = fid and recipient = me and status = 'open') then
    perform public.tamagotchi_link_friends(me, fid);
    return 'accepted';
  end if;
  select * into req from public.tamagotchi_friend_requests where sender = me and recipient = fid;
  if req.status = 'open' then
    return 'pending';
  end if;
  if req.status = 'declined' and req.decided_at > now() - interval '1 day' then
    raise exception 'Deine letzte Anfrage wurde abgelehnt. Warte einen Tag, bevor du es noch einmal versuchst.'
      using errcode = 'check_violation', hint = 'tamagotchi_cooldown';
  end if;
  if req.status = 'cancelled' and req.decided_at > now() - interval '1 hour' then
    raise exception 'Du hast diese Anfrage gerade zurückgezogen. Warte eine Stunde, bevor du sie noch einmal schickst.'
      using errcode = 'check_violation', hint = 'tamagotchi_cooldown';
  end if;
  if (select count(*) from public.tamagotchi_friends where user_id = me) >= 100 then
    raise exception 'Höchstens 100 Freunde.' using errcode = 'check_violation', hint = 'tamagotchi_quota';
  end if;
  if (select count(*) from public.tamagotchi_friend_requests where sender = me and status = 'open') >= 50 then
    raise exception 'Höchstens 50 offene Anfragen. Warte, bis jemand antwortet.' using errcode = 'check_violation', hint = 'tamagotchi_quota';
  end if;
  -- the sender's own lock (taken by lock_pair) serialises their requests, so the count cannot be raced
  delete from public.tamagotchi_friend_request_log where sender = me and created_at <= now() - interval '1 day';
  if (select count(*) from public.tamagotchi_friend_request_log where sender = me) >= 20 then
    raise exception 'Höchstens 20 Anfragen am Tag.' using errcode = 'check_violation', hint = 'tamagotchi_quota';
  end if;
  insert into public.tamagotchi_friend_request_log (sender) values (me);
  insert into public.tamagotchi_friend_requests (sender, recipient) values (me, fid)
    on conflict (sender, recipient) do update set status = 'open', created_at = now(), decided_at = null;
  return 'requested';
end $$;
revoke execute on function public.tamagotchi_add_friend(text) from public, anon;
grant execute on function public.tamagotchi_add_friend(text) to authenticated;

-- Open requests of the caller: incoming (someone asks me) and outgoing (I asked), with the other pet.
create function public.tamagotchi_friend_requests()
returns table (user_id uuid, username text, pet_name text, form text, stage text, incoming boolean, created_at timestamptz)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  if auth.uid() is null or not public.tamagotchi_active() then return; end if;
  return query
    select p.user_id, p.username, p.pet_name, p.form, p.stage, true, r.created_at
      from public.tamagotchi_friend_requests r
      join public.tamagotchi_profiles p on p.user_id = r.sender
     where r.recipient = auth.uid() and r.status = 'open'
    union all
    select p.user_id, p.username, p.pet_name, p.form, p.stage, false, r.created_at
      from public.tamagotchi_friend_requests r
      join public.tamagotchi_profiles p on p.user_id = r.recipient
     where r.sender = auth.uid() and r.status = 'open'
     order by 7;
end $$;
revoke execute on function public.tamagotchi_friend_requests() from public, anon;
grant execute on function public.tamagotchi_friend_requests() to authenticated;

create function public.tamagotchi_accept_friend(p_from uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  me uuid := auth.uid();
begin
  if me is null or not public.tamagotchi_active() then
    raise exception 'Nur für bestätigte Konten.' using errcode = 'insufficient_privilege', hint = 'tamagotchi_not_active';
  end if;
  if p_from is null or p_from = me then
    raise exception 'Diese Anfrage gilt nicht mehr.' using errcode = 'no_data_found', hint = 'tamagotchi_expired';
  end if;
  perform public.tamagotchi_lock_pair(me, p_from);
  if exists (select 1 from public.tamagotchi_friends where user_id = me and friend_id = p_from) then
    delete from public.tamagotchi_friend_requests
     where (sender = me and recipient = p_from) or (sender = p_from and recipient = me);
    return;
  end if;
  if not exists (select 1 from public.tamagotchi_friend_requests where sender = p_from and recipient = me and status = 'open') then
    raise exception 'Diese Anfrage gilt nicht mehr.' using errcode = 'no_data_found', hint = 'tamagotchi_expired';
  end if;
  perform public.tamagotchi_link_friends(me, p_from);
end $$;
revoke execute on function public.tamagotchi_accept_friend(uuid) from public, anon;
grant execute on function public.tamagotchi_accept_friend(uuid) to authenticated;

create function public.tamagotchi_decline_friend(p_from uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null or not public.tamagotchi_active() then
    raise exception 'Nur für bestätigte Konten.' using errcode = 'insufficient_privilege', hint = 'tamagotchi_not_active';
  end if;
  if p_from is null then return; end if;
  perform public.tamagotchi_lock_pair(auth.uid(), p_from);
  update public.tamagotchi_friend_requests set status = 'declined', decided_at = now()
   where sender = p_from and recipient = auth.uid() and status = 'open';
end $$;
revoke execute on function public.tamagotchi_decline_friend(uuid) from public, anon;
grant execute on function public.tamagotchi_decline_friend(uuid) to authenticated;

create function public.tamagotchi_cancel_friend_request(p_to uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null or not public.tamagotchi_active() then
    raise exception 'Nur für bestätigte Konten.' using errcode = 'insufficient_privilege', hint = 'tamagotchi_not_active';
  end if;
  if p_to is null then return; end if;
  perform public.tamagotchi_lock_pair(auth.uid(), p_to);
  update public.tamagotchi_friend_requests set status = 'cancelled', decided_at = now()
   where sender = auth.uid() and recipient = p_to and status = 'open';
end $$;
revoke execute on function public.tamagotchi_cancel_friend_request(uuid) from public, anon;
grant execute on function public.tamagotchi_cancel_friend_request(uuid) to authenticated;

create function public.tamagotchi_remove_friend(p_friend uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  me uuid := auth.uid();
begin
  if me is null or not public.tamagotchi_active() then
    raise exception 'Nur für bestätigte Konten.' using errcode = 'insufficient_privilege', hint = 'tamagotchi_not_active';
  end if;
  if p_friend is null or p_friend = me then return; end if;
  perform public.tamagotchi_lock_pair(me, p_friend);
  delete from public.tamagotchi_friends
   where (user_id = me and friend_id = p_friend) or (user_id = p_friend and friend_id = me);
  -- open requests only: a decline (24 h pause) or a withdrawal (1 h pause) stays in force
  delete from public.tamagotchi_friend_requests
   where ((sender = me and recipient = p_friend) or (sender = p_friend and recipient = me)) and status = 'open';
end $$;
revoke execute on function public.tamagotchi_remove_friend(uuid) from public, anon;
grant execute on function public.tamagotchi_remove_friend(uuid) to authenticated;

-- Marriage: accepting no longer adds a one-sided friend entry (proposals need a mutual friendship anyway).
create or replace function public.tamagotchi_accept_marriage(p_id bigint, p_my_pet uuid)
returns table (username text, pet_name text, form text)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  me uuid := auth.uid();
  m public.tamagotchi_marriages;
  pp public.tamagotchi_profiles;
  tp public.tamagotchi_profiles;
begin
  if me is null or not public.tamagotchi_active() then
    raise exception 'Nur für bestätigte Konten.' using errcode = 'insufficient_privilege', hint = 'tamagotchi_not_active';
  end if;
  select * into m from public.tamagotchi_marriages where id = p_id and target = me;
  if m.id is null then
    raise exception 'Dieser Antrag gilt nicht mehr.' using errcode = 'no_data_found', hint = 'tamagotchi_expired';
  end if;
  -- both pets, in a fixed order: two acceptances involving the same pet cannot both succeed
  perform pg_advisory_xact_lock(hashtext('tamagotchi-pet:' || least(m.proposer_pet, m.target_pet)::text));
  perform pg_advisory_xact_lock(hashtext('tamagotchi-pet:' || greatest(m.proposer_pet, m.target_pet)::text));
  select * into m from public.tamagotchi_marriages where id = p_id for update;
  if m.status <> 'open' or m.created_at <= now() - interval '7 days' or m.target_pet is distinct from p_my_pet then
    raise exception 'Dieser Antrag gilt nicht mehr.' using errcode = 'check_violation', hint = 'tamagotchi_expired';
  end if;
  if not public.tamagotchi_marriage_ready(me, p_my_pet) then
    raise exception 'Dein Haustier kann gerade nicht heiraten: Es muss erwachsen sein, darf nicht in der Tagesstätte sein und muss sichtbar sein.'
      using errcode = 'check_violation', hint = 'tamagotchi_not_ready';
  end if;
  if not public.tamagotchi_marriage_ready(m.proposer, m.proposer_pet) then
    raise exception 'Das andere Haustier kann gerade nicht heiraten.' using errcode = 'check_violation', hint = 'tamagotchi_partner_not_ready';
  end if;
  select * into pp from public.tamagotchi_profiles where user_id = m.proposer;
  select * into tp from public.tamagotchi_profiles where user_id = me;
  update public.tamagotchi_marriages
     set status = 'accepted', decided_at = now(),
         proposer_username = pp.username, proposer_pet_name = pp.pet_name, proposer_form = pp.form,
         target_username = tp.username, target_pet_name = tp.pet_name, target_form = tp.form
   where id = p_id;
  -- all other open proposals of both pets are void now
  update public.tamagotchi_marriages set status = 'void', decided_at = now()
   where status = 'open' and id <> p_id
     and (proposer_pet in (m.proposer_pet, m.target_pet) or target_pet in (m.proposer_pet, m.target_pet));
  return query select pp.username, pp.pet_name, pp.form;
end $$;
