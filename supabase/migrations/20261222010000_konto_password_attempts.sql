-- Konto: race-free limit for password checks (verifyPassword) and cleanup after a new password.
--
-- Before, the Edge Functions asked konto_password_check_allowed, checked the password and then recorded a failure:
-- parallel requests all passed the first step. Now every check is recorded BEFORE the password is tried and taken
-- back if it turns out not to be a wrong password. konto_password_check_allowed / konto_note_password_failure stay for
-- the functions deployed before this migration (same table, so both count together); drop them in a later migration.

alter table public.konto_password_failures add column id bigint generated always as identity primary key;

-- Reserves one attempt. Returns its id, or null when the user already has p_max attempts in the last p_window.
create function public.konto_password_check_begin(p_user_id uuid, p_max int, p_window interval) returns bigint
language plpgsql security definer set search_path = '' as $$
declare
  v_id bigint;
begin
  perform pg_advisory_xact_lock(hashtext('konto-password:' || p_user_id::text));
  if (select count(*) from public.konto_password_failures
       where user_id = p_user_id and created_at > clock_timestamp() - p_window) >= p_max then
    return null;
  end if;
  insert into public.konto_password_failures (user_id, created_at) values (p_user_id, clock_timestamp())
  returning id into v_id;
  return v_id;
end $$;

-- Ends a reserved attempt that was NOT a wrong password. p_correct = true: right password, the counter starts over
-- (this and all earlier attempts are removed). false: the check could not be made (Auth unavailable), only this
-- attempt is taken back. A wrong password needs no call: the reservation simply stays.
create function public.konto_password_check_end(p_user_id uuid, p_attempt bigint, p_correct boolean) returns void
language sql security definer set search_path = '' as $$
  delete from public.konto_password_failures
   where user_id = p_user_id and (id = p_attempt or (p_correct and id < p_attempt));
$$;

-- After a password change or reset: clears the failed attempts and everything a previous password holder may have
-- left open: all unused links (confirmation and reset) and a pending new recovery address. Otherwise an intruder's
-- pending address could still be confirmed after the owner took the account back. The confirmed address stays; an
-- unconfirmed first address stays too, but needs a new link.
create function public.konto_password_changed(p_user_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform pg_advisory_xact_lock(hashtext('konto-token:verify_email:' || p_user_id::text));
  delete from public.konto_password_failures where user_id = p_user_id;
  update public.konto_recovery_emails set pending_email = null where user_id = p_user_id and pending_email is not null;
  update public.konto_tokens set used_at = now() where user_id = p_user_id and used_at is null;
end $$;

revoke execute on function public.konto_password_check_begin(uuid, int, interval) from public, anon, authenticated;
revoke execute on function public.konto_password_check_end(uuid, bigint, boolean) from public, anon, authenticated;
revoke execute on function public.konto_password_changed(uuid) from public, anon, authenticated;
grant execute on function public.konto_password_check_begin(uuid, int, interval) to service_role;
grant execute on function public.konto_password_check_end(uuid, bigint, boolean) to service_role;
grant execute on function public.konto_password_changed(uuid) to service_role;
