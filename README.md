# FurniSmart

AI room colour analysis and furniture recommendation app (BMCS3403 FYP, RSW3).

- **Flutter app** (`lib/`): UI only, no AI on the phone. English, Bahasa Melayu, 简体中文, 繁體中文.
- **FastAPI backend** (`backend/`): K-Means, YOLO-World, HSV rules, style presets, colour preview; hosted on Render.
- **Supabase** (`supabase/`): Auth, PostgreSQL with Row Level Security, Storage.

```
Flutter app ──(Supabase Auth login)──► Supabase Auth  ──► JWT
     │
     └──(HTTPS + Bearer JWT)──► FastAPI on Render ──(same JWT, RLS applies)──► Supabase DB + Storage
```

The backend never uses a service-role key. It forwards the user's own JWT to
Supabase, so the database itself blocks any access to another user's data.

## Features

| Feature | What it does |
|---------|--------------|
| Room analysis | 3-5 dominant colours, wall and floor colour, furniture detection (20 types) |
| Recommendations | Colour harmony, size suggestions, arrangement tips. Room size optional (estimated from the photo) |
| 2D layout plan | Top-down plan: furniture already in the room + suggested new pieces |
| Arrange for me | Places every piece by interior-design rules (see "Layout rules" below) and explains each choice; can be undone |
| Layout editor | Drag, rotate, resize (real size in cm), add, remove, flip left/right, undo. Live fit score and checklist (overlaps, walkways, TV distance, coffee table reach, door swing, windows, ...). Saved automatically |
| Doors and windows | Detected in the photo and drawn on the plan (with the door's swing area); added, moved, resized or removed by hand. Nothing is drawn if there are none |
| Empty-room switch | "The room is empty" at upload skips furniture detection; "This room is empty" in Fix detections clears false detections at once |
| Room type | Living room, bedroom, study, dining room, kitchen: guessed from the furniture (shown as "Auto · type"), overruled with one tap. Advice and starter suggestions follow it, so a bedroom is not given living-room tips |
| Fix detections | Change a wrong type, remove a wrong box, or draw a box around a missed item; recommendations can then be updated |
| Photo zoom | Tap a photo to pinch-zoom it; boxes can be hidden |
| Style presets | MUJI, Nordic, Modern, Industrial, Cream: match score + a colour for each furniture piece |
| Colour preview | Repaints a detected item (e.g. the sofa) in a chosen colour on the user's own photo |
| Compatibility check | Product screenshot vs the palette of the room being worked on **or any room saved in History** → score, a verdict in words (matches / acceptable / may clash) and the colours compared. A product with **several colours** (two-tone, striped) gets up to three: each is scored against the room and the overall score is averaged by how much of the product each covers; shading on one fabric is merged, not counted as a second colour. Product, room and History photos open full screen with pinch-to-zoom. Every result is stored with its room (so it is in History as soon as the room is); an unsaved room offers "Save room to History" because drafts are deleted after 24 h; a result can be deleted |
| Colours on the plan | New pieces are drawn in the best colour recommended for the room; any piece can take another recommended colour (saved with the plan) |
| Plan follows corrections | Adding, removing or relabelling a detection, or changing the room type, updates the plan by itself and keeps everything the user arranged (`keep_edits`): new pieces go to the nearest free spot, surplus pieces are removed, a suggestion is dropped once the real piece exists |
| Measure the room | One piece with a real width the user types sets the photo's scale, so the room size is measured instead of guessed |
| History | Save, reopen, delete analyses |
| Me | Name, avatar, language, theme, change password, delete account |

## Project structure

```
FurniSmart/
├─ .env / .env.example            Flutter public config (Supabase URL, publishable key, API URL)
├─ l10n.yaml                      Translation code generation settings
├─ render.yaml                    Render Blueprint for the backend
├─ .github/workflows/
│  ├─ ci.yml                      Lint + tests on every push
│  └─ release-apk.yml             Push a v* tag → APK on GitHub Releases
├─ supabase/
│  ├─ config.toml
│  └─ migrations/                 Schema, RLS, save RPCs, buckets (applied in file-name order)
├─ backend/
│  ├─ .env / .env.example         Backend config
│  ├─ requirements.txt            Runtime deps (no PyTorch; the model runs on onnxruntime)
│  ├─ models/yolo_world_furniture.onnx   Created once by scripts/export_yolo_world_onnx.py
│  ├─ scripts/                    Model export scripts (run on your PC, not on Render)
│  ├─ app/
│  │  ├─ main.py                  App, startup, /health
│  │  ├─ schemas.py               API contract (mirrors lib/data/models)
│  │  ├─ deps.py                  Shared FastAPI dependencies
│  │  ├─ core/                    config.py, security.py (JWT), errors.py (error codes)
│  │  ├─ ai/                      Pure algorithms, no web/DB code
│  │  │  ├─ colour_extraction.py  Algorithm 1  K-Means (FR2) + wall/floor colours
│  │  │  ├─ furniture_classes.py  Detectable classes + real-world sizes (single list)
│  │  │  ├─ furniture_detection.py Algorithm 2 YOLO-World + NMS (FR4)
│  │  │  ├─ colour_harmony.py     Algorithm 3  HSV rules (FR3)
│  │  │  ├─ compatibility.py      Algorithm 4  score + clash (FR7)
│  │  │  ├─ space_planning.py     Size (FR6), arrangement (FR5), size estimate, 2D layout
│  │  │  ├─ styles.py             Style presets and colour picks
│  │  │  ├─ recolour.py           Furniture colour preview (GrabCut + HSV)
│  │  │  └─ image_utils.py        Decode/validate JPG/PNG, strip EXIF
│  │  ├─ db/                      supabase_rest.py (HTTP), repository.py (all queries)
│  │  ├─ services/                Business logic per module
│  │  └─ routers/                 rooms.py, edits.py, compatibility.py, history.py, profile.py
│  │     (services/editing_service.py validates layout, style and detection edits)
├─ tool/make_logo.py              Draws the app icon (assets/logo/); then `dart run flutter_launcher_icons`
├─ assets/logo/                   app_icon.png, app_icon_foreground.png, logo.png
│  └─ tests/                      Unit tests for every algorithm
├─ lib/
│  ├─ main.dart                   Loads .env + settings, initialises Supabase, runs app
│  ├─ app/                        app.dart, router.dart (auth redirect), routes.dart, main_shell.dart
│  ├─ core/                       config, network, settings (language/theme), storage, theme, utils
│  ├─ data/                       models/ (JSON), repositories/ (auth + backend)
│  ├─ l10n/                       app_en/ms/zh/zh_Hant.arb, message_text.dart (codes → text)
│  ├─ features/                   auth, analysis (+ detection editor), recommendations, compatibility, history, settings
│  │  └─ recommendations/layout/  layout_checker.dart (judges a plan), layout_planner.dart (Arrange for me),
│  │                              layout_editor.dart (drag UI), geometry.dart (walls, doors), piece_catalog.dart, ...
│  └─ shared/widgets/             palette, detection overlay, banners, save button
└─ test/                          Validator, translation and JSON contract tests
```

### Where to change things

| I want to…                                   | Edit                                                    |
|----------------------------------------------|---------------------------------------------------------|
| Tune the clash threshold / detection confidence | `backend/.env` (or Render env vars), no code change  |
| Change an algorithm                          | `backend/app/ai/<algorithm>.py` + its test               |
| Add an API field                             | `backend/app/schemas.py` + `lib/data/models/*.dart`      |
| Change the database                          | New file in `supabase/migrations/`, then `supabase db push` |
| Change any text the user sees                | `lib/l10n/app_*.arb` (all 4 files), then `flutter gen-l10n` |
| Add a new advice message                     | Code in `backend/app/ai/space_planning.py`, text in `lib/l10n/message_text.dart` + `.arb` |
| Add or change a style preset                 | `backend/app/ai/styles.py` + `styleXxx` keys in `.arb`   |
| Add a furniture type                         | `backend/app/ai/furniture_classes.py`, re-export the model, add a `furnXxx` key |
| Change how "Arrange for me" places pieces    | `layout/layout_planner.dart` (one handler per furniture type), its texts in `layout_note_text.dart` + `noteXxx` keys in `.arb`, test in `test/layout_planner_test.dart` |
| Detect another object, or stop a false positive | `backend/app/ai/furniture_classes.py` (furniture / openings / surfaces / ignored prompt lists), re-export the model |
| Change the app icon                          | `tool/make_logo.py`, then `dart run flutter_launcher_icons` |
| Change a layout rule (e.g. TV distance)      | `LayoutRules` in `layout/layout_checker.dart`, its text in `layout_check_text.dart` + `chkXxx` keys in `.arb`, test in `test/layout_checker_test.dart` |
| Change a furniture size                      | `backend/app/ai/furniture_classes.py` **and** `layout/piece_catalog.dart` (a test fails if they differ) |
| Add a screen                                 | `lib/features/<name>/`, path in `lib/app/routes.dart`   |

## API

All endpoints except `/health` need `Authorization: Bearer <Supabase access token>`.

| Method | Path                                   | Purpose                                   |
|--------|----------------------------------------|-------------------------------------------|
| GET    | `/health`                              | Health check / wake up free instance      |
| POST   | `/v1/rooms/analyze`                    | Room photo → colours, wall/floor, furniture, doors, windows (draft). Optional form field `empty_room=true` |
| POST   | `/v1/rooms/{id}/recommendations`       | Optional room size → colours, sizes, tips, 2D layout. Optional `keep_edits` (keep the user's layout, only add/remove pieces) and `reference_furniture_id` + `reference_width_m` (measure the room from one piece) |
| POST   | `/v1/rooms/{id}/recolour`              | Repaint one detected item (returns JPEG)  |
| GET    | `/v1/rooms/{id}/styles`                | Style match scores + wall/floor colours   |
| GET    | `/v1/rooms/{id}/styles/{style}`        | Colour per furniture for one style        |
| PUT    | `/v1/rooms/{id}/layout`                | Save the layout (pieces, doors, windows; validated). Returns it with floor usage recomputed from the pieces' sizes |
| PUT    | `/v1/rooms/{id}/style`                 | Remember the chosen style (null clears)   |
| PUT    | `/v1/rooms/{id}/room-type`             | The user's room type (null = back to the automatic guess) |
| POST   | `/v1/rooms/{id}/furniture`             | Add a missed item (box drawn by the user) |
| PATCH / DELETE | `/v1/rooms/{id}/furniture/{fid}` | Change the type of / remove a detection   |
| DELETE | `/v1/rooms/{id}/furniture`             | "Room is empty": remove all furniture (doors and windows stay) |
| POST   | `/v1/compatibility`                    | Product photo vs a room's palette → score (stored with that room) |
| DELETE | `/v1/compatibility/{id}`               | Delete one check and its product photo    |
| POST   | `/v1/history/{id}/save`                | Keep the analysis in History              |
| GET    | `/v1/history?limit=&offset=`           | Saved analyses, newest first              |
| GET    | `/v1/history/{id}`                     | Full detail of one analysis               |
| DELETE | `/v1/history/{id}`                     | Delete analysis, children and images      |
| GET / PATCH | `/v1/profile`                     | Display name + avatar URL                 |
| POST   | `/v1/profile/avatar`                   | Upload avatar (stored as 256×256 JPEG)    |
| DELETE | `/v1/profile/account`                  | Delete account, all data and images       |

Advice is returned as `{"code": "...", "params": {...}}`, never as a sentence, so the app can show it in any language.
Unsaved drafts are deleted automatically after 24 hours.

## Setup (first time)

### 1. Supabase
1. Create a project at https://supabase.com/dashboard.
2. In a terminal at the project root:
   ```
   supabase login
   supabase link --project-ref <your-project-ref>
   supabase db push
   ```
3. Dashboard > Project Settings > API Keys: copy the **publishable** key. Data API: copy the project URL.
4. Put both into `.env` and `backend/.env`.

### 2. Detection model (once; the file is already committed)
```
cd backend
python -m venv .venv-export
.venv-export\Scripts\activate
pip install ultralytics onnx
python scripts/export_yolo_world_onnx.py
deactivate
```
Only needed again if you change the class list in `app/ai/furniture_classes.py`.

### 3. Run the backend locally
```
cd backend
python -m venv .venv
.venv\Scripts\activate
pip install -r requirements-dev.txt
pytest
uvicorn app.main:app --reload --host 0.0.0.0 --port 8000
```
Docs at http://localhost:8000/docs

### 4. Run the app
```
flutter pub get
flutter run
```
`API_BASE_URL` in `.env`: `http://10.0.2.2:8000` for the Android emulator, your PC's LAN IP for a real phone, or the Render URL.

### 5. Deploy
- Backend: Render Dashboard > New > Blueprint > select the GitHub repo. It redeploys on every push that changes `backend/`.
- APK: bump `version:` in `pubspec.yaml` and `lib/app/app_info.dart`, then
  `git tag -a v1.2.0 -m "FurniSmart v1.2.0" && git push origin v1.2.0`. The APK appears on GitHub Releases.

## What is AI and what is rules

| Part | Technique | Trained? |
|------|-----------|----------|
| Dominant colours, wall/floor colour, product colour | K-Means clustering (scikit-learn) | No (fitted per photo) |
| Furniture, door and window detection | YOLO-World v2 (open-vocabulary object detector, pre-trained) | Pre-trained, not trained by us |
| Colour preview cut-out | GrabCut (classic computer vision, OpenCV) | No |
| Colour harmony, compatibility score, style match | HSV colour-theory rules | No |
| Room size estimate, arrangement tips, 2D plan | Rules (standard furniture sizes, a door as a 0.9 m scale reference) | No |
| Layout checker and "Arrange for me" | Interior-design rules, deterministic and explainable | No |

Only detection and K-Means are machine learning. Everything that decides *where furniture goes* is a rule with a stated reason.

## Detection pipeline

1. YOLO-World runs with four groups of prompts (`furniture_classes.py`): **furniture**, **openings** (door, window), **surfaces** (wall, floor, ceiling) and **ignored** (radiator, air conditioner, ceiling fan, picture frame, light fixture).
2. Confidence bars: furniture 0.25, doors and windows 0.30, surfaces 0.20 (used only to veto).
3. Ignored objects are discarded, so they cannot steal a furniture label.
4. **Surface veto:** a furniture box with IoU of at least 0.6 against a floor, wall or ceiling box is that surface (this is what stopped an empty room's floor being reported as a "bed").
5. The user can still correct anything (Fix detections), or say the room is empty.
6. A few classes have a stricter bar (`CLASS_MIN_CONFIDENCE`: tv 0.40), chosen from the accuracy test below.

## Room type

`room_type.py` gives every piece of furniture evidence for a room type (bed 5 points for a bedroom, sofa 3 and TV 2 for a living room, desk 3 for a study, fridge 4 for a kitchen, ...); the highest total wins, and with under 2 points the answer is "other" and the user is asked. A screen next to a desk, or several screens, counts as a computer monitor (the detector's "tv" is also what a monitor looks like). The guess is recomputed every time the room is read, so fixing a detection fixes the guess; the user's choice is stored in `room_analyses.room_type` and always wins.

## Accuracy (measured)

`backend/eval/evaluate.py` builds a test set from COCO val2017 (people drew the boxes and wrote the captions, so the answers do not come from the model), runs the real detector and writes [backend/eval/REPORT.md](backend/eval/REPORT.md). `python eval/evaluate.py prepare` then `python eval/evaluate.py run`.

On 57 photos (155 real objects of 7 classes COCO labels), as shipped: **precision 79%, recall 72%, F1 0.75**. Best classes: bed (F1 0.86), chair (0.79), tv (0.79). Weakest: sofa (0.62), dining table (0.64). Room type was right for 72% of the photos (bedroom 11/14, living room 14/14, study 9/13, kitchen 5/14); a kitchen is often "not sure" because the catalogue has no stove or sink.

Fixes made from this test: the TV bar was raised (precision 59% to 76% for TV), and screens on a desk stopped counting as a living room (room type 60% to 72%; this second fix was designed after seeing the same photos, so the true figure on new photos may be a little lower).

Tried and rejected: adding prompts for built-in wardrobes ("built-in wardrobe", "closet", "sliding door wardrobe"). On the project's own photos the wood-panelled wall of a living room became a "wardrobe" at 85% confidence (so the room type flipped to bedroom) and some doors were taken as wardrobes. Text prompts cannot tell a built-in wardrobe from a wall panel, so the model was left as it was and the app tells the user to add such pieces by hand (Fix detections → Add missed item).

What it cannot measure: COCO has no label for wardrobe, desk, lamp, cabinet, door or window, and it has no empty rooms, so those were checked by hand on real photos only.

## Layout rules

`layout_checker.dart` judges any plan (score 100 minus 30 per error, 8 per warning). `layout_planner.dart` builds one:

| Rule | Value |
|------|-------|
| Nothing inside a door's swing (a square as wide as the door) | error if blocked |
| Tall pieces (wardrobe, bookshelf, cabinet, fridge) not within 30 cm in front of a window | warning |
| Sofa on the longest wall without a door; TV stand opposite it, centred | TV distance 1.8-3.5 m |
| Coffee table in front of the sofa | gap 25-80 cm, planned at 40 cm |
| Bed head on a wall without a door, then without a window; walking room at the foot | at least 60 cm |
| Wardrobe, shelf, cabinet in a corner, against a wall, not in front of a window | |
| Desk against a wall, preferably beside a window, with space kept for its chair | |
| Dining table where the clearance to walls and pieces is largest (target 90 cm); chairs touching it | |
| Gap between two big pieces that people pass through | at least 45 cm |
| Whole room walkable (a person is 50 cm wide); cut-off area | under 1 m² |
| Floor used | warn above 60% |

A piece that does not fit anywhere is reported, never piled on top of another. The planner is tested on 250 random rooms for four invariants: nothing overlaps, nothing blocks a door, nothing leaves the room, no piece is lost.

## Notes and limitations

- The free Render instance sleeps after 15 minutes idle; the first request after that takes 30-60 s. The app calls `/health` at start-up to wake it early.
- Occupied floor area uses standard footprints per furniture type, because a single photo has no depth (RSW3 Objective 4). Without a typed room size, the size is estimated from furniture of known width and labelled "estimated" in the app.
- The 2D layout is approximate. Pieces already in the room keep the arrangement of the photo: left/right from where the piece is across the picture, front/back from where it touches the floor (the lower in the photo, the nearer the camera; a piece within 40 cm of a wall is put against it). Only the added suggestions follow interior rules. "Arrange for me" re-plans every piece. A piece in the photo, or added by hand, is never dropped from the plan: if there is no free spot it stays where the photo puts it and the checker flags the overlap.
- Colour preview cuts out the item with GrabCut; on busy backgrounds the edge can be rough.
- The layout checker is guidance, not a building code. Thresholds are in `LayoutRules`.
- Detection is not perfect: doors and windows are found inconsistently, and a low-resolution bed can be called a sofa. That is why every detection, door and window can be corrected by hand. See "Accuracy (measured)" for the numbers.
- Where a door or window sits on a side wall is a guess from where it appears in the photo (a photo mostly shows one wall); drag it to the right wall in the editor.
- The estimated room size is only a starting point; entering the real size gives better results.
- Everything the user edits (layout, style, corrected detections) is stored with the analysis. Regenerating recommendations replaces the layout (the app asks first) and recommendations are marked "out of date" after detections change.
- Colour preview images are generated on demand and not stored.
- Records saved before v1.1 keep their original English advice text.
- YOLO-World (Ultralytics) is AGPL-3.0. Fine for this academic project; commercial use needs an Ultralytics licence.
