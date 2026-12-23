-- Konto: changing the recovery address no longer drops the confirmed one, and daily limits for reset mails.
--
-- Signatures of the existing RPCs stay the same, so the Edge Functions deployed before this migration keep working
-- against it (the migration goes live first, the functions follow).

-- ---------- pending address ----------

-- A new address for an account that already has a CONFIRMED one waits here until its link is opened. Until then the
-- confirmed address stays in force (password reset). A first, not yet confirmed address is still stored in `email`
-- with verified_at null, as before. Rows from before this migration stay as they are.
alter table public.konto_recovery_emails
  add column pending_email text check (char_length(pending_email) between 3 and 254),
  add constraint konto_recovery_emails_pending_needs_verified check (pending_email is null or verified_at is not null);

-- ---------- mail log per kind ----------

-- Confirmation, reset and notice mails are counted separately: sign-ups must not use up the limit for resets.
alter table public.konto_mail_log
  add column kind text not null default 'verify_email' check (kind in ('verify_email', 'reset_password', 'notice'));
drop index public.konto_mail_log_recipient;
drop index public.konto_mail_log_created;
create index konto_mail_log_recipient on public.konto_mail_log (kind, recipient_hash, created_at);
create index konto_mail_log_created on public.konto_mail_log (kind, created_at);

-- Lock order everywhere: per user ('konto-token:<kind>:<user>'), then global ('konto-mail-log').

-- Stores a new address and its verify_email token (24 h). Limits as before (p_max_per_hour per account, 3 per address
-- and day, 200 per day in total; now counted for confirmation mails only). Returns false (nothing changed) when any
-- limit is hit. New: a confirmed address is kept, the new one only becomes pending_email. Only older confirmation
-- links are invalidated; reset links to the confirmed address stay valid until the new one takes over.
create or replace function public.konto_set_recovery_email(p_user_id uuid, p_email text, p_token_hash text, p_max_per_hour int)
returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  v_hash text := encode(sha256(convert_to(lower(p_email), 'UTF8')), 'hex');
begin
  perform pg_advisory_xact_lock(hashtext('konto-token:verify_email:' || p_user_id::text));
  perform pg_advisory_xact_lock(hashtext('konto-mail-log'));
  if (select count(*) from public.konto_tokens
       where user_id = p_user_id and kind = 'verify_email'
         and created_at > clock_timestamp() - interval '1 hour') >= p_max_per_hour then
    return false;
  end if;
  if (select count(*) from public.konto_mail_log
       where kind = 'verify_email' and recipient_hash = v_hash
         and created_at > clock_timestamp() - interval '1 day') >= 3 then
    return false;
  end if;
  if (select count(*) from public.konto_mail_log
       where kind = 'verify_email' and created_at > clock_timestamp() - interval '1 day') >= 200 then
    return false;
  end if;
  insert into public.konto_mail_log (kind, recipient_hash, created_at) values ('verify_email', v_hash, clock_timestamp());
  insert into public.konto_recovery_emails as r (user_id, email, verified_at, created_at)
  values (p_user_id, p_email, null, now())
  on conflict (user_id) do update
     set email = case when r.verified_at is null then excluded.email else r.email end,
         created_at = case when r.verified_at is null then excluded.created_at else r.created_at end,
         pending_email = case when r.verified_at is null then null else excluded.email end;
  update public.konto_tokens set used_at = clock_timestamp()
   where user_id = p_user_id and kind = 'verify_email' and used_at is null;
  insert into public.konto_tokens (token_hash, user_id, kind, email, created_at, expires_at)
  values (p_token_hash, p_user_id, 'verify_email', p_email, clock_timestamp(), clock_timestamp() + interval '24 hours');
  return true;
end $$;

-- As before (removes the address, confirmed and pending, and invalidates all open links), now under the same lock.
create or replace function public.konto_remove_recovery_email(p_user_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform pg_advisory_xact_lock(hashtext('konto-token:verify_email:' || p_user_id::text));
  delete from public.konto_recovery_emails where user_id = p_user_id;
  update public.konto_tokens set used_at = now() where user_id = p_user_id and used_at is null;
end $$;

-- As before (consumes the token, marks address and account confirmed), new: a pending address replaces the confirmed
-- one here. Open reset links went to the old address and are invalidated then.
create or replace function public.konto_verify_recovery_email(p_token_hash text) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  t public.konto_tokens;
  v_user uuid;
begin
  select k.user_id into v_user from public.konto_tokens k where k.token_hash = p_token_hash and k.kind = 'verify_email';
  if v_user is null then
    return false;
  end if;
  perform pg_advisory_xact_lock(hashtext('konto-token:verify_email:' || v_user::text));
  update public.konto_tokens set used_at = now()
   where token_hash = p_token_hash and kind = 'verify_email' and used_at is null and expires_at > now()
  returning * into t;
  if t.token_hash is null then
    return false;
  end if;
  update public.konto_recovery_emails r
     set email = t.email, pending_email = null, verified_at = now()
   where r.user_id = t.user_id
     and ((r.verified_at is null and r.email = t.email) or r.pending_email = t.email);
  if not found then
    return false;
  end if;
  update public.konto_tokens set used_at = now()
   where user_id = t.user_id and kind = 'reset_password' and used_at is null and email <> t.email;
  update auth.users u
     set raw_app_meta_data = coalesce(u.raw_app_meta_data, '{}'::jsonb) || '{"email_verified": true}'::jsonb
   where u.id = t.user_id
     and (u.raw_app_meta_data -> 'email_verified') is distinct from 'true'::jsonb;
  return true;
end $$;

-- "ma***@example.com" (same mask as before)
create function public.konto_mask_email(p_email text) returns text
language sql immutable security definer set search_path = '' as $$
  select left(split_part(p_email, '@', 1), least(2, greatest(char_length(split_part(p_email, '@', 1)) - 1, 1)))
           || '***@' || split_part(p_email, '@', 2);
$$;
revoke execute on function public.konto_mask_email(text) from public, anon, authenticated;
grant execute on function public.konto_mask_email(text) to service_role;

-- New column pending_email (masked, null = no change open). A changed result type needs drop + create; older SDKs
-- read `email` and `verified` by name and ignore the new column.
drop function public.konto_recovery_email_status();
create function public.konto_recovery_email_status()
returns table (email text, verified boolean, pending_email text)
language sql stable security definer set search_path = '' as $$
  select public.konto_mask_email(r.email), r.verified_at is not null, public.konto_mask_email(r.pending_email)
    from public.konto_recovery_emails r
   where r.user_id = (select auth.uid());
$$;
revoke execute on function public.konto_recovery_email_status() from public, anon;
grant execute on function public.konto_recovery_email_status() to authenticated;

-- ---------- daily limits for reset mails ----------

-- As before (at most p_max_per_hour per account and hour), plus limits from konto_mail_log. Returns false when rate
-- limited (nothing stored, the newest link stays valid).
-- * Per recipient (all accounts with this address together): 6 mails in 24 h without restriction, after that one
--   every 2 hours. Anyone who knows a username can trigger these mails, so a fixed daily maximum would let a stranger
--   use it up in minutes and block the real owner for the rest of the day. With the spacing the owner waits at most
--   2 hours, and the flood drops from 72 mails a day per account to about 12-17 per address. Every mail a stranger
--   triggers also hands the owner a working link.
-- * 300 per day in total, counted separately from confirmation mails.
create or replace function public.konto_issue_token(
  p_user_id uuid, p_kind text, p_email text, p_token_hash text, p_ttl interval, p_max_per_hour int
) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  v_hash text := encode(sha256(convert_to(lower(p_email), 'UTF8')), 'hex');
  v_count int;
  v_last timestamptz;
begin
  perform pg_advisory_xact_lock(hashtext('konto-token:' || p_kind || ':' || p_user_id::text));
  perform pg_advisory_xact_lock(hashtext('konto-mail-log'));
  if (select count(*) from public.konto_tokens
       where user_id = p_user_id and kind = p_kind
         and created_at > clock_timestamp() - interval '1 hour') >= p_max_per_hour then
    return false;
  end if;
  select count(*), max(created_at) into v_count, v_last from public.konto_mail_log
   where kind = p_kind and recipient_hash = v_hash and created_at > clock_timestamp() - interval '1 day';
  if v_count >= 6 and v_last > clock_timestamp() - interval '2 hours' then
    return false;
  end if;
  if (select count(*) from public.konto_mail_log
       where kind = p_kind and created_at > clock_timestamp() - interval '1 day') >= 300 then
    return false;
  end if;
  insert into public.konto_mail_log (kind, recipient_hash, created_at) values (p_kind, v_hash, clock_timestamp());
  update public.konto_tokens set used_at = clock_timestamp()
   where user_id = p_user_id and kind = p_kind and used_at is null;
  insert into public.konto_tokens (token_hash, user_id, kind, email, created_at, expires_at)
  values (p_token_hash, p_user_id, p_kind, p_email, clock_timestamp(), clock_timestamp() + p_ttl);
  return true;
end $$;

-- ---------- notice mails ----------

-- Before a security notice (address changed/removed, password changed/reset) is sent: at most 10 per recipient and
-- day. True = send it (counted).
create function public.konto_reserve_notice(p_email text) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  v_hash text := encode(sha256(convert_to(lower(p_email), 'UTF8')), 'hex');
begin
  perform pg_advisory_xact_lock(hashtext('konto-mail-log'));
  if (select count(*) from public.konto_mail_log
       where kind = 'notice' and recipient_hash = v_hash
         and created_at > clock_timestamp() - interval '1 day') >= 10 then
    return false;
  end if;
  insert into public.konto_mail_log (kind, recipient_hash, created_at) values ('notice', v_hash, clock_timestamp());
  return true;
end $$;
revoke execute on function public.konto_reserve_notice(text) from public, anon, authenticated;
grant execute on function public.konto_reserve_notice(text) to service_role;
