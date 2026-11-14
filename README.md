# FurniSmart

AI room colour analysis and furniture recommendation app (BMCS3403 FYP, RSW3).

- **Flutter app** (`lib/`): UI only, no AI on the phone.
- **FastAPI backend** (`backend/`): K-Means, YOLOv8n, HSV rules, hosted on Render.
- **Supabase** (`supabase/`): Auth, PostgreSQL with Row Level Security, Storage.

```
Flutter app ──(Supabase Auth login)──► Supabase Auth  ──► JWT
     │
     └──(HTTPS + Bearer JWT)──► FastAPI on Render ──(same JWT, RLS applies)──► Supabase DB + Storage
```

The backend never uses a service-role key. It forwards the user's own JWT to
Supabase, so the database itself blocks any access to another user's data.

## Project structure

```
FurniSmart/
├─ .env / .env.example            Flutter public config (Supabase URL, publishable key, API URL)
├─ render.yaml                    Render Blueprint for the backend
├─ .github/workflows/ci.yml       Lint + tests on every push
├─ supabase/
│  ├─ config.toml
│  └─ migrations/…_initial_schema.sql   6 tables, RLS, save RPCs, storage bucket + policies
├─ backend/
│  ├─ .env / .env.example         Backend config
│  ├─ requirements.txt            Runtime deps (no PyTorch; YOLO runs on onnxruntime)
│  ├─ models/yolov8n.onnx         Created once by scripts/export_yolo_onnx.py
│  ├─ scripts/export_yolo_onnx.py
│  ├─ app/
│  │  ├─ main.py                  App, startup, /health
│  │  ├─ schemas.py               API contract (mirrors lib/data/models)
│  │  ├─ deps.py                  Shared FastAPI dependencies
│  │  ├─ core/                    config.py, security.py (JWT), errors.py (error codes + messages)
│  │  ├─ ai/                      Pure algorithms, no web/DB code
│  │  │  ├─ colour_extraction.py  Algorithm 1  K-Means (FR2)
│  │  │  ├─ furniture_detection.py Algorithm 2 YOLOv8n + NMS (FR4)
│  │  │  ├─ colour_harmony.py     Algorithm 3  HSV rules (FR3)
│  │  │  ├─ compatibility.py      Algorithm 4  score + clash (FR7)
│  │  │  ├─ space_planning.py     Size (FR6) + arrangement (FR5) rules
│  │  │  └─ image_utils.py        Decode/validate JPG/PNG, strip EXIF
│  │  ├─ db/                      supabase_rest.py (HTTP), repository.py (all queries)
│  │  ├─ services/                Business logic per module
│  │  └─ routers/                 rooms.py, compatibility.py, history.py
│  └─ tests/                      Unit tests for every algorithm
├─ lib/
│  ├─ main.dart                   Loads .env, initialises Supabase, runs app
│  ├─ app/                        app.dart, router.dart (auth redirect), routes.dart, main_shell.dart
│  ├─ core/                       config, network (ApiClient, ApiException), storage, theme, utils, providers.dart
│  ├─ data/                       models/ (JSON), repositories/ (auth + backend)
│  ├─ features/                   auth, analysis, recommendations, compatibility, history
│  └─ shared/widgets/             palette, detection overlay, banners, save button
└─ test/widget_test.dart          Validator + JSON contract tests
```

### Where to change things

| I want to…                                   | Edit                                                    |
|----------------------------------------------|---------------------------------------------------------|
| Tune the clash threshold / YOLO confidence    | `backend/.env` (or Render env vars), no code change     |
| Change an algorithm                          | `backend/app/ai/<algorithm>.py` + its test               |
| Add an API field                             | `backend/app/schemas.py` + `lib/data/models/*.dart`      |
| Change the database                          | New file in `supabase/migrations/`, then `supabase db push` |
| Change an error message                      | `backend/app/core/errors.py`                            |
| Add a screen                                 | `lib/features/<name>/`, path in `lib/app/routes.dart`   |

## API

All endpoints except `/health` need `Authorization: Bearer <Supabase access token>`.

| Method | Path                                   | Purpose                                   |
|--------|----------------------------------------|-------------------------------------------|
| GET    | `/health`                              | Health check / wake up free instance      |
| POST   | `/v1/rooms/analyze`                    | Upload room photo → colours + furniture (draft) |
| POST   | `/v1/rooms/{id}/recommendations`       | Room size → colour, size, arrangement     |
| POST   | `/v1/compatibility`                    | Product photo vs room palette → score     |
| POST   | `/v1/history/{id}/save`                | Keep the analysis in History              |
| GET    | `/v1/history?limit=&offset=`           | Saved analyses, newest first              |
| GET    | `/v1/history/{id}`                     | Full detail of one analysis               |
| DELETE | `/v1/history/{id}`                     | Delete analysis, children and images      |

Unsaved drafts are deleted automatically after 24 hours.

## Setup (first time)

### 1. Supabase
1. Create a project at https://supabase.com/dashboard (region: Southeast Asia (Singapore)).
2. In a terminal at the project root:
   ```
   supabase login
   supabase link --project-ref <your-project-ref>
   supabase db push
   ```
3. Dashboard > Project Settings > API Keys: copy the **publishable** key. Data API: copy the project URL.
4. Put both into `.env` and `backend/.env`.

### 2. YOLO model (once)
```
cd backend
python -m venv .venv-export
.venv-export\Scripts\activate
pip install ultralytics onnx
python scripts/export_yolo_onnx.py
deactivate
```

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

### 5. Deploy the backend (Render)
Render Dashboard > New > Blueprint > select the GitHub repo. Enter `SUPABASE_URL` and
`SUPABASE_PUBLISHABLE_KEY` when asked. Then set `API_BASE_URL` in `.env` to the Render URL.

## Notes and limitations

- The free Render instance sleeps after 15 minutes idle; the first request after that takes 30-60 s. The app calls `/health` at start-up to wake it early.
- Occupied floor area uses standard footprints per furniture type, because a single photo has no depth (RSW3 Objective 4).
- YOLOv8 (Ultralytics) is AGPL-3.0. Fine for this academic project; commercial use needs an Ultralytics licence.
