-- =============================================================================
-- FurniSmart v1.2: editable results
--   * selected_style        the style the user picked (kept with the analysis)
--   * layout_edited         the 2D layout was changed by the user
--   * recommendations_stale detections changed after the recommendations were made
--   * detected_furniture    users can relabel, delete and add items
-- =============================================================================

alter table public.room_analyses
    add column selected_style text
        check (selected_style is null
               or selected_style in ('muji', 'nordic', 'modern', 'industrial', 'cream')),
    add column layout_edited boolean not null default false,
    add column recommendations_stale boolean not null default false;

grant update (selected_style, layout_edited, recommendations_stale, is_empty_room)
    on public.room_analyses to authenticated;

alter table public.detected_furniture
    add column user_added boolean not null default false,
    add constraint detected_furniture_class_name_len check (char_length(class_name) between 1 and 40);

grant update (class_name) on public.detected_furniture to authenticated;

create policy "detected_furniture_update_own" on public.detected_furniture
    for update to authenticated
    using (public.owns_analysis(analysis_id))
    with check (public.owns_analysis(analysis_id));

-- Regenerating recommendations replaces the layout, so it is no longer "edited"
-- and the recommendations are fresh again.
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
    set room_length_m         = (p_payload ->> 'room_length_m')::numeric,
        room_width_m          = (p_payload ->> 'room_width_m')::numeric,
        dimensions_estimated  = coalesce((p_payload ->> 'dimensions_estimated')::boolean, false),
        occupied_area_m2      = (v_summary ->> 'occupied_area_m2')::numeric,
        occupancy_pct         = (v_summary ->> 'occupancy_pct')::numeric,
        high_occupancy        = (v_summary ->> 'high_occupancy')::boolean,
        layout                = p_payload -> 'layout',
        layout_edited         = false,
        recommendations_stale = false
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
