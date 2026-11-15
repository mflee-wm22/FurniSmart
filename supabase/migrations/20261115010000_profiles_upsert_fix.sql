-- PostgREST upsert (ON CONFLICT DO UPDATE) also sets the conflict column `id`,
-- so the update privilege must include it. RLS with check (id = auth.uid())
-- still prevents changing it to anything else.
grant update (id) on public.profiles to authenticated;

-- updated_at is maintained by the database, not sent by the client.
create function public.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
    new.updated_at := now();
    return new;
end;
$$;

create trigger profiles_set_updated_at
    before insert or update on public.profiles
    for each row execute function public.set_updated_at();
