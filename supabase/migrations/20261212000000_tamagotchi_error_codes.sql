-- Pixelpet: expected, user-facing RPC errors no longer use errcode 'no_data_found' (SQLSTATE P0002).
--
-- PostgREST answers P0002 (like every P0xxx code except P0001) with HTTP 500, so normal situations such as a
-- friend request to an unknown username showed up as server errors. 'raise_exception' (P0001, the default code of
-- RAISE) is answered with HTTP 400, like the 'check_violation' errors of the same functions. Message and hint stay
-- unchanged, so the client (errorMessage in src/online/account.ts) shows the same text.
--
-- The functions below are the latest definitions, copied unchanged except for that errcode. create or replace keeps
-- owner, grants and the function's identity (same signature and return type).

create or replace function public.tamagotchi_send_gift(p_to uuid, p_item text, p_sticker integer) returns void
language plpgsql security definer set search_path = '' as $$
declare
  me uuid := auth.uid();
begin
  if me is null or not public.tamagotchi_active() then
    raise exception 'Nur für bestätigte Konten.' using errcode = 'insufficient_privilege', hint = 'tamagotchi_not_active';
  end if;
  if p_to = me or not exists (select 1 from public.tamagotchi_profiles where user_id = p_to and listed) then
    raise exception 'Dieses Haustier gibt es nicht.' using errcode = 'raise_exception', hint = 'tamagotchi_not_found';
  end if;
  perform pg_advisory_xact_lock(hashtext('tamagotchi-gifts:' || me::text));
  if (select count(*) from public.tamagotchi_gifts where sender = me and created_at > now() - interval '1 day') >= 5 then
    raise exception 'Du kannst höchstens 5 Geschenke am Tag verschicken.' using errcode = 'check_violation', hint = 'tamagotchi_quota';
  end if;
  if (select count(*) from public.tamagotchi_gifts where recipient = p_to and claimed_at is null) >= 50 then
    raise exception 'Der Briefkasten ist voll.' using errcode = 'check_violation', hint = 'tamagotchi_full';
  end if;
  insert into public.tamagotchi_gifts (sender, recipient, item, sticker) values (me, p_to, p_item, p_sticker);
  delete from public.tamagotchi_gifts where sender = me and claimed_at < now() - interval '30 days';
end $$;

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
    raise exception 'Dieser Antrag gilt nicht mehr.' using errcode = 'raise_exception', hint = 'tamagotchi_expired';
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

create or replace function public.tamagotchi_link_friends(acceptor uuid, requester uuid) returns void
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
    raise exception 'Dieses Haustier gibt es nicht mehr.' using errcode = 'raise_exception', hint = 'tamagotchi_not_found';
  end if;
  insert into public.tamagotchi_friends (user_id, friend_id) values (acceptor, requester), (requester, acceptor)
    on conflict do nothing;
  delete from public.tamagotchi_friend_requests
   where (sender = acceptor and recipient = requester) or (sender = requester and recipient = acceptor);
end $$;

create or replace function public.tamagotchi_add_friend(p_username text) returns text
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
    raise exception 'Unter diesem Namen gibt es kein Haustier.' using errcode = 'raise_exception', hint = 'tamagotchi_not_found';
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

create or replace function public.tamagotchi_accept_friend(p_from uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  me uuid := auth.uid();
begin
  if me is null or not public.tamagotchi_active() then
    raise exception 'Nur für bestätigte Konten.' using errcode = 'insufficient_privilege', hint = 'tamagotchi_not_active';
  end if;
  if p_from is null or p_from = me then
    raise exception 'Diese Anfrage gilt nicht mehr.' using errcode = 'raise_exception', hint = 'tamagotchi_expired';
  end if;
  perform public.tamagotchi_lock_pair(me, p_from);
  if exists (select 1 from public.tamagotchi_friends where user_id = me and friend_id = p_from) then
    delete from public.tamagotchi_friend_requests
     where (sender = me and recipient = p_from) or (sender = p_from and recipient = me);
    return;
  end if;
  if not exists (select 1 from public.tamagotchi_friend_requests where sender = p_from and recipient = me and status = 'open') then
    raise exception 'Diese Anfrage gilt nicht mehr.' using errcode = 'raise_exception', hint = 'tamagotchi_expired';
  end if;
  perform public.tamagotchi_link_friends(me, p_from);
end $$;
