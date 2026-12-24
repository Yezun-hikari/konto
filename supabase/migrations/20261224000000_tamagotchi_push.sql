-- Pixelpet (yezun.de/pixelpet): Web Push, notices on the phone while the page is closed.
--
-- The client simulates the game ahead on every cloud save and stores the coming notices inside the save:
--   tamagotchi_saves.state.push = { "rev": <revision of this save>, "items": [ { "t": <epoch ms>, "b": "<text>" } ] }
-- The server never simulates, it only sends what is due. A plan counts only if push.rev is the revision of its row
-- (an old client carries a stale plan along). The plan is user-written JSON: tamagotchi_push_items checks every type.
--
-- * tamagotchi_push_config         one row: VAPID key pair, secret between the cron job and the sender, base URL of
--                                  the project. Filled by the Edge Function tamagotchi-push on first use
--                                  (tamagotchi_push_setup); nobody ever has to create a key.
-- * tamagotchi_push_subscriptions  push address and keys of a browser, at most 10 per account
-- * tamagotchi_push_state          per account with a subscription: last_t = plan time of the last notice taken,
--                                  next_t = next one in the plan (so that a plan is parsed once per save, not every
--                                  minute)
-- * tamagotchi_push_queue          new friend requests and marriage proposals for an account with a subscription. Holds
--                                  only who asked, the text is made when it is sent. Rows live 24 h (sent ones too, so
--                                  that withdrawing and asking again does not notify twice).
--
-- Every minute pg_cron runs tamagotchi_push_tick(): only if something is due it calls the Edge Function
-- tamagotchi-push-send (pg_net), which takes the due messages with tamagotchi_push_claim(). A message is taken at
-- most once: it is marked in the transaction that returns it. While the game is open in front of the user (heartbeat
-- younger than 90 s) nothing is taken. Afterwards pet notices that became due up to the last heartbeat are dropped (the
-- player was there), later ones are sent; friend requests and proposals wait. Pet notices older than 2 h are dropped.
--
-- No access for clients, and service_role only gets the RPCs of the two Edge Functions (setup, subscribe, unsubscribe,
-- sender, claim, report). Account deletion removes everything (ON DELETE CASCADE).

create extension if not exists pgcrypto with schema extensions;

-- ---------- tables ----------

create table public.tamagotchi_push_config (
  id boolean primary key default true check (id),
  vapid_public text not null check (vapid_public ~ '^[A-Za-z0-9_-]{87}$'),
  vapid_private jsonb not null check (jsonb_typeof(vapid_private) = 'object'),
  cron_secret text not null default encode(extensions.gen_random_bytes(32), 'hex') check (cron_secret ~ '^[0-9a-f]{64}$'),
  base_url text not null check (base_url ~ '^https?://[A-Za-z0-9._-]+(:[0-9]{1,5})?$'),
  created_at timestamptz not null default now()
);

create table public.tamagotchi_push_subscriptions (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  endpoint text not null unique check (char_length(endpoint) between 20 and 2048 and endpoint ~ '^https://[!-~]+$'),
  p256dh text not null check (p256dh ~ '^[A-Za-z0-9_-]{87}$'),
  auth text not null check (auth ~ '^[A-Za-z0-9_-]{22}$'),
  created_at timestamptz not null default now(),
  -- last time the browser registered itself (over the limit the longest unseen one goes)
  seen_at timestamptz not null default now(),
  -- consecutive failed deliveries, for troubleshooting only
  failures integer not null default 0 check (failures >= 0),
  last_failure_at timestamptz
);
create index tamagotchi_push_subscriptions_user on public.tamagotchi_push_subscriptions (user_id);

create table public.tamagotchi_push_state (
  user_id uuid primary key references auth.users (id) on delete cascade,
  last_t bigint not null,
  next_t bigint,
  -- the save next_t was computed from
  plan_rev integer,
  plan_at timestamptz
);

create table public.tamagotchi_push_queue (
  user_id uuid not null references auth.users (id) on delete cascade,
  kind text not null check (kind in ('friend', 'marriage')),
  sender uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  sent_at timestamptz,
  primary key (user_id, kind, sender)
);
create index tamagotchi_push_queue_sender on public.tamagotchi_push_queue (sender);

alter table public.tamagotchi_push_config enable row level security;
alter table public.tamagotchi_push_subscriptions enable row level security;
alter table public.tamagotchi_push_state enable row level security;
alter table public.tamagotchi_push_queue enable row level security;
revoke all on public.tamagotchi_push_config, public.tamagotchi_push_subscriptions, public.tamagotchi_push_state,
  public.tamagotchi_push_queue from public, anon, authenticated, service_role;

-- ---------- internal helpers ----------

create function public.tamagotchi_push_now() returns bigint
language sql stable set search_path = '' as $$
  select floor(extract(epoch from now()) * 1000)::bigint
$$;

-- The valid entries of the plan in a save (none if it is missing, malformed or belongs to another revision). One check
-- per statement: inside a single expression SQL does not promise that a cast runs only after its type check.
create function public.tamagotchi_push_items(p_state jsonb, p_rev integer) returns table (t bigint, b text)
language plpgsql immutable set search_path = '' as $$
declare
  plan jsonb;
  item jsonb;
  n numeric;
begin
  if p_state is null or p_rev is null then return; end if;
  plan := p_state -> 'push';
  if jsonb_typeof(plan) is distinct from 'object' then return; end if;
  if jsonb_typeof(plan -> 'rev') is distinct from 'number' then return; end if;
  if (plan -> 'rev')::numeric <> p_rev then return; end if;
  if jsonb_typeof(plan -> 'items') is distinct from 'array' then return; end if;
  for i in 0 .. least(jsonb_array_length(plan -> 'items'), 24) - 1 loop
    item := plan -> 'items' -> i;
    if jsonb_typeof(item) is distinct from 'object' then continue; end if;
    if jsonb_typeof(item -> 't') is distinct from 'number' then continue; end if;
    if jsonb_typeof(item -> 'b') is distinct from 'string' then continue; end if;
    n := (item -> 't')::numeric;
    if n < 0 or n > 8640000000000000 then continue; end if; -- range of a JavaScript date
    b := left(btrim(regexp_replace(left(item ->> 'b', 500), '[[:cntrl:][:space:]]+', ' ', 'g')), 160);
    if b = '' then continue; end if;
    t := floor(n)::bigint;
    return next;
  end loop;
end $$;

-- First plan entry after `p_after`, or null. Never fails: one account's save must not stop the run for the others.
create function public.tamagotchi_push_next(p_state jsonb, p_rev integer, p_after bigint) returns bigint
language plpgsql immutable set search_path = '' as $$
begin
  return (select min(i.t) from public.tamagotchi_push_items(p_state, p_rev) i where i.t > p_after);
exception when others then
  return null;
end $$;

-- Is the game open in front of this user right now?
create function public.tamagotchi_push_present(p_user uuid) returns boolean
language sql stable set search_path = '' as $$
  select exists (select 1 from public.tamagotchi_presence where user_id = p_user and last_seen > now() - interval '90 seconds')
$$;

-- Time of the last heartbeat (epoch ms), null if there was none. Pet notices up to then were seen in the game.
create function public.tamagotchi_push_seen(p_user uuid) returns bigint
language sql stable set search_path = '' as $$
  select floor(extract(epoch from last_seen) * 1000)::bigint from public.tamagotchi_presence where user_id = p_user
$$;

-- Text of a queued notice, or null if it no longer applies (answered, withdrawn, another pet): the same conditions as
-- in tamagotchi_friend_requests() and tamagotchi_marriage_proposals().
create function public.tamagotchi_push_social_text(p_user uuid, p_kind text, p_sender uuid) returns text
language sql stable set search_path = '' as $$
  select case p_kind
    when 'friend' then (
      select p.username || ' möchte mit dir befreundet sein.'
        from public.tamagotchi_friend_requests r
        join public.tamagotchi_profiles p on p.user_id = r.sender
       where r.sender = p_sender and r.recipient = p_user and r.status = 'open'
    )
    when 'marriage' then (
      select 'Ein Heiratsantrag für ' || mine.pet_name || '!'
        from public.tamagotchi_marriages m
        join public.tamagotchi_profiles mine on mine.user_id = m.target and mine.pet_id = m.target_pet
        join public.tamagotchi_profiles p on p.user_id = m.proposer and p.pet_id = m.proposer_pet
       where m.proposer = p_sender and m.target = p_user and m.status = 'open'
         and m.created_at > now() - interval '7 days'
         and p.stage in ('adult', 'senior') and not p.daycare and p.listed
       order by m.created_at desc limit 1
    )
  end
$$;

-- The browsers of a user that were already registered at `p_since` (a new one gets no old notices).
create function public.tamagotchi_push_targets(p_user uuid, p_since timestamptz) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_agg(jsonb_build_object('id', id, 'endpoint', endpoint, 'p256dh', p256dh, 'auth', auth) order by id)
    from public.tamagotchi_push_subscriptions
   where user_id = p_user and created_at <= p_since
$$;

-- Recomputes next_t where the save changed (compares revision and time, the state is read only then) or where the
-- entry was seen in the game or became too old meanwhile. Afterwards next_t lies behind the last heartbeat, so a row is
-- not computed again until something changes. First restores a missing state row: one browser removed at the same moment as
-- another one registers can take the row along.
create function public.tamagotchi_push_sync() returns void
language sql set search_path = '' as $$
  insert into public.tamagotchi_push_state (user_id, last_t)
    select distinct x.user_id, public.tamagotchi_push_now() from public.tamagotchi_push_subscriptions x
     where not exists (select 1 from public.tamagotchi_push_state s where s.user_id = x.user_id)
    on conflict do nothing;
  update public.tamagotchi_push_state s
     set plan_rev = v.rev, plan_at = v.updated_at,
         next_t = public.tamagotchi_push_next(v.state, v.rev, greatest(s.last_t, public.tamagotchi_push_seen(s.user_id), public.tamagotchi_push_now() - 7200000))
    from (
      select st.user_id, sv.rev, sv.updated_at, sv.state
        from public.tamagotchi_push_state st left join public.tamagotchi_saves sv on sv.user_id = st.user_id
       where (st.plan_rev is distinct from sv.rev or st.plan_at is distinct from sv.updated_at
              or st.next_t <= public.tamagotchi_push_now() - 7200000
              or st.next_t <= public.tamagotchi_push_seen(st.user_id))
         and not public.tamagotchi_push_present(st.user_id)
    ) v
   where v.user_id = s.user_id
$$;

-- Who has something to be sent now, and since when. Relies on next_t (call tamagotchi_push_sync first).
create function public.tamagotchi_push_due() returns table (user_id uuid, kind text, since timestamptz)
language sql stable set search_path = '' as $$
  select s.user_id, 'pet', to_timestamp(s.next_t / 1000.0)
    from public.tamagotchi_push_state s
   where s.next_t <= public.tamagotchi_push_now()
     and exists (select 1 from public.tamagotchi_push_subscriptions x where x.user_id = s.user_id)
     and not public.tamagotchi_push_present(s.user_id)
  union all
  select q.user_id, 'social', min(q.created_at)
    from public.tamagotchi_push_queue q
   where q.sent_at is null and q.created_at > now() - interval '24 hours'
     and exists (select 1 from public.tamagotchi_push_subscriptions x where x.user_id = q.user_id)
     and not public.tamagotchi_push_present(q.user_id)
     and public.tamagotchi_push_social_text(q.user_id, q.kind, q.sender) is not null
   group by q.user_id
$$;

revoke execute on function public.tamagotchi_push_now(), public.tamagotchi_push_items(jsonb, integer),
  public.tamagotchi_push_next(jsonb, integer, bigint), public.tamagotchi_push_present(uuid),
  public.tamagotchi_push_seen(uuid),
  public.tamagotchi_push_social_text(uuid, text, uuid), public.tamagotchi_push_targets(uuid, timestamptz),
  public.tamagotchi_push_sync(), public.tamagotchi_push_due()
  from public, anon, authenticated, service_role;

-- ---------- setup and subscriptions (Edge Function tamagotchi-push) ----------

-- Returns the public VAPID key, or null if there is none yet and none was passed. Insert-if-absent: with two calls at
-- the same time the first pair stays and both get it. `p_base_url` comes from the function's environment only.
create function public.tamagotchi_push_setup(p_base_url text, p_public text default null, p_private jsonb default null)
returns text
language plpgsql security definer set search_path = '' as $$
begin
  if p_public is not null then
    insert into public.tamagotchi_push_config (vapid_public, vapid_private, base_url)
      values (p_public, p_private, p_base_url) on conflict do nothing;
  end if;
  update public.tamagotchi_push_config set base_url = p_base_url where base_url is distinct from p_base_url;
  return (select vapid_public from public.tamagotchi_push_config);
end $$;

-- Registers a browser for `p_user`. Known endpoint: keys are refreshed, or it moves to this account.
create function public.tamagotchi_push_subscribe(p_user uuid, p_endpoint text, p_p256dh text, p_auth text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform pg_advisory_xact_lock(hashtext('tamagotchi-push:' || p_user::text));
  delete from public.tamagotchi_push_subscriptions where endpoint = p_endpoint and user_id <> p_user;
  -- with the first browser the plan starts now
  insert into public.tamagotchi_push_state as s (user_id, last_t) values (p_user, public.tamagotchi_push_now())
    on conflict (user_id) do update set last_t = greatest(s.last_t, excluded.last_t), plan_rev = null, plan_at = null
    where not exists (select 1 from public.tamagotchi_push_subscriptions x where x.user_id = p_user);
  insert into public.tamagotchi_push_subscriptions as s (user_id, endpoint, p256dh, auth)
    values (p_user, p_endpoint, p_p256dh, p_auth)
    on conflict (endpoint) do update
      set user_id = excluded.user_id, p256dh = excluded.p256dh, auth = excluded.auth, seen_at = now(),
          created_at = case when s.user_id = excluded.user_id then s.created_at else now() end,
          failures = 0, last_failure_at = null;
  delete from public.tamagotchi_push_subscriptions
   where id in (select x.id from public.tamagotchi_push_subscriptions x
                 where x.user_id = p_user and x.endpoint <> p_endpoint
                 order by x.seen_at desc, x.id desc offset 9);
end $$;

create function public.tamagotchi_push_unsubscribe(p_user uuid, p_endpoint text) returns void
language sql security definer set search_path = '' as $$
  delete from public.tamagotchi_push_subscriptions where user_id = p_user and endpoint = p_endpoint
$$;

-- Without a browser left nothing else is kept.
create function public.tamagotchi_push_unsubscribed() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.tamagotchi_push_subscriptions where user_id = old.user_id) then
    delete from public.tamagotchi_push_state where user_id = old.user_id;
    delete from public.tamagotchi_push_queue where user_id = old.user_id;
  end if;
  return null;
end $$;
create trigger tamagotchi_push_unsubscribed after delete on public.tamagotchi_push_subscriptions
  for each row execute function public.tamagotchi_push_unsubscribed();

-- ---------- sending (Edge Function tamagotchi-push-send) ----------

create function public.tamagotchi_push_sender()
returns table (cron_secret text, vapid_public text, vapid_private jsonb)
language sql stable security definer set search_path = '' as $$
  select c.cron_secret, c.vapid_public, c.vapid_private from public.tamagotchi_push_config c
$$;

-- Takes the due messages of at most `p_limit` users (pet notices) plus `p_limit` users (social), longest waiting
-- first: { taken, messages: [ { tag, body, subs: [ { id, endpoint, p256dh, auth } ] } ] }. `taken` counts the users
-- handled, also those without a message (all browsers newer than the notice): 0 = nothing left. Several due at once:
-- only the newest pet notice, and one social notice (a proposal before a request), because on the phone they replace
-- each other anyway.
-- One jsonb value instead of rows: the Data API cuts off results after max_rows.
create function public.tamagotchi_push_claim(p_limit integer) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  now_ms bigint := public.tamagotchi_push_now();
  lim integer := least(greatest(coalesce(p_limit, 0), 0), 100);
  result jsonb := '[]'::jsonb;
  taken_users integer := 0;
  u record;
  sv record;
  item_t bigint;
  item_b text;
  asked_at timestamptz;
  subs jsonb;
begin
  -- one claim at a time; the statements below see what the previous one committed
  perform pg_advisory_xact_lock(hashtext('tamagotchi-push-claim'));
  perform public.tamagotchi_push_sync();

  for u in
    select d.user_id, greatest(s.last_t, public.tamagotchi_push_seen(d.user_id)) as after_t from public.tamagotchi_push_due() d
      join public.tamagotchi_push_state s on s.user_id = d.user_id
     where d.kind = 'pet' order by d.since, d.user_id limit lim
  loop
    taken_users := taken_users + 1;
    select x.state, x.rev, x.updated_at into sv from public.tamagotchi_saves x where x.user_id = u.user_id;
    begin
      select i.t, i.b into item_t, item_b from public.tamagotchi_push_items(sv.state, sv.rev) i
       where i.t > u.after_t and i.t <= now_ms and i.t > now_ms - 7200000
       order by i.t desc limit 1;
    exception when others then
      item_t := null;
    end;
    update public.tamagotchi_push_state s
       set last_t = greatest(s.last_t, item_t), plan_rev = sv.rev, plan_at = sv.updated_at,
           next_t = public.tamagotchi_push_next(sv.state, sv.rev, greatest(s.last_t, now_ms))
     where s.user_id = u.user_id;
    if item_t is not null then
      subs := public.tamagotchi_push_targets(u.user_id, to_timestamp(item_t / 1000.0));
      if subs is not null then
        result := result || jsonb_build_object('tag', 'pixelpet', 'body', item_b, 'subs', subs);
      end if;
    end if;
  end loop;

  for u in
    select d.user_id from public.tamagotchi_push_due() d where d.kind = 'social' order by d.since, d.user_id limit lim
  loop
    taken_users := taken_users + 1;
    with taken as (
      update public.tamagotchi_push_queue q set sent_at = now()
       where q.user_id = u.user_id and q.sent_at is null
      returning q.kind, q.sender, q.created_at
    )
    select x.body, x.created_at into item_b, asked_at from (
      select public.tamagotchi_push_social_text(u.user_id, taken.kind, taken.sender) as body, taken.kind, taken.created_at
        from taken
    ) x where x.body is not null
     order by (x.kind = 'marriage') desc, x.created_at desc limit 1;
    if item_b is not null then
      subs := public.tamagotchi_push_targets(u.user_id, asked_at);
      if subs is not null then
        result := result || jsonb_build_object('tag', 'pixelpet-social', 'body', item_b, 'subs', subs);
      end if;
    end if;
  end loop;
  return jsonb_build_object('taken', taken_users, 'messages', result);
end $$;

-- After sending: endpoints that no longer exist (404/410) are deleted, other failures are only counted.
create function public.tamagotchi_push_report(p_gone bigint[], p_failed bigint[], p_ok bigint[]) returns void
language plpgsql security definer set search_path = '' as $$
begin
  delete from public.tamagotchi_push_subscriptions where id = any (p_gone);
  update public.tamagotchi_push_subscriptions set failures = failures + 1, last_failure_at = now() where id = any (p_failed);
  update public.tamagotchi_push_subscriptions set failures = 0, last_failure_at = null where id = any (p_ok) and failures > 0;
end $$;

-- ---------- friend requests and marriage proposals ----------

-- Queues a notice for the recipient. Errors are only logged: the request or proposal itself must never fail.
create function public.tamagotchi_push_enqueue() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  recipient uuid;
  k text;
  asker uuid;
begin
  begin
    if tg_table_name = 'tamagotchi_friend_requests' then
      k := 'friend'; recipient := new.recipient; asker := new.sender;
    else
      k := 'marriage'; recipient := new.target; asker := new.proposer;
    end if;
    if exists (select 1 from public.tamagotchi_push_subscriptions s where s.user_id = recipient) then
      -- the same person again within 24 h: no second notice
      insert into public.tamagotchi_push_queue as q (user_id, kind, sender) values (recipient, k, asker)
        on conflict (user_id, kind, sender) do update set created_at = now(), sent_at = null
        where q.created_at <= now() - interval '24 hours';
    end if;
  exception when others then
    raise warning 'tamagotchi push: notice not queued (%)', sqlstate;
  end;
  return null;
end $$;

create trigger tamagotchi_push_friend_insert after insert on public.tamagotchi_friend_requests
  for each row when (new.status = 'open') execute function public.tamagotchi_push_enqueue();
-- asking again reopens the old row
create trigger tamagotchi_push_friend_reopen after update on public.tamagotchi_friend_requests
  for each row when (new.status = 'open' and old.status <> 'open') execute function public.tamagotchi_push_enqueue();
create trigger tamagotchi_push_marriage_insert after insert on public.tamagotchi_marriages
  for each row when (new.status = 'open') execute function public.tamagotchi_push_enqueue();

-- ---------- cron ----------

-- Every minute: calls the sender if something is due. True = called.
create function public.tamagotchi_push_tick() returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  cfg record;
begin
  select c.base_url, c.cron_secret into cfg from public.tamagotchi_push_config c;
  if cfg.base_url is null then return false; end if;
  perform pg_advisory_xact_lock(hashtext('tamagotchi-push-claim'));
  perform public.tamagotchi_push_sync();
  if not exists (select 1 from public.tamagotchi_push_due()) then return false; end if;
  if to_regnamespace('net') is null then
    raise warning 'tamagotchi push: pg_net is not installed, nothing is sent';
    return false;
  end if;
  perform net.http_post(
    url := cfg.base_url || '/functions/v1/tamagotchi-push-send',
    body := jsonb_build_object('secret', cfg.cron_secret),
    headers := '{"Content-Type": "application/json"}'::jsonb,
    timeout_milliseconds := 30000
  );
  return true;
end $$;

-- Every hour: notices older than 24 h, and the run log of these two jobs (one row a minute) after 3 days.
create function public.tamagotchi_push_purge() returns void
language plpgsql security definer set search_path = '' as $$
begin
  delete from public.tamagotchi_push_queue where created_at <= now() - interval '24 hours';
  delete from public.tamagotchi_push_state s
   where not exists (select 1 from public.tamagotchi_push_subscriptions x where x.user_id = s.user_id);
  begin
    delete from cron.job_run_details d using cron.job j
     where j.jobid = d.jobid and j.jobname in ('tamagotchi-push', 'purge-tamagotchi-push')
       and d.start_time < now() - interval '3 days';
  exception when others then
    raise warning 'tamagotchi push: run log not purged (%)', sqlstate;
  end;
end $$;

revoke execute on function public.tamagotchi_push_setup(text, text, jsonb),
  public.tamagotchi_push_subscribe(uuid, text, text, text), public.tamagotchi_push_unsubscribe(uuid, text),
  public.tamagotchi_push_unsubscribed(), public.tamagotchi_push_sender(), public.tamagotchi_push_claim(integer),
  public.tamagotchi_push_report(bigint[], bigint[], bigint[]), public.tamagotchi_push_enqueue(),
  public.tamagotchi_push_tick(), public.tamagotchi_push_purge()
  from public, anon, authenticated, service_role;
grant execute on function public.tamagotchi_push_setup(text, text, jsonb),
  public.tamagotchi_push_subscribe(uuid, text, text, text), public.tamagotchi_push_unsubscribe(uuid, text),
  public.tamagotchi_push_sender(), public.tamagotchi_push_claim(integer),
  public.tamagotchi_push_report(bigint[], bigint[], bigint[])
  to service_role;

-- pg_net and pg_cron ship with hosted Supabase and the local image. If one is missing, skip it instead of failing: then
-- enable it (Dashboard → Database → Extensions) and re-run the block below in the SQL editor.
do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_net') then
    create extension if not exists pg_net with schema extensions; -- its functions live in the schema net
  else
    raise notice 'pg_net not available: no push messages are sent';
  end if;
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron with schema pg_catalog;
    perform cron.schedule('tamagotchi-push', '* * * * *', 'select public.tamagotchi_push_tick()');
    perform cron.schedule('purge-tamagotchi-push', '37 * * * *', 'select public.tamagotchi_push_purge()');
  else
    raise notice 'pg_cron not available: tamagotchi-push not scheduled';
  end if;
end $$;
