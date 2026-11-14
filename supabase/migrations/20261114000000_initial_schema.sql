-- =============================================================================
-- FurniSmart initial schema (RSW3 Section 4.2 Data Design, 4.4 Security Design)
--
-- Six normalised tables, all owned by a Supabase Auth user:
--   room_analyses           1 row per saved room photo analysis
--   dominant_colours        3-5 rows per analysis   (FR2, Algorithm 1)
--   detected_furniture      0-n rows per analysis   (FR4, Algorithm 2)
--   colour_recommendations  0-n rows per analysis   (FR3, Algorithm 3)
--   suggestions             0-n rows per analysis   (FR5 arrangement, FR6 size)
--   compatibility_checks    0-n rows per analysis   (FR7, Algorithm 4)
--
-- Deleting a room_analyses row cascades to every child row (FR13).
-- Row Level Security isolates each user's data (Section 4.4.2).
-- The FastAPI backend calls PostgREST with the *user's own JWT*, so every
-- query below runs as that user and RLS is always enforced.
-- =============================================================================

-- ---------------------------------------------------------------------------
-- 1. Tables
-- ---------------------------------------------------------------------------

create table public.room_analyses (
    id                uuid primary key default gen_random_uuid(),
    user_id           uuid not null default auth.uid()
                      references auth.users (id) on delete cascade,
    title             text not null default 'My Room'
                      check (char_length(title) between 1 and 100),
    -- Path inside the "furnismart-images" bucket: <user_id>/rooms/<uuid>.jpg
    image_path        text not null,
    image_width       integer not null check (image_width > 0),
    image_height      integer not null check (image_height > 0),
    is_empty_room     boolean not null default false,
    -- false = draft (current, unsaved analysis). true = user tapped "Save" (UD4
    -- step 3) and it appears in History. Recommendations and compatibility
    -- checks belong to the analysis and are saved together with it.
    is_saved          boolean not null default false,
    -- Filled in when recommendations are generated (FR6). Null until then.
    room_length_m     numeric(5, 2) check (room_length_m > 0 and room_length_m <= 50),
    room_width_m      numeric(5, 2) check (room_width_m > 0 and room_width_m <= 50),
    occupied_area_m2  numeric(7, 2) check (occupied_area_m2 >= 0),
    -- Can exceed 100% when estimated footprints are larger than the room.
    -- Max possible: 3.0 m2 bed in a 0.1 x 0.1 m room = 30000%.
    occupancy_pct     numeric(7, 2) check (occupancy_pct >= 0),
    high_occupancy    boolean,
    created_at        timestamptz not null default now(),
    -- Dimensions are either both present or both absent.
    constraint room_dimensions_pair check (
        (room_length_m is null) = (room_width_m is null)
    )
);

create table public.dominant_colours (
    id              uuid primary key default gen_random_uuid(),
    analysis_id     uuid not null references public.room_analyses (id) on delete cascade,
    rank            smallint not null check (rank between 1 and 5),
    hex_code        text not null check (hex_code ~ '^#[0-9A-F]{6}$'),
    proportion_pct  numeric(5, 2) not null check (proportion_pct between 0 and 100),
    hue             numeric(5, 2) not null check (hue >= 0 and hue < 360),
    saturation_pct  numeric(5, 2) not null check (saturation_pct between 0 and 100),
    value_pct       numeric(5, 2) not null check (value_pct between 0 and 100),
    unique (analysis_id, rank)
);

create table public.detected_furniture (
    id                uuid primary key default gen_random_uuid(),
    analysis_id       uuid not null references public.room_analyses (id) on delete cascade,
    class_name        text not null,
    -- Bounding box in pixels of the original uploaded image (top-left origin).
    bbox_x            real not null check (bbox_x >= 0),
    bbox_y            real not null check (bbox_y >= 0),
    bbox_width        real not null check (bbox_width > 0),
    bbox_height       real not null check (bbox_height > 0),
    confidence_score  numeric(4, 3) not null check (confidence_score between 0 and 1)
);

create table public.colour_recommendations (
    id               uuid primary key default gen_random_uuid(),
    analysis_id      uuid not null references public.room_analyses (id) on delete cascade,
    rule_type        text not null check (rule_type in ('complementary', 'analogous', 'neutral')),
    recommended_hex  text not null check (recommended_hex ~ '^#[0-9A-F]{6}$'),
    source_hex       text not null check (source_hex ~ '^#[0-9A-F]{6}$'),
    harmony_score    numeric(5, 2) not null check (harmony_score between 0 and 100),
    sort_order       smallint not null default 0
);

-- Arrangement (FR5) and size (FR6) suggestions share one table; "kind" tells
-- them apart. Size-only columns are null for arrangement rows.
create table public.suggestions (
    id              uuid primary key default gen_random_uuid(),
    analysis_id     uuid not null references public.room_analyses (id) on delete cascade,
    kind            text not null check (kind in ('arrangement', 'size')),
    scenario        text check (scenario in ('empty', 'furnished')),
    message         text not null check (char_length(message) between 1 and 500),
    furniture_type  text,
    size_label      text,
    max_length_m    numeric(4, 2) check (max_length_m > 0),
    max_width_m     numeric(4, 2) check (max_width_m > 0),
    fits            boolean,
    sort_order      smallint not null default 0,
    constraint suggestion_shape check (
        (kind = 'arrangement' and scenario is not null and furniture_type is null)
        or
        (kind = 'size' and furniture_type is not null and fits is not null)
    )
);

create table public.compatibility_checks (
    id                       uuid primary key default gen_random_uuid(),
    user_id                  uuid not null default auth.uid()
                             references auth.users (id) on delete cascade,
    analysis_id              uuid not null references public.room_analyses (id) on delete cascade,
    -- Path inside the bucket: <user_id>/products/<uuid>.jpg
    product_image_path       text not null,
    product_hex              text not null check (product_hex ~ '^#[0-9A-F]{6}$'),
    product_hue              numeric(5, 2) not null check (product_hue >= 0 and product_hue < 360),
    product_saturation_pct   numeric(5, 2) not null check (product_saturation_pct between 0 and 100),
    product_value_pct        numeric(5, 2) not null check (product_value_pct between 0 and 100),
    matched_room_hex         text not null check (matched_room_hex ~ '^#[0-9A-F]{6}$'),
    compatibility_score_pct  numeric(5, 2) not null check (compatibility_score_pct between 0 and 100),
    has_colour_clash         boolean not null,
    created_at               timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- 2. Indexes (foreign keys + "history ordered by most recent", UD4 step 6)
-- ---------------------------------------------------------------------------

create index room_analyses_history_idx on public.room_analyses (user_id, is_saved, created_at desc);
create index dominant_colours_analysis_idx on public.dominant_colours (analysis_id);
create index detected_furniture_analysis_idx on public.detected_furniture (analysis_id);
create index colour_recommendations_analysis_idx on public.colour_recommendations (analysis_id);
create index suggestions_analysis_idx on public.suggestions (analysis_id);
create index compatibility_checks_analysis_idx on public.compatibility_checks (analysis_id);
create index compatibility_checks_user_idx on public.compatibility_checks (user_id);

-- ---------------------------------------------------------------------------
-- 3. Privileges: only signed-in users may touch these tables.
-- ---------------------------------------------------------------------------

-- Supabase's default privileges grant ALL to anon and authenticated on new
-- tables, so revoke everything first and grant back only what is needed.
revoke all on
    public.room_analyses, public.dominant_colours, public.detected_furniture,
    public.colour_recommendations, public.suggestions, public.compatibility_checks
from anon, authenticated, public;

grant select, insert, delete on public.room_analyses to authenticated;
-- Column-level: a client can rename/save and store dimensions, but can never
-- rewrite image_path, user_id or the AI results.
grant update (title, is_saved, room_length_m, room_width_m,
              occupied_area_m2, occupancy_pct, high_occupancy)
    on public.room_analyses to authenticated;
grant select, insert, delete on
    public.dominant_colours, public.detected_furniture,
    public.colour_recommendations, public.suggestions, public.compatibility_checks
to authenticated;

-- ---------------------------------------------------------------------------
-- 4. Row Level Security (Section 4.4.2)
-- (select auth.uid()) is wrapped in a sub-select so Postgres evaluates it once
-- per query instead of once per row.
-- ---------------------------------------------------------------------------

alter table public.room_analyses          enable row level security;
alter table public.dominant_colours       enable row level security;
alter table public.detected_furniture     enable row level security;
alter table public.colour_recommendations enable row level security;
alter table public.suggestions            enable row level security;
alter table public.compatibility_checks   enable row level security;

-- room_analyses: owner only. The image must live in the owner's own folder.
create policy "room_analyses_select_own" on public.room_analyses
    for select to authenticated using (user_id = (select auth.uid()));
create policy "room_analyses_insert_own" on public.room_analyses
    for insert to authenticated with check (
        user_id = (select auth.uid())
        and split_part(image_path, '/', 1) = (select auth.uid())::text
    );
create policy "room_analyses_update_own" on public.room_analyses
    for update to authenticated
    using (user_id = (select auth.uid()))
    with check (user_id = (select auth.uid()));
create policy "room_analyses_delete_own" on public.room_analyses
    for delete to authenticated using (user_id = (select auth.uid()));

-- Child tables: allowed when the parent analysis belongs to the caller.
create function public.owns_analysis(p_analysis_id uuid)
returns boolean
language sql
stable
security invoker
set search_path = ''
as $$
    select exists (
        select 1 from public.room_analyses r
        where r.id = p_analysis_id and r.user_id = (select auth.uid())
    );
$$;

do $$
declare
    t text;
begin
    foreach t in array array['dominant_colours', 'detected_furniture',
                             'colour_recommendations', 'suggestions']
    loop
        execute format(
            'create policy %I on public.%I for select to authenticated using (public.owns_analysis(analysis_id))',
            t || '_select_own', t);
        execute format(
            'create policy %I on public.%I for insert to authenticated with check (public.owns_analysis(analysis_id))',
            t || '_insert_own', t);
        execute format(
            'create policy %I on public.%I for delete to authenticated using (public.owns_analysis(analysis_id))',
            t || '_delete_own', t);
    end loop;
end;
$$;

create policy "compatibility_checks_select_own" on public.compatibility_checks
    for select to authenticated using (user_id = (select auth.uid()));
create policy "compatibility_checks_insert_own" on public.compatibility_checks
    for insert to authenticated with check (
        user_id = (select auth.uid())
        and public.owns_analysis(analysis_id)
        and split_part(product_image_path, '/', 1) = (select auth.uid())::text
    );
create policy "compatibility_checks_delete_own" on public.compatibility_checks
    for delete to authenticated using (user_id = (select auth.uid()));

-- ---------------------------------------------------------------------------
-- 5. Atomic save functions (called by FastAPI through PostgREST RPC).
-- SECURITY INVOKER: they run as the calling user, so RLS still applies.
-- A failure anywhere rolls back the whole save, so no half-saved records.
-- ---------------------------------------------------------------------------

create function public.save_room_analysis(p_payload jsonb)
returns uuid
language plpgsql
security invoker
set search_path = ''
as $$
declare
    v_uid uuid := auth.uid();
    v_id  uuid;
begin
    if v_uid is null then
        raise exception 'Not authenticated' using errcode = '42501';
    end if;

    insert into public.room_analyses
        (user_id, title, image_path, image_width, image_height, is_empty_room)
    values (
        v_uid,
        coalesce(nullif(btrim(p_payload ->> 'title'), ''), 'My Room'),
        p_payload ->> 'image_path',
        (p_payload ->> 'image_width')::integer,
        (p_payload ->> 'image_height')::integer,
        coalesce((p_payload ->> 'is_empty_room')::boolean, false)
    )
    returning id into v_id;

    insert into public.dominant_colours
        (analysis_id, rank, hex_code, proportion_pct, hue, saturation_pct, value_pct)
    select v_id,
           c.idx::smallint,
           c.item ->> 'hex_code',
           (c.item ->> 'proportion_pct')::numeric,
           (c.item ->> 'hue')::numeric,
           (c.item ->> 'saturation_pct')::numeric,
           (c.item ->> 'value_pct')::numeric
    from jsonb_array_elements(p_payload -> 'dominant_colours')
         with ordinality as c(item, idx);

    insert into public.detected_furniture
        (analysis_id, class_name, bbox_x, bbox_y, bbox_width, bbox_height, confidence_score)
    select v_id,
           f.item ->> 'class_name',
           (f.item ->> 'bbox_x')::real,
           (f.item ->> 'bbox_y')::real,
           (f.item ->> 'bbox_width')::real,
           (f.item ->> 'bbox_height')::real,
           (f.item ->> 'confidence_score')::numeric
    from jsonb_array_elements(coalesce(p_payload -> 'detected_furniture', '[]'::jsonb))
         as f(item);

    return v_id;
end;
$$;

-- Replaces any previous recommendations for the analysis (user may regenerate
-- with different room dimensions).
create function public.save_recommendations(p_analysis_id uuid, p_payload jsonb)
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
    set room_length_m    = (p_payload ->> 'room_length_m')::numeric,
        room_width_m     = (p_payload ->> 'room_width_m')::numeric,
        occupied_area_m2 = (v_summary ->> 'occupied_area_m2')::numeric,
        occupancy_pct    = (v_summary ->> 'occupancy_pct')::numeric,
        high_occupancy   = (v_summary ->> 'high_occupancy')::boolean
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
        (analysis_id, kind, scenario, message, sort_order)
    select p_analysis_id, 'arrangement', a.item ->> 'scenario', a.item ->> 'message', a.idx::smallint
    from jsonb_array_elements(coalesce(p_payload -> 'arrangement_suggestions', '[]'::jsonb))
         with ordinality as a(item, idx);

    insert into public.suggestions
        (analysis_id, kind, message, furniture_type, size_label,
         max_length_m, max_width_m, fits, sort_order)
    select p_analysis_id, 'size',
           s.item ->> 'message',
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

revoke execute on function public.owns_analysis(uuid) from public, anon;
revoke execute on function public.save_room_analysis(jsonb) from public, anon;
revoke execute on function public.save_recommendations(uuid, jsonb) from public, anon;
grant execute on function public.owns_analysis(uuid) to authenticated;
grant execute on function public.save_room_analysis(jsonb) to authenticated;
grant execute on function public.save_recommendations(uuid, jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- 6. Storage: one private bucket, one folder per user.
--    <user_id>/rooms/<uuid>.jpg     and     <user_id>/products/<uuid>.jpg
-- ---------------------------------------------------------------------------

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('furnismart-images', 'furnismart-images', false, 10485760,
        array['image/jpeg', 'image/png'])
on conflict (id) do nothing;

create policy "furnismart_images_select_own" on storage.objects
    for select to authenticated using (
        bucket_id = 'furnismart-images'
        and (storage.foldername(name))[1] = (select auth.uid())::text
    );
create policy "furnismart_images_insert_own" on storage.objects
    for insert to authenticated with check (
        bucket_id = 'furnismart-images'
        and (storage.foldername(name))[1] = (select auth.uid())::text
    );
create policy "furnismart_images_delete_own" on storage.objects
    for delete to authenticated using (
        bucket_id = 'furnismart-images'
        and (storage.foldername(name))[1] = (select auth.uid())::text
    );
