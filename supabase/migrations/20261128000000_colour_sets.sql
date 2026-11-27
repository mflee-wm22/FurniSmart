-- v1.25: up to three named colour sets per room, kept with the room so they are there on every
-- phone the user signs in on. {"sets": [{id, name, style, colours, by_type, style_colours}, ...],
-- "active": "<id of the set in use>" | null}; the set in use is also written into the layout.
alter table public.room_analyses
    add column colour_sets jsonb not null default '{"sets": [], "active": null}'::jsonb
        check (jsonb_typeof(colour_sets) = 'object'
               and jsonb_typeof(coalesce(colour_sets -> 'sets', '[]'::jsonb)) = 'array'
               and jsonb_array_length(coalesce(colour_sets -> 'sets', '[]'::jsonb)) <= 3);

grant update (colour_sets) on public.room_analyses to authenticated;
