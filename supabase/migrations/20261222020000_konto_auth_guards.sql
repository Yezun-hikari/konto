-- Konto: two ways to turn a stolen access token into permanent access are closed at the database level, because
-- GoTrue offers both endpoints to every signed-in user. A rejected call ends as a GoTrue 500 ("Database error" /
-- "Error creating identity"); our own pages never make these calls.

-- 1) No password on accounts with a real address (Google accounts). PUT /auth/v1/user { password } would otherwise
--    add a password login (real address + password) to a Google account. Not affected:
--    * password accounts and sign-ups (synthetic address);
--    * guest upgrade (updateUser { email, password }): GoTrue writes the password first, while email is still null,
--      then the synthetic address;
--    * new and returning Google users (GoTrue stores no password for them: null or '').
create function public.konto_guard_password() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(new.encrypted_password, '') <> ''
     and new.email is not null
     and new.email !~ '^[a-z0-9_]{3,20}@users\.yezun-games\.invalid$' then
    raise exception 'password_not_allowed' using errcode = 'check_violation';
  end if;
  return new;
end $$;
revoke execute on function public.konto_guard_password() from public, anon, authenticated;

create trigger konto_guard_password before insert or update of encrypted_password, email on auth.users
  for each row execute function public.konto_guard_password();

-- 2) No further sign-in provider on registered accounts. enable_manual_linking must stay on (a guest becomes a
--    Google account via linkIdentity), but it would also let a stolen token link a foreign Google identity to a
--    password or Google account; that login survives password change and reset. Allowed:
--    * guests (still is_anonymous at this point, see the order of steps in 20261110050000_konto_usernames_google.sql);
--    * the first identity of a new Google user (real address, no identity yet);
--    * 'email' identities (sign-up, guest upgrade).
create function public.konto_guard_identity() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.provider <> 'email' and exists (
    select 1 from auth.users u
     where u.id = new.user_id
       and not u.is_anonymous
       and (u.email ~ '@users\.yezun-games\.invalid$'
            or exists (select 1 from auth.identities i where i.user_id = u.id))
  ) then
    raise exception 'identity_linking_not_allowed' using errcode = 'check_violation';
  end if;
  return new;
end $$;
revoke execute on function public.konto_guard_identity() from public, anon, authenticated;

create trigger konto_guard_identity before insert on auth.identities
  for each row execute function public.konto_guard_identity();
