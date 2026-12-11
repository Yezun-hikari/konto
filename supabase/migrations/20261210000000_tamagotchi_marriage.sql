-- Tamagotchi (yezun.de/tamagotchi): marriage between two friends' pets.
--
-- * tamagotchi_profiles.pet_id  id of the current pet (written by the Edge Function tamagotchi-profile). A proposal
--                               is tied to exactly one pet on each side: a new pet (new egg) makes it void.
-- * tamagotchi_marriages        proposals and their outcome. No direct access, only through the RPCs below:
--     tamagotchi_propose_marriage(to, my_pet, their_pet)  adult/senior pets, not in daycare, listed; the proposer
--                                                         follows the target; max. 3 open proposals and 10 per day
--                                                         per sender; after a decline 24 h pause for that pair
--     tamagotchi_marriage_proposals(my_pet)               incoming open proposals for that pet (valid 7 days)
--     tamagotchi_accept_marriage(id, my_pet)              both pets move out; returns the partner
--     tamagotchi_decline_marriage(id)
--     tamagotchi_marriage_results()                       accepted marriages of the last 30 days (both sides): the
--                                                         client applies the one of its current pet exactly once
--                                                         (by pet id), so a lost save or a second device cannot
--                                                         lose or double the wedding
-- Only registered accounts with a confirmed email take part. Account deletion removes everything (ON DELETE CASCADE).

alter table public.tamagotchi_profiles add column pet_id uuid;
-- a pet id belongs to one account: nobody can publish someone else's pet id and marry "as" that pet
create unique index tamagotchi_profiles_pet on public.tamagotchi_profiles (pet_id) where pet_id is not null;

create table public.tamagotchi_marriages (
  id bigint generated always as identity primary key,
  proposer uuid not null references auth.users (id) on delete cascade,
  proposer_pet uuid not null,
  proposer_username text not null,
  proposer_pet_name text not null,
  proposer_form text not null,
  target uuid not null references auth.users (id) on delete cascade,
  target_pet uuid not null,
  target_username text not null,
  target_pet_name text not null,
  target_form text not null,
  status text not null default 'open' check (status in ('open', 'accepted', 'declined', 'void')),
  created_at timestamptz not null default now(),
  decided_at timestamptz,
  check (proposer <> target),
  check (proposer_pet <> target_pet)
);
create index tamagotchi_marriages_target on public.tamagotchi_marriages (target, target_pet) where status = 'open';
create index tamagotchi_marriages_proposer on public.tamagotchi_marriages (proposer, created_at);
create index tamagotchi_marriages_target_all on public.tamagotchi_marriages (target, decided_at);
-- one open proposal per pair of pets (either direction); every pet marries at most once
create unique index tamagotchi_marriages_pair on public.tamagotchi_marriages
  (least(proposer_pet, target_pet), greatest(proposer_pet, target_pet)) where status = 'open';
-- (bound to the owner too: a pet id seen elsewhere can never block someone else's pet)
create unique index tamagotchi_marriages_once_p on public.tamagotchi_marriages (proposer, proposer_pet) where status = 'accepted';
create unique index tamagotchi_marriages_once_t on public.tamagotchi_marriages (target, target_pet) where status = 'accepted';
create index tamagotchi_marriages_declined on public.tamagotchi_marriages (proposer, target, decided_at) where status = 'declined';

alter table public.tamagotchi_marriages enable row level security;
revoke all on public.tamagotchi_marriages from public, anon, authenticated;
grant all on public.tamagotchi_marriages to service_role;

-- Internal: the user's current, published pet is `pet`, may marry (adult/senior, not in daycare, listed) and has
-- not married yet.
create function public.tamagotchi_marriage_ready(p_user uuid, p_pet uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
      select 1 from public.tamagotchi_profiles
       where user_id = p_user and pet_id = p_pet and stage in ('adult', 'senior') and not daycare and listed
    )
    and not exists (
      select 1 from public.tamagotchi_marriages
       where status = 'accepted' and ((proposer = p_user and proposer_pet = p_pet) or (target = p_user and target_pet = p_pet))
    )
$$;
revoke execute on function public.tamagotchi_marriage_ready(uuid, uuid) from public, anon, authenticated;

create function public.tamagotchi_propose_marriage(p_to uuid, p_my_pet uuid, p_their_pet uuid) returns bigint
language plpgsql security definer set search_path = '' as $$
declare
  me uuid := auth.uid();
  mine public.tamagotchi_profiles;
  theirs public.tamagotchi_profiles;
  new_id bigint;
begin
  if me is null or not public.tamagotchi_active() then
    raise exception 'Nur für bestätigte Konten.' using errcode = 'insufficient_privilege', hint = 'tamagotchi_not_active';
  end if;
  if p_to is null or p_my_pet is null or p_their_pet is null or p_to = me then
    raise exception 'Das geht nicht.' using errcode = 'check_violation', hint = 'tamagotchi_self';
  end if;
  perform pg_advisory_xact_lock(hashtext('tamagotchi-marriage:' || me::text));
  if not public.tamagotchi_marriage_ready(me, p_my_pet) then
    raise exception 'Dein Haustier kann gerade nicht heiraten: Es muss erwachsen sein, darf nicht in der Tagesstätte sein und muss sichtbar sein.'
      using errcode = 'check_violation', hint = 'tamagotchi_not_ready';
  end if;
  if not public.tamagotchi_marriage_ready(p_to, p_their_pet) then
    raise exception 'Dieses Haustier kann gerade nicht heiraten.' using errcode = 'check_violation', hint = 'tamagotchi_partner_not_ready';
  end if;
  if not exists (select 1 from public.tamagotchi_friends where user_id = me and friend_id = p_to) then
    raise exception 'Füge das Haustier zuerst als Freund hinzu.' using errcode = 'check_violation', hint = 'tamagotchi_not_friends';
  end if;
  if (select count(*) from public.tamagotchi_marriages where proposer = me and created_at > now() - interval '1 day') >= 10 then
    raise exception 'Höchstens 10 Heiratsanträge am Tag.' using errcode = 'check_violation', hint = 'tamagotchi_quota';
  end if;
  if exists (
    select 1 from public.tamagotchi_marriages
     where proposer = me and target = p_to and status = 'declined' and decided_at > now() - interval '1 day'
  ) then
    raise exception 'Dein letzter Antrag wurde abgelehnt. Warte einen Tag, bevor du es noch einmal versuchst.'
      using errcode = 'check_violation', hint = 'tamagotchi_cooldown';
  end if;
  -- proposals of an earlier pet of mine, and expired ones, no longer count
  update public.tamagotchi_marriages set status = 'void', decided_at = now()
   where proposer = me and status = 'open' and (proposer_pet <> p_my_pet or created_at <= now() - interval '7 days');
  if exists (
    select 1 from public.tamagotchi_marriages
     where status = 'open' and created_at > now() - interval '7 days'
       and least(proposer_pet, target_pet) = least(p_my_pet, p_their_pet)
       and greatest(proposer_pet, target_pet) = greatest(p_my_pet, p_their_pet)
  ) then
    raise exception 'Zwischen euren Haustieren gibt es schon einen offenen Antrag.' using errcode = 'check_violation', hint = 'tamagotchi_duplicate';
  end if;
  -- an expired open proposal of the other side would block the pair index
  update public.tamagotchi_marriages set status = 'void', decided_at = now()
   where status = 'open' and created_at <= now() - interval '7 days'
     and least(proposer_pet, target_pet) = least(p_my_pet, p_their_pet)
     and greatest(proposer_pet, target_pet) = greatest(p_my_pet, p_their_pet);
  if (select count(*) from public.tamagotchi_marriages where proposer = me and status = 'open') >= 3 then
    raise exception 'Höchstens 3 offene Heiratsanträge.' using errcode = 'check_violation', hint = 'tamagotchi_quota';
  end if;
  select * into mine from public.tamagotchi_profiles where user_id = me;
  select * into theirs from public.tamagotchi_profiles where user_id = p_to;
  insert into public.tamagotchi_marriages
    (proposer, proposer_pet, proposer_username, proposer_pet_name, proposer_form,
     target, target_pet, target_username, target_pet_name, target_form)
  values (me, p_my_pet, mine.username, mine.pet_name, mine.form, p_to, p_their_pet, theirs.username, theirs.pet_name, theirs.form)
  returning id into new_id;
  -- keep the table small
  delete from public.tamagotchi_marriages
   where proposer = me and ((status in ('declined', 'void') and created_at < now() - interval '30 days')
                         or (status = 'accepted' and decided_at < now() - interval '90 days'));
  return new_id;
end $$;
revoke execute on function public.tamagotchi_propose_marriage(uuid, uuid, uuid) from public, anon;
grant execute on function public.tamagotchi_propose_marriage(uuid, uuid, uuid) to authenticated;

-- Open proposals for the caller's pet `p_pet` (only while both pets are still the ones of the proposal).
create function public.tamagotchi_marriage_proposals(p_pet uuid)
returns table (id bigint, username text, pet_name text, form text, created_at timestamptz)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  if auth.uid() is null or not public.tamagotchi_active() then return; end if;
  return query
    select m.id, p.username, p.pet_name, p.form, m.created_at
      from public.tamagotchi_marriages m
      join public.tamagotchi_profiles p on p.user_id = m.proposer
     where m.target = auth.uid() and m.target_pet = p_pet and m.status = 'open'
       and m.created_at > now() - interval '7 days'
       and p.pet_id = m.proposer_pet and p.stage in ('adult', 'senior') and not p.daycare and p.listed
     order by m.created_at;
end $$;
revoke execute on function public.tamagotchi_marriage_proposals(uuid) from public, anon;
grant execute on function public.tamagotchi_marriage_proposals(uuid) to authenticated;

-- Accepts a proposal for the caller's pet `p_my_pet`. Returns the partner (the proposer's pet).
create function public.tamagotchi_accept_marriage(p_id bigint, p_my_pet uuid)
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
  -- family: the acceptor follows the proposer back (if there is room)
  if (select count(*) from public.tamagotchi_friends where user_id = me) < 100 then
    insert into public.tamagotchi_friends (user_id, friend_id) values (me, m.proposer) on conflict do nothing;
  end if;
  return query select pp.username, pp.pet_name, pp.form;
end $$;
revoke execute on function public.tamagotchi_accept_marriage(bigint, uuid) from public, anon;
grant execute on function public.tamagotchi_accept_marriage(bigint, uuid) to authenticated;

create function public.tamagotchi_decline_marriage(p_id bigint) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null or not public.tamagotchi_active() then
    raise exception 'Nur für bestätigte Konten.' using errcode = 'insufficient_privilege', hint = 'tamagotchi_not_active';
  end if;
  update public.tamagotchi_marriages set status = 'declined', decided_at = now()
   where id = p_id and target = auth.uid() and status = 'open';
end $$;
revoke execute on function public.tamagotchi_decline_marriage(bigint) from public, anon;
grant execute on function public.tamagotchi_decline_marriage(bigint) to authenticated;

-- Accepted marriages of the caller's pets in the last 30 days, from the caller's side: my_pet = own pet, the rest
-- describes the partner.
create function public.tamagotchi_marriage_results()
returns table (id bigint, my_pet uuid, username text, pet_name text, form text, decided_at timestamptz)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  if auth.uid() is null or not public.tamagotchi_active() then return; end if;
  return query
    select m.id, m.proposer_pet, m.target_username, m.target_pet_name, m.target_form, m.decided_at
      from public.tamagotchi_marriages m
     where m.proposer = auth.uid() and m.status = 'accepted' and m.decided_at > now() - interval '30 days'
    union all
    select m.id, m.target_pet, m.proposer_username, m.proposer_pet_name, m.proposer_form, m.decided_at
      from public.tamagotchi_marriages m
     where m.target = auth.uid() and m.status = 'accepted' and m.decided_at > now() - interval '30 days'
     order by 6;
end $$;
revoke execute on function public.tamagotchi_marriage_results() from public, anon;
grant execute on function public.tamagotchi_marriage_results() to authenticated;
