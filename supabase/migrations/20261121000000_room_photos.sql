-- v1.13: optional extra photos of a room's other walls.
--
-- The main photo (room_analyses.image_path) shows the "top" wall of the 2D plan. Each extra
-- photo shows one other wall (left, right, or bottom = the wall behind the person who took the
-- main photo). Its furniture, doors and windows are placed along that wall of the plan.
-- One photo per wall; taking another photo of the same wall replaces it.

create table public.room_photos (
    id            uuid primary key default gen_random_uuid(),
    analysis_id   uuid not null references public.room_analyses (id) on delete cascade,
    wall          text not null check (wall in ('left', 'right', 'bottom')),
    -- Path inside the "furnismart-images" bucket: <user_id>/rooms/<uuid>.jpg
    image_path    text not null,
    image_width   integer not null check (image_width > 0),
    image_height  integer not null check (image_height > 0),
    -- [{class_name, bbox_x, bbox_y, bbox_width, bbox_height, confidence_score}, ...] in pixels
    detections    jsonb not null default '[]'::jsonb check (jsonb_typeof(detections) = 'array'),
    created_at    timestamptz not null default now(),
    unique (analysis_id, wall)
);

create index room_photos_analysis_idx on public.room_photos (analysis_id);

revoke all on public.room_photos from anon, authenticated, public;
grant select, insert, delete on public.room_photos to authenticated;

alter table public.room_photos enable row level security;

create policy "room_photos_select_own" on public.room_photos
    for select to authenticated using (public.owns_analysis(analysis_id));
create policy "room_photos_insert_own" on public.room_photos
    for insert to authenticated with check (
        public.owns_analysis(analysis_id)
        and split_part(image_path, '/', 1) = (select auth.uid())::text
    );
create policy "room_photos_delete_own" on public.room_photos
    for delete to authenticated using (public.owns_analysis(analysis_id));
