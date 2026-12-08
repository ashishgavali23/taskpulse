# TaskPulse

A tiny task-tracking API. Your job is not to change the application but to
build everything around it: image, stack, proxy, pipelines and releases.
Follow the capstone task document for what to build.

HEAD
Current release: v1.1.0 (tasks now have a priority)

Current release: v1.0.0 (stable, first release)

main

## Endpoints

| Endpoint | Behaviour |
|---|---|
| `GET /health` | 200 `{"status":"ok","db":"up"}` when the database answers, otherwise 503 |
| `GET /api/version` | `{"version": "...", "hostname": "..."}` |
| `GET /api/tasks` | list of tasks, each with a `priority` from 1 to 5 |
| `POST /api/tasks` | create a task from `{"title": "...", "priority": 1-5}` (priority optional, default 3), returns 201 |

## Configuration (environment variables only)

`DB_HOST`, `DB_NAME`, `DB_USER`, `DB_PASSWORD`, `APP_VERSION`.
Optional: `DB_PORT` (default 5432). See `.env.example`.

## Run the tests

    cd app
    python3 -m venv .venv && . .venv/bin/activate
    pip install -r requirements-dev.txt
    pytest

The tests use an in-memory fake, so no database is needed.

## Run the app

The container must start it with gunicorn from inside the `app/` folder:

    gunicorn --bind 0.0.0.0:5000 app:app

It listens on port 5000.

## Load script

`scripts/load.sh [URL] [SECONDS]` sends about 10 requests per second and
prints every response that is not 2xx.
