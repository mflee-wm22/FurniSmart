# FurniSmart

FurniSmart is an Android app that helps you furnish a room. Take one photo of
your room and the app:

- finds the furniture, doors and windows already in it, and the main colours of the wall and floor;
- suggests furniture colours that go with the room, and the right furniture sizes for the room;
- draws a 2D plan of the room that you can edit, can arrange the furniture for you, and shows the plan in 3D;
- checks whether a product from any shop matches the room, from a screenshot of the product;
- saves every room, and shares a PDF report of it.

The AI runs on an online server, so any normal Android phone can use the app.
It is available in English, Bahasa Melayu, 简体中文 and 繁體中文.
Final Year Project (Project II), Bachelor in Software Engineering (Honours), TAR UMT.

## Download and install

1. On an Android phone (Android 7.0 or newer), download `FurniSmart-v1.32.2.apk`
   from [Releases](https://github.com/mflee-wm22/FurniSmart/releases/latest).
2. Open the file. When Android asks, allow installing apps from this source, then tap Install.
3. Open FurniSmart and register with an email address or with Google.

The server runs on a free plan and sleeps when nobody uses it, so the first
analysis after a quiet period can take about a minute. After that it is fast.

## How to use

There are five tabs at the bottom of the screen: **Room**, **Ideas**, **Match**, **History** and **Me**.

1. **Room:** tap *Capture Room Photo via Camera* or *Upload Room Photo from Gallery*.
   Stand in a corner and get as much of the floor as you can.
2. Tap *Analyze Room*. The app shows the furniture it found and the main colours of
   the wall and floor. The room is saved to History by itself; tap the bookmark icon to rename it.
   If something was found wrong, fix it with *Fix furniture found*.
3. Tap *Get Recommendations*. On the **Ideas** tab, choose the room type, enter the room
   size (length and width in metres) and tap *Generate Recommendations*.
4. The Ideas tab has three parts at the top: *Style & colours* (colour advice),
   *Size & tips* (size advice) and *Layout* (the 2D plan). In *Layout*, drag a piece to
   move it, tap *Arrange for me* to let the app arrange the room, and tap *3D view* to see
   the plan in 3D.
5. **Match:** tap *Upload Product Image*, choose a photo of a product from any shop, then
   tap *Calculate Compatibility* to see how well its colour matches the room, and why.
6. Tap the *Share room report (PDF)* icon at the top of the Room or Ideas screen to share a report.
7. **History:** open a saved room again later, or delete it.
   **Me:** your name and photo, language, light or dark mode, password, log out, delete account.

A short tutorial also opens the first time the app starts (again from Me > How to use FurniSmart).

## Technologies used

| Part | Technology |
|------|------------|
| Mobile app | Flutter (Dart), Riverpod, go_router, three.js for the 3D view, the `pdf` package for reports |
| Server | Python, FastAPI, hosted on Render |
| AI | YOLO-World (finds furniture, doors and windows), K-Means from scikit-learn (main colours), MobileSAM (cuts out an item to recolour it), run with ONNX Runtime |
| Rules | Colour-wheel rules in HSV (colour advice and product match), interior-design rules (layout plan and checker) |
| Database and login | Supabase: login (email and Google), PostgreSQL with Row Level Security, photo storage |
| Testing and release | flutter test, pytest, GitHub Actions (tests on every push, the APK built on every version tag) |

## How it fits together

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
| Account | Login / Register on one screen, **Continue with Google** (Supabase OAuth in the browser, back to the app through `furnismart://login-callback`), **Forgot password** in three steps (email → 6-digit code from the email → new password, with a 60 s resend timer). Sign-up asks for a 6-digit code from the email (email confirmation is on), so a mistyped address cannot create an account. One email = one account: Google and email/password sign-in with the same address open the same account; a Google-only user can add a password with Forgot password. Clear messages: "this email is not registered" (with a Register button), "this email signs in with Google", or a wrong password; Forgot password refuses an unregistered email instead of waiting for a code that never comes (Postgres function `email_sign_in_methods`). "Welcome back, name!" / "Account created. Welcome, name!" after signing in (name = profile name, else Google name, else email). Me tab shows the sign-in methods (password set or not, Google linked or not) and lets a Google user set a password. Delete account talks to Supabase directly (about a second, with a progress dialog) |
| First-run tutorial | Four pages on the first launch (photo, ideas, match, save and share); again from Me > How to use FurniSmart |
| Server status | The free Render server sleeps after 15 idle minutes. The app wakes it on launch and after 10 minutes in the background; if it has not answered in 2.5 s a strip says "Starting the server", then "Server ready"; with no connection it offers Retry |
| Room analysis | 3-5 dominant colours, wall and floor colour, furniture detection (20 types) |
| Auto-save | Every analysed room is saved to History at once, named after its type and the date ("Living room · 19 Nov"); the bookmark button renames it. The app reopens the room the user was working on last time. A plan identical to one already saved (same pieces and doors to the centimetre, in any order) cannot be saved again for comparison |
| Messages and checks | Every message slides in at the top: green tick for success, red for errors (shown longer), blue for information; tap or swipe up to close. Errors say what really happened: no internet, the server is slow, the server is restarting, or a detail is not valid. Forms check as you type after the first try; new passwords show a weak / fair / strong meter. Deleting a saved plan or removing a wall photo asks first |
| Compare plans | Under the 2D plan: "Save this plan as Plan A" (up to 3 per room, column `room_analyses.saved_plans`, `PUT /v1/rooms/{id}/saved-plans`). Compare shows two plans (the current one or any saved one) side by side: picture, fit score, number of problems, free floor and pieces, the better value ticked, and each plan's problems in words. "Use this plan" makes a saved plan the room's plan again (not offered if the room size has changed since) |
| Room check | A photo that does not look like a room is refused ("take a photo that shows the walls and the floor"), for the main photo and the extra wall photos: some wall/floor seen (model surface score >= 0.15) or furniture >= 0.3 or a door/window >= 0.5. Measured with `eval/room_check_eval.py`: 100% of 363 room photos accepted, 86% of 80 non-room photos refused. An extra wall photo whose wall colour is far from the main photo's (delta E > 25, not measured) asks "Is this the same room?". Each extra wall shows the names of what was found |
| Other walls (optional) | One photo is enough. On the Room screen the user may add one photo each of the left wall, the right wall and the wall behind them (`PUT /v1/rooms/{id}/photos/{wall}`, table `room_photos`). Their furniture, doors and windows are turned onto that wall of the 2D plan (`add_wall_view`); a piece of the same type within 1 m of one already on the plan is the same piece seen twice and is not drawn again. A side photo measures the room's width directly instead of guessing 85 % of the length (`refine_room_size`). Adding or removing a photo updates the plan and keeps the user's edits |
| Photo guide and check | Before the camera opens: four tips (stand in a corner, phone sideways, include the floor, lights on). After picking, the phone checks the photo (too dark, too bright, blurry, portrait) and offers Retake. Thresholds measured on 200 test photos and the owner's phone photos: no false warnings on 46 real photos |
| Lighting correction | Colours are measured on a white-balanced copy of the photo (`app/ai/lighting.py`). Auto: the brightest near-neutral pixels (ceiling, white walls) give the light's tint; corrected only when the tint is clear, 80% strength. Or the user taps something white for an exact correction. Measured (`eval/lighting_eval.py`, 70 photos not used to choose the settings): under a yellow bulb the palette error fell from ΔE 17.0 to 9.4 and the wall colour error from 19.6 to 12.1; cool daylight 11.5 to 8.3 |
| Recommendations | Colour harmony, size suggestions, arrangement tips. Room size optional (estimated from the photo) |
| 2D layout plan | Top-down plan: furniture already in the room + suggested new pieces, drawn as floor-plan symbols (sofa back and arms, bed pillows, wardrobe doors and rail, desk screen...). Each piece's back faces its wall; a chair faces its desk, a sofa faces the TV. 1 m grid, room size on the edges, and the selected piece's size and distance to the nearest wall |
| Arrange for me | Places every piece by interior-design rules (see "Layout rules" below) and explains each choice; can be undone |
| Layout editor | Drag, rotate, resize (real size in cm), add, remove, flip left/right, undo. Live fit score and checklist (overlaps, walkways, TV distance, coffee table reach, door swing, windows, ...). Saved automatically |
| Doors and windows | Detected in the photo and drawn on the plan (with the door's swing area); added, moved, resized or removed by hand. Nothing is drawn if there are none |
| Empty-room switch | "The room is empty" at upload skips furniture detection; "This room is empty" in Fix detections clears false detections at once |
| Room type | Living room, bedroom, study, dining room, kitchen: guessed from the furniture (shown as "Auto · type"), overruled with one tap. Advice and starter suggestions follow it, so a bedroom is not given living-room tips |
| Fix detections | Change a wrong type, remove a wrong box, or draw a box around a missed item; recommendations can then be updated |
| Please check | Items the app is unsure about (confidence under 0.45, or its second choice nearly as likely) are marked "?" and asked about one at a time with a close-up: yes / the second choice ("No, change to sofa") / something else / not furniture. Measured: catches about half of the wrong detections for 1.3 questions per photo |
| Photo zoom | Tap a photo to pinch-zoom it; boxes can be hidden |
| Style presets | MUJI, Nordic, Modern, Industrial, Cream: match score + a colour for each furniture piece |
| Colour preview | Repaints one **or several** detected items, each in its own colour, in one picture (the TV stand red and the bed white; a dot on each item shows its new colour; "Original colour" per item and "Reset all"). Repaints a detected item (e.g. the sofa) in a chosen colour on the user's own photo: a recommended colour, a common furniture colour or any custom colour. The item's average colour becomes exactly the chosen one (CIE Lab), its light and shadow are kept, items in front of it keep their colour, and a before/after slider compares the two |
| Product match ("Match" tab) | The product is first **cut out** (`app/ai/product_cutout.py`): its box comes from the plain background or the furniture detector, then MobileSAM finds its outline, so a showroom's walls and floor are not measured as the product (falls back to the old background removal / centre crop). Product screenshot vs the palette of the room being worked on **or any room saved in History** → score, a verdict in words (matches / acceptable / may clash), the colours compared and **why** (close to your wall, a neutral that goes with anything, same colour family, opposite on the colour wheel, or a clash). Wall and floor count most, a neutral room accepts any colour, wood counts as a neutral. **Your room with it:** the room's colour harmony and number of main colours before and after, with the 60-30-10 rule (about 3 main colours). A product with **several colours** (two-tone, striped) gets up to three: each is scored against the room and the overall score is averaged by how much of the product each covers; shading on one fabric is merged, not counted as a second colour. Product, room and History photos open full screen with pinch-to-zoom. Every result is stored with its room (so it is in History as soon as the room is); an unsaved room offers "Save room to History" because drafts are deleted after 24 h; a result can be deleted |
| Colours on the plan | New pieces are drawn in the best colour recommended for the room; any piece can take another recommended colour (saved with the plan) |
| Plan follows corrections | Adding, removing or relabelling a detection, or changing the room type, updates the plan by itself and keeps everything the user arranged (`keep_edits`): new pieces go to the nearest free spot, surplus pieces are removed, a suggestion is dropped once the real piece exists |
| Measure the room | One piece with a real width the user types sets the photo's scale, so the room size is measured instead of guessed |
| PDF room report | One tap (PDF icon on the Room Analysis and Recommendations screens) makes an A4 report on the phone: the photo with the detected furniture boxed, wall/floor/main colours, the colour advice with harmony scores, room size and floor use, size suggestions, the 2D plan with its fit score and checklist, arrangement tips, and every product checked against the room, and the photos of the other walls if any. It opens the share sheet (save to Files, WhatsApp, e-mail, print). Built in the app with the `pdf` package; Noto Sans (and Noto Sans TC/SC for Chinese) is downloaded once from Google Fonts and kept on the phone |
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
│  │  │  ├─ recolour.py           Furniture colour preview (cut-out + CIE Lab recolour)
│  │  │  ├─ segmenter.py          MobileSAM cut-out of one item, prompted with its box
│  │  │  ├─ scene_rules.py        Fixes labels the detector mixes up, from what is around them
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
│  ├─ features/                   auth, analysis (+ detection editor), recommendations, compatibility, history, settings, report (PDF)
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
5. Authentication settings (Dashboard > Authentication):
   - URL Configuration > Redirect URLs: add `furnismart://login-callback`.
   - Emails > SMTP Settings: a custom SMTP server (for example Gmail with an app password). The built-in sender only mails the project's team and cannot use custom templates.
   - Emails > Templates: paste `supabase/templates/recovery.html` into "Reset password" (and `confirmation.html` into "Confirm signup"). They show the 6-digit code `{{ .Token }}` that the app asks for. Email OTP length: 6.
   - Sign In / Providers > Google: turn on and paste the Client ID and Client secret of a Google Cloud OAuth client of type "Web application" whose authorised redirect URI is `https://<project-ref>.supabase.co/auth/v1/callback`.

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
Needs Flutter 3.50.1 (stable); the Android build uses Gradle 9.5.0.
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
| Colour preview cut-out | MobileSAM (Segment Anything, mobile version, MIT licence; re-exported to ONNX at 512 px to fit the 512 MB server), prompted with the detection box; GrabCut as fallback. Recoloured in CIE Lab | Pre-trained, not trained by us |
| Colour harmony, compatibility score, style match | HSV colour-theory rules (colour wheel, neutrals, 60-30-10) | No |
| Scene rules, "please check" | Rules on the detections (a TV stand with no TV is a cabinet, a small cabinet by the bed is a bedside table); the detector's own second choice | No |
| Room size estimate, arrangement tips, 2D plan | Rules (standard furniture sizes, a door as a 0.9 m scale reference) | No |
| Layout checker and "Arrange for me" | Interior-design rules, deterministic and explainable | No |

Only detection and K-Means are machine learning. Everything that decides *where furniture goes* is a rule with a stated reason.

## Detection pipeline

1. YOLO-World runs with four groups of prompts (`furniture_classes.py`): **furniture**, **openings** (door, window), **surfaces** (wall, floor, ceiling) and **ignored** (radiator, air conditioner, ceiling fan, picture frame, light fixture).
2. Confidence bars: furniture 0.25, doors and windows 0.30, surfaces 0.20 (used only to veto).
3. Ignored objects are discarded, so they cannot steal a furniture label.
4. **Surface veto:** a furniture box with IoU of at least 0.6 against a floor, wall or ceiling box is that surface (this is what stopped an empty room's floor being reported as a "bed").
5. The user can still correct anything (Fix detections), or say the room is empty.
6. Some classes have their own bar (`CLASS_MIN_CONFIDENCE`: tv 0.40, door and window 0.30, bookshelf 0.20), chosen from the accuracy test below.
7. **Scene rules** (`scene_rules.py`): a TV stand with no TV above it is a cabinet; a small cabinet right beside a bed is a bedside table. Kept because they helped on photos not used to write them.
8. Every box also carries the detector's **second choice** (the most likely other furniture type). Unsure items are asked about ("Please check").

## Room type

`room_type.py` gives every piece of furniture evidence for a room type (bed 5 points for a bedroom, sofa 3 and TV 2 for a living room, desk 3 for a study, fridge 4 for a kitchen, ...); the highest total wins, and with under 2 points the answer is "other" and the user is asked. A screen next to a desk, or several screens, counts as a computer monitor (the detector's "tv" is also what a monitor looks like). The guess is recomputed every time the room is read, so fixing a detection fixes the guess; the user's choice is stored in `room_analyses.room_type` and always wins.

## Accuracy (measured)

`backend/eval/evaluate.py` scores the real detector, exactly as the app ships it, on three test sets whose answers come from people, not from the model. Full tables: [backend/eval/REPORT.md](backend/eval/REPORT.md).

| Set | Photos | What people labelled |
|-----|--------|----------------------|
| COCO val2017 | 57 | boxes for 7 classes, captions that say the room type |
| Open Images V7 validation + test | 300 homes (restaurants and offices filtered out) | boxes for 18 classes incl. desk, cabinet/wardrobe, bedside table, lamp, curtain, door, window; which objects are and are not in each photo |
| The owner's own photos | 6 (3 furnished, 3 empty) | which objects are in each photo, room type (labelled by hand) |

`python eval/evaluate.py prepare`, `prepare-oi`, then `run`. Photos are downloaded again, not committed; the owner's photos stay private.

Results as shipped (v1.12):

- **COCO:** precision 79%, recall 72%, F1 0.75. Room type right for 42/57 = 74%.
- **Open Images (harder, more classes):** precision 70%, recall 50%, F1 0.59 (v1.7: 0.57). Reliable: bed 0.88, refrigerator 0.87, chair 0.82, coffee table 0.79. Weak: cabinet/wardrobe 0.38, desk 0.37, bedside table 0.47, window 0.52, door 0.38 (mostly *missed*, rarely wrong: desk precision 84%), lamp precision only 11%.
- **Owner's photos:** 14 of 20 objects found, 1 wrong (the low platform bed is called a sofa).
- **Confidence matters:** detections under 0.45 are right only about half the time, over 0.60 85% of the time. Hence "Please check": it asks about 49% of the wrong detections and 29% of the right ones (1.3 questions per photo).

What changed because of the measurements: tv bar 0.40; bookshelf bar 0.20 (F1 0.12 to 0.23); two scene rules (bedside table F1 0.37 to 0.41, cabinet 0.34 to 0.36); "Please check" for unsure items. v1.12: extra prompts "nightstand", "end table" (bedside table 0.41 to 0.47) and "chest of drawers", "sideboard", "cupboard" (cabinet 0.36 to 0.38); window bar 0.15 (on the unseen test photos window F1 0.32 to 0.51, same precision).

Tried and rejected, with numbers:
- Tuning every class's bar: better on the tuning photos but **worse** on the unseen test photos (F1 0.57 to 0.56), so only bookshelf was kept.
- "A wide armchair is a sofa" (26 of 35 missed sofas were called armchairs): sofas are seen at an angle, so box shape does not separate them (F1 +0.002 on unseen photos).
- "A cabinet with a chair at it is a desk": lowered F1 on the tuning photos.
- v1.12 prompts "couch", "computer desk", "writing desk", "bookcase", "glass window", "wooden door": no gain (desk, window unchanged; chair and bookshelf slightly worse), removed. Door bar 0.10 and potted plant 0.55: worse on unseen photos.
- Prompts for built-in wardrobes ("built-in wardrobe", "closet", "sliding door wardrobe"): a wood-panelled living-room wall became a "wardrobe" at 85% (room type flipped to bedroom). Built-in pieces are added by hand (Fix detections → Add missed item).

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
- Colour preview cuts out the item with MobileSAM at 512 px (under a second on a PC, a few seconds on the free server; a second colour on the same item is instant because the cut-out is cached). If the server is short of memory or the model is unsure it falls back to GrabCut, which can miss parts that look like the wall. Patterned or multi-coloured fabric becomes one colour with its shading kept.
- The layout checker is guidance, not a building code. Thresholds are in `LayoutRules`.
- Detection is not perfect: doors and windows are found inconsistently, and a low-resolution bed can be called a sofa. That is why every detection, door and window can be corrected by hand. See "Accuracy (measured)" for the numbers.
- Where a door or window sits on a side wall is a guess from where it appears in the photo (a photo mostly shows one wall); drag it to the right wall in the editor.
- The estimated room size is only a starting point; entering the real size gives better results.
- Everything the user edits (layout, style, corrected detections) is stored with the analysis. Regenerating recommendations replaces the layout (the app asks first) and recommendations are marked "out of date" after detections change.
- Colour preview images are generated on demand and not stored.
- Records saved before v1.1 keep their original English advice text.
- YOLO-World (Ultralytics) is AGPL-3.0. Fine for this academic project; commercial use needs an Ultralytics licence.
