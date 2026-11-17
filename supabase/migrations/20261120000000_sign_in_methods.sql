-- v1.11: tell the login screen how an email can sign in, so it can say
-- "this email is not registered" or "this email uses Google" instead of a
-- vague "wrong email or password".
--
-- Returns a subset of:
--   'password'    the account has a FurniSmart password (email + password login works)
--   'google'      the account is linked to Google
--   'unconfirmed' signed up but never entered the email code
-- An empty array means no account uses this email.
--
-- Trade-off: anyone can learn whether an email is registered (the same is
-- true of most consumer apps' sign-up screens). Nothing else is revealed.

create function public.email_sign_in_methods(p_email text)
returns text[]
language sql
stable
security definer
set search_path = ''
as $$
    select coalesce(
        (select array_remove(array[
                    case when u.encrypted_password is not null and u.encrypted_password <> '' then 'password' end,
                    case when exists (select 1 from auth.identities i
                                      where i.user_id = u.id and i.provider = 'google') then 'google' end,
                    case when u.email_confirmed_at is null then 'unconfirmed' end
                ], null)
         from auth.users u
         where lower(u.email) = lower(trim(p_email))
           and u.deleted_at is null
         limit 1),
        array[]::text[]);
$$;

revoke execute on function public.email_sign_in_methods(text) from public;
grant execute on function public.email_sign_in_methods(text) to anon, authenticated;
