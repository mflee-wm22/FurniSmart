-- A product can have several colours (a striped sofa, a two-tone wardrobe).
-- Each entry: {hex_code, proportion_pct, score_pct, matched_room_hex}.
-- Null on older checks: the app falls back to the single product_hex column.
alter table public.compatibility_checks
    add column if not exists product_colours jsonb;
