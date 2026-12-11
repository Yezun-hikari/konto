-- Tamagotchi (yezun.de/tamagotchi): cloud save, public pet profiles, friends, visits and gifts.
--
-- * tamagotchi_saves     the whole game state of a registered, confirmed account. Clients read/write their own row
--                        directly (like handwriting_*); `rev` gives optimistic concurrency between devices.
-- * tamagotchi_profiles  public summary of a pet for friends and the leaderboard. Written ONLY by the Edge Function
--                        tamagotchi-profile (service role): it checks the pet name (profanity filter) and takes the
--                        username from the account, so nobody can pose as someone else.
-- * tamagotchi_friends   who follows whom (one-directional), at most 100 per account.
-- * tamagotchi_visits    one visit per visitor, host and day (the reward is given once); the host collects them.
-- * tamagotchi_gifts     food sent to another pet, at most 5 per sender and day; the recipient claims them.
-- Only registered accounts with a confirmed email (app_metadata.email_verified) take part; guests may look.
-- Account deletion removes everything via ON DELETE CASCADE.

create function public.tamagotchi_active() returns boolean
language sql stable set search_path = '' as $$
  select coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, false) = false
     and (((select auth.jwt()) -> 'app_metadata' ->> 'email_verified')::boolean) is true
$$;
revoke execute on function public.tamagotchi_active() from public, anon;
grant execute on function public.tamagotchi_active() to authenticated;

-- ---------- saves ----------

create table public.tamagotchi_saves (
  user_id uuid primary key references auth.users (id) on delete cascade,
  state jsonb not null check (jsonb_typeof(state) = 'object' and pg_column_size(state) <= 65536),
  rev integer not null default 1 check (rev >= 1),
  updated_at timestamptz not null default now()
);
alter table public.tamagotchi_saves enable row level security;
revoke all on public.tamagotchi_saves from public, anon, authenticated;
grant select, insert, update, delete on public.tamagotchi_saves to authenticated;
grant all on public.tamagotchi_saves to service_role;

create policy tamagotchi_saves_own on public.tamagotchi_saves
  for all to authenticated
  using (user_id = (select auth.uid()) and (select public.tamagotchi_active()))
  with check (user_id = (select auth.uid()) and (select public.tamagotchi_active()));

-- rev only goes up by exactly one, updated_at is server time
create function public.tamagotchi_saves_touch() returns trigger
language plpgsql set search_path = '' as $$
begin
  if tg_op = 'UPDATE' and new.rev <> old.rev + 1 then
    raise exception 'stale save' using errcode = 'check_violation', hint = 'tamagotchi_stale';
  end if;
  if tg_op = 'INSERT' then new.rev := 1; end if;
  new.updated_at := now();
  return new;
end $$;
revoke execute on function public.tamagotchi_saves_touch() from public, anon, authenticated;
create trigger tamagotchi_saves_touch before insert or update on public.tamagotchi_saves
  for each row execute function public.tamagotchi_saves_touch();

-- ---------- public profiles ----------

create table public.tamagotchi_profiles (
  user_id uuid primary key references auth.users (id) on delete cascade,
  username text not null unique check (username ~ '^[a-z0-9_]{3,20}$'),
  pet_name text not null check (char_length(pet_name) between 3 and 16),
  form text not null check (form ~ '^[a-z]{2,16}$'),
  stage text not null check (stage in ('egg', 'baby', 'child', 'teen', 'adult', 'senior', 'gone')),
  hat text check (hat ~ '^[a-z]{2,16}$'),
  bg text check (bg ~ '^[a-z]{2,16}$'),
  age_min integer not null default 0 check (age_min between 0 and 100000000),
  generation integer not null default 1 check (generation between 1 and 1000000),
  lexicon smallint not null default 0 check (lexicon between 0 and 100),
  achievements smallint not null default 0 check (achievements between 0 and 100),
  coins integer not null default 0 check (coins between 0 and 100000000),
  mood smallint not null default 0 check (mood between 0 and 4),
  hunger smallint not null default 0 check (hunger between 0 and 4),
  sick boolean not null default false,
  asleep boolean not null default false,
  daycare boolean not null default false,
  listed boolean not null default true,
  updated_at timestamptz not null default now()
);
create index tamagotchi_profiles_age on public.tamagotchi_profiles (age_min desc) where listed;
create index tamagotchi_profiles_generation on public.tamagotchi_profiles (generation desc) where listed;
create index tamagotchi_profiles_lexicon on public.tamagotchi_profiles (lexicon desc) where listed;
create index tamagotchi_profiles_coins on public.tamagotchi_profiles (coins desc) where listed;

alter table public.tamagotchi_profiles enable row level security;
revoke all on public.tamagotchi_profiles from public, anon, authenticated;
grant select on public.tamagotchi_profiles to authenticated;
grant all on public.tamagotchi_profiles to service_role;

-- everyone with a session (guests too) sees listed profiles; the own profile always
create policy tamagotchi_profiles_read on public.tamagotchi_profiles
  for select to authenticated
  using (listed or user_id = (select auth.uid()));

-- ---------- friends ----------

create table public.tamagotchi_friends (
  user_id uuid not null references auth.users (id) on delete cascade,
  friend_id uuid not null references public.tamagotchi_profiles (user_id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, friend_id),
  check (user_id <> friend_id)
);
alter table public.tamagotchi_friends enable row level security;
revoke all on public.tamagotchi_friends from public, anon, authenticated;
grant select, delete on public.tamagotchi_friends to authenticated;
grant all on public.tamagotchi_friends to service_role;

create policy tamagotchi_friends_own on public.tamagotchi_friends
  for select to authenticated using (user_id = (select auth.uid()));
create policy tamagotchi_friends_delete on public.tamagotchi_friends
  for delete to authenticated using (user_id = (select auth.uid()));

-- Adds a friend by username. Returns the friend's user id.
create function public.tamagotchi_add_friend(p_username text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  me uuid := auth.uid();
  fid uuid;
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
  perform pg_advisory_xact_lock(hashtext('tamagotchi-friends:' || me::text));
  if (select count(*) from public.tamagotchi_friends where user_id = me) >= 100 then
    raise exception 'Höchstens 100 Freunde.' using errcode = 'check_violation', hint = 'tamagotchi_quota';
  end if;
  insert into public.tamagotchi_friends (user_id, friend_id) values (me, fid) on conflict do nothing;
  return fid;
end $$;
revoke execute on function public.tamagotchi_add_friend(text) from public, anon;
grant execute on function public.tamagotchi_add_friend(text) to authenticated;

-- ---------- visits ----------

create table public.tamagotchi_visits (
  visitor uuid not null references auth.users (id) on delete cascade,
  host uuid not null references auth.users (id) on delete cascade,
  day date not null default current_date,
  created_at timestamptz not null default now(),
  seen boolean not null default false,
  primary key (visitor, host, day),
  check (visitor <> host)
);
create index tamagotchi_visits_host on public.tamagotchi_visits (host) where not seen;
alter table public.tamagotchi_visits enable row level security;
revoke all on public.tamagotchi_visits from public, anon, authenticated;
grant all on public.tamagotchi_visits to service_role;

-- Visits a pet. Returns true for the first visit of this host today (the client gives the reward then).
create function public.tamagotchi_visit(p_host uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  me uuid := auth.uid();
  n integer;
begin
  if me is null or not public.tamagotchi_active() then
    raise exception 'Nur für bestätigte Konten.' using errcode = 'insufficient_privilege', hint = 'tamagotchi_not_active';
  end if;
  if p_host = me or not exists (select 1 from public.tamagotchi_profiles where user_id = p_host and listed) then
    return false;
  end if;
  insert into public.tamagotchi_visits (visitor, host) values (me, p_host) on conflict do nothing;
  get diagnostics n = row_count;
  -- keep the table small: visits older than 30 days are of no use
  delete from public.tamagotchi_visits where host = p_host and day < current_date - 30;
  return n > 0;
end $$;
revoke execute on function public.tamagotchi_visit(uuid) from public, anon;
grant execute on function public.tamagotchi_visit(uuid) to authenticated;

-- New visits of the caller's pet (marked as seen).
create function public.tamagotchi_collect_visits()
returns table (username text, pet_name text, visited_at timestamptz)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  if auth.uid() is null or not public.tamagotchi_active() then return; end if;
  return query
    with v as (
      update public.tamagotchi_visits set seen = true
       where host = auth.uid() and not seen
       returning visitor, created_at
    )
    select p.username, p.pet_name, v.created_at from v join public.tamagotchi_profiles p on p.user_id = v.visitor
     order by v.created_at;
end $$;
revoke execute on function public.tamagotchi_collect_visits() from public, anon;
grant execute on function public.tamagotchi_collect_visits() to authenticated;

-- ---------- gifts ----------

create table public.tamagotchi_gifts (
  id bigint generated always as identity primary key,
  sender uuid not null references auth.users (id) on delete cascade,
  recipient uuid not null references auth.users (id) on delete cascade,
  item text not null check (item in ('apfel', 'eis', 'suppe', 'kuchen', 'sushi')),
  sticker smallint not null default 0 check (sticker between 0 and 7),
  created_at timestamptz not null default now(),
  claimed_at timestamptz,
  check (sender <> recipient)
);
create index tamagotchi_gifts_recipient on public.tamagotchi_gifts (recipient) where claimed_at is null;
create index tamagotchi_gifts_sender on public.tamagotchi_gifts (sender, created_at);
alter table public.tamagotchi_gifts enable row level security;
revoke all on public.tamagotchi_gifts from public, anon, authenticated;
grant all on public.tamagotchi_gifts to service_role;

create function public.tamagotchi_send_gift(p_to uuid, p_item text, p_sticker integer) returns void
language plpgsql security definer set search_path = '' as $$
declare
  me uuid := auth.uid();
begin
  if me is null or not public.tamagotchi_active() then
    raise exception 'Nur für bestätigte Konten.' using errcode = 'insufficient_privilege', hint = 'tamagotchi_not_active';
  end if;
  if p_to = me or not exists (select 1 from public.tamagotchi_profiles where user_id = p_to and listed) then
    raise exception 'Dieses Haustier gibt es nicht.' using errcode = 'no_data_found', hint = 'tamagotchi_not_found';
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
revoke execute on function public.tamagotchi_send_gift(uuid, text, integer) from public, anon;
grant execute on function public.tamagotchi_send_gift(uuid, text, integer) to authenticated;

-- Claims all open gifts of the caller. The client adds the returned items to the game.
create function public.tamagotchi_claim_gifts()
returns table (item text, sticker smallint, username text, pet_name text, sent_at timestamptz)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  if auth.uid() is null or not public.tamagotchi_active() then return; end if;
  return query
    with g as (
      update public.tamagotchi_gifts set claimed_at = now()
       where recipient = auth.uid() and claimed_at is null
       returning tamagotchi_gifts.item, tamagotchi_gifts.sticker, sender, created_at
    )
    select g.item, g.sticker, coalesce(p.username, '?'), coalesce(p.pet_name, '?'), g.created_at
      from g left join public.tamagotchi_profiles p on p.user_id = g.sender
     order by g.created_at;
end $$;
revoke execute on function public.tamagotchi_claim_gifts() from public, anon;
grant execute on function public.tamagotchi_claim_gifts() to authenticated;
