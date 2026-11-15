-- v1.4: the kind of room (bedroom, living room, ...).
-- null means "not chosen": the API guesses it from the furniture every time it is read, so
-- correcting the detections also corrects the guess. A value means the user chose it.

alter table public.room_analyses
    add column room_type text
        check (room_type is null
               or room_type in ('living_room', 'bedroom', 'study', 'dining_room', 'kitchen', 'other'));

grant update (room_type) on public.room_analyses to authenticated;
