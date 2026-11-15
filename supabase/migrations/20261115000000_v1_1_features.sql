-- =============================================================================
-- FurniSmart v1.1
--   * Suggestions are stored as a translation code + params (multi-language).
--     Existing English rows are kept as code 'legacy.text' with the old text.
--   * Room size can be estimated; a 2D layout plan is stored per analysis.
--   * profiles table + private "avatars" bucket for the Profile page.
--   * delete_my_account() for "Delete account" in Settings.
-- =============================================================================

-- ---------------------------------------------------------------------------
-- 1. suggestions: message -> message_code + message_params
-- ---------------------------------------------------------------------------
alter table public.suggestions
    add column message_code   text,
    add column message_params jsonb not null default '{}'::jsonb;

update public.suggestions
set message_code   = 'legacy.text',
    message_params = jsonb_build_object('text', message);

alter table public.suggestions
    alter column message_code set not null,
    add constraint suggestions_message_code_format
        check (message_code ~ '^[a-z_]+(\.[a-z_]+)+$' and char_length(message_code) <= 60),
    add constraint suggestions_message_params_object
        check (jsonb_typeof(message_params) = 'object');

alter table public.suggestions drop column message;

-- ---------------------------------------------------------------------------
-- 2. room_analyses: estimated dimensions + layout plan
-- ---------------------------------------------------------------------------
alter table public.room_analyses
    add column dimensions_estimated boolean not null default false,
    add column layout jsonb check (layout is null or jsonb_typeof(layout) = 'object');

grant update (dimensions_estimated, layout) on public.room_analyses to authenticated;

-- ---------------------------------------------------------------------------
-- 3. save_recommendations v2
-- ---------------------------------------------------------------------------
create or replace function public.save_recommendations(p_analysis_id uuid, p_payload jsonb)
returns void
language plpgsql
security invoker
set search_path = ''
as $$
declare
    v_summary jsonb := p_payload -> 'space_summary';
begin
    if auth.uid() is null then
        raise exception 'Not authenticated' using errcode = '42501';
    end if;

    update public.room_analyses
    set room_length_m        = (p_payload ->> 'room_length_m')::numeric,
        room_width_m         = (p_payload ->> 'room_width_m')::numeric,
        dimensions_estimated = coalesce((p_payload ->> 'dimensions_estimated')::boolean, false),
        occupied_area_m2     = (v_summary ->> 'occupied_area_m2')::numeric,
        occupancy_pct        = (v_summary ->> 'occupancy_pct')::numeric,
        high_occupancy       = (v_summary ->> 'high_occupancy')::boolean,
        layout               = p_payload -> 'layout'
    where id = p_analysis_id;  -- RLS limits this to the caller's own row

    if not found then
        raise exception 'Analysis not found' using errcode = 'P0002';
    end if;

    delete from public.colour_recommendations where analysis_id = p_analysis_id;
    delete from public.suggestions where analysis_id = p_analysis_id;

    insert into public.colour_recommendations
        (analysis_id, rule_type, recommended_hex, source_hex, harmony_score, sort_order)
    select p_analysis_id,
           r.item ->> 'rule_type',
           r.item ->> 'recommended_hex',
           r.item ->> 'source_hex',
           (r.item ->> 'harmony_score')::numeric,
           r.idx::smallint
    from jsonb_array_elements(coalesce(p_payload -> 'colour_recommendations', '[]'::jsonb))
         with ordinality as r(item, idx);

    insert into public.suggestions
        (analysis_id, kind, scenario, message_code, message_params, sort_order)
    select p_analysis_id, 'arrangement',
           a.item ->> 'scenario',
           a.item -> 'message' ->> 'code',
           coalesce(a.item -> 'message' -> 'params', '{}'::jsonb),
           a.idx::smallint
    from jsonb_array_elements(coalesce(p_payload -> 'arrangement_suggestions', '[]'::jsonb))
         with ordinality as a(item, idx);

    insert into public.suggestions
        (analysis_id, kind, message_code, message_params, furniture_type, size_label,
         max_length_m, max_width_m, fits, sort_order)
    select p_analysis_id, 'size',
           s.item -> 'message' ->> 'code',
           coalesce(s.item -> 'message' -> 'params', '{}'::jsonb),
           s.item ->> 'furniture_type',
           s.item ->> 'size_label',
           (s.item ->> 'max_length_m')::numeric,
           (s.item ->> 'max_width_m')::numeric,
           (s.item ->> 'fits')::boolean,
           s.idx::smallint
    from jsonb_array_elements(coalesce(p_payload -> 'size_suggestions', '[]'::jsonb))
         with ordinality as s(item, idx);
end;
$$;

-- ---------------------------------------------------------------------------
-- 4. profiles
-- ---------------------------------------------------------------------------
create table public.profiles (
    id            uuid primary key default auth.uid()
                  references auth.users (id) on delete cascade,
    display_name  text check (display_name is null or char_length(display_name) <= 50),
    -- Path inside the "avatars" bucket: <user_id>/avatar.jpg
    avatar_path   text,
    updated_at    timestamptz not null default now()
);

revoke all on public.profiles from anon, authenticated, public;
grant select on public.profiles to authenticated;
grant insert (id, display_name, avatar_path, updated_at) on public.profiles to authenticated;
grant update (display_name, avatar_path, updated_at) on public.profiles to authenticated;

alter table public.profiles enable row level security;

create policy "profiles_select_own" on public.profiles
    for select to authenticated using (id = (select auth.uid()));
create policy "profiles_insert_own" on public.profiles
    for insert to authenticated with check (
        id = (select auth.uid())
        and (avatar_path is null or split_part(avatar_path, '/', 1) = (select auth.uid())::text)
    );
create policy "profiles_update_own" on public.profiles
    for update to authenticated
    using (id = (select auth.uid()))
    with check (
        id = (select auth.uid())
        and (avatar_path is null or split_part(avatar_path, '/', 1) = (select auth.uid())::text)
    );

-- ---------------------------------------------------------------------------
-- 5. avatars bucket (private, own folder only)
-- ---------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('avatars', 'avatars', false, 2097152, array['image/jpeg', 'image/png'])
on conflict (id) do nothing;

create policy "avatars_select_own" on storage.objects
    for select to authenticated using (
        bucket_id = 'avatars' and (storage.foldername(name))[1] = (select auth.uid())::text
    );
create policy "avatars_insert_own" on storage.objects
    for insert to authenticated with check (
        bucket_id = 'avatars' and (storage.foldername(name))[1] = (select auth.uid())::text
    );
-- Needed for upsert (replacing the avatar).
create policy "avatars_update_own" on storage.objects
    for update to authenticated
    using (bucket_id = 'avatars' and (storage.foldername(name))[1] = (select auth.uid())::text)
    with check (bucket_id = 'avatars' and (storage.foldername(name))[1] = (select auth.uid())::text);
create policy "avatars_delete_own" on storage.objects
    for delete to authenticated using (
        bucket_id = 'avatars' and (storage.foldername(name))[1] = (select auth.uid())::text
    );

-- ---------------------------------------------------------------------------
-- 6. Delete own account. SECURITY DEFINER because users cannot delete from
--    auth.users themselves; it can only ever delete the caller (auth.uid()).
--    All public.* rows cascade. Storage files are removed by the backend
--    through the Storage API *before* calling this.
-- ---------------------------------------------------------------------------
create function public.delete_my_account()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_uid uuid := auth.uid();
begin
    if v_uid is null then
        raise exception 'Not authenticated' using errcode = '42501';
    end if;
    delete from auth.users where id = v_uid;
end;
$$;

revoke execute on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;
