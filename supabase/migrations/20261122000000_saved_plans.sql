-- v1.14: up to three saved 2D plans per room, to compare arrangements side by side.
-- [{name, layout, saved_at}, ...]; layout has the same shape as room_analyses.layout.
alter table public.room_analyses
    add column saved_plans jsonb not null default '[]'::jsonb
        check (jsonb_typeof(saved_plans) = 'array' and jsonb_array_length(saved_plans) <= 3);

grant update (saved_plans) on public.room_analyses to authenticated;
