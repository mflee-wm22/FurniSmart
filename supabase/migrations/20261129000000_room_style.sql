-- =============================================================================
-- FurniSmart v1.29: "Colours for your room" style
--   The colour-harmony advice for the room can be chosen like a style (key 'room'),
--   so selected_style may now also be 'room'.
-- =============================================================================

alter table public.room_analyses
    drop constraint if exists room_analyses_selected_style_check;

alter table public.room_analyses
    add constraint room_analyses_selected_style_check
        check (selected_style is null
               or selected_style in ('room', 'muji', 'nordic', 'modern', 'industrial', 'cream'));
