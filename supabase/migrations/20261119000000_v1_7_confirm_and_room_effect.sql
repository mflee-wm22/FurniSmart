-- =============================================================================
-- FurniSmart v1.7
--   * detected_furniture.alt_class_name / alt_confidence
--       the detector's runner-up class for the same box ("armchair, or sofa?")
--   * detected_furniture.confirmed
--       the user checked this item ("yes, it is a sofa"); unsure items are asked about
--   * compatibility_checks.room_effect
--       the room's colour harmony and number of main colours before / after the product
-- =============================================================================

alter table public.detected_furniture
    add column if not exists alt_class_name text
        check (alt_class_name is null or char_length(alt_class_name) between 1 and 40),
    add column if not exists alt_confidence numeric(4, 3)
        check (alt_confidence is null or alt_confidence between 0 and 1),
    add column if not exists confirmed boolean not null default false;

grant update (confirmed) on public.detected_furniture to authenticated;

alter table public.compatibility_checks
    add column if not exists room_effect jsonb
        check (room_effect is null or jsonb_typeof(room_effect) = 'object');

create or replace function public.save_room_analysis(p_payload jsonb)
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
        (user_id, title, image_path, image_width, image_height, is_empty_room, wall_colour, floor_colour)
    values (
        v_uid,
        coalesce(nullif(btrim(p_payload ->> 'title'), ''), 'My Room'),
        p_payload ->> 'image_path',
        (p_payload ->> 'image_width')::integer,
        (p_payload ->> 'image_height')::integer,
        coalesce((p_payload ->> 'is_empty_room')::boolean, false),
        nullif(p_payload -> 'wall_colour', 'null'::jsonb),
        nullif(p_payload -> 'floor_colour', 'null'::jsonb)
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
        (analysis_id, class_name, bbox_x, bbox_y, bbox_width, bbox_height, confidence_score,
         alt_class_name, alt_confidence)
    select v_id,
           f.item ->> 'class_name',
           (f.item ->> 'bbox_x')::real,
           (f.item ->> 'bbox_y')::real,
           (f.item ->> 'bbox_width')::real,
           (f.item ->> 'bbox_height')::real,
           (f.item ->> 'confidence_score')::numeric,
           nullif(f.item ->> 'alt_class_name', ''),
           (f.item ->> 'alt_confidence')::numeric
    from jsonb_array_elements(coalesce(p_payload -> 'detected_furniture', '[]'::jsonb))
         as f(item);

    return v_id;
end;
$$;
