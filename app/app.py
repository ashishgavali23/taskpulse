"""TaskPulse: a tiny task-tracking API used for the DevOps capstone."""
import logging
import os
import socket
from contextlib import contextmanager

import psycopg2
from flask import Flask, jsonify, request

app = Flask(__name__)
logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
log = logging.getLogger("taskpulse")

_schema_ready = False


def get_conn():
    """Open a new database connection from environment variables."""
    return psycopg2.connect(
        host=os.getenv("DB_HOST", "db"),
        port=os.getenv("DB_PORT", "5432"),
        dbname=os.getenv("DB_NAME", "taskpulse"),
        user=os.getenv("DB_USER", "taskpulse"),
        password=os.getenv("DB_PASSWORD", ""),
        connect_timeout=3,
    )


@contextmanager
def db():
    """Yield a cursor; commit on success, always close the connection."""
    conn = get_conn()
    try:
        with conn:
            with conn.cursor() as cur:
                yield cur
    finally:
        conn.close()


def ensure_schema():
    """Create the table on first use. Safe to call many times."""
    global _schema_ready
    if _schema_ready:
        return
    with db() as cur:
        cur.execute(
            "CREATE TABLE IF NOT EXISTS tasks ("
            "id SERIAL PRIMARY KEY, "
            "title TEXT NOT NULL, "
            "created_at TIMESTAMPTZ NOT NULL DEFAULT now())"
        )
        # Added in 1.1.0. A default value keeps older versions working.
        cur.execute(
            "ALTER TABLE tasks ADD COLUMN IF NOT EXISTS "
            "priority INTEGER NOT NULL DEFAULT 3"
        )
    _schema_ready = True


@app.get("/health")
def health():
    problem = config_problem()
    if problem:
        log.error("config check failed, missing: %s", problem)
        return jsonify(status="error", reason="missing config: " + problem), 500
    try:
        ensure_schema()
        with db() as cur:
            cur.execute("SELECT 1")
        return jsonify(status="ok", db="up"), 200
    except Exception as exc:  # any database problem means "not healthy"
        log.warning("health check failed: %s", exc)
        return jsonify(status="error", db="down"), 503


REQUIRED_CONFIG = ["DB_HOST", "DB_NAME", "DB_USER", "DB_PASSWORD", "DB_PORT"]


def config_problem():
    """New in 1.2.0: refuse to report healthy when configuration is incomplete."""
    if not os.getenv("DB_HOST"):
        return None  # local development without a database host
    missing = [key for key in REQUIRED_CONFIG if not os.getenv(key)]
    return ", ".join(missing) or None


@app.get("/api/version")
def version():
    return jsonify(
        version=os.getenv("APP_VERSION", "dev"),
        hostname=socket.gethostname(),
    )


@app.get("/api/tasks")
def list_tasks():
    try:
        ensure_schema()
        with db() as cur:
            cur.execute(
                "SELECT id, title, priority, created_at FROM tasks ORDER BY id"
            )
            rows = cur.fetchall()
    except Exception as exc:
        log.error("list_tasks failed: %s", exc)
        return jsonify(error="database unavailable"), 503
    return jsonify(
        [
            {"id": r[0], "title": r[1], "priority": r[2], "created_at": r[3].isoformat()}
            for r in rows
        ]
    )


@app.post("/api/tasks")
def create_task():
    data = request.get_json(silent=True) or {}
    title = str(data.get("title", "")).strip()
    if not title:
        return jsonify(error="title is required"), 400
    priority = data.get("priority", 3)
    if not isinstance(priority, int) or isinstance(priority, bool) or not 1 <= priority <= 5:
        return jsonify(error="priority must be an integer from 1 to 5"), 400
    try:
        ensure_schema()
        with db() as cur:
            cur.execute(
                "INSERT INTO tasks (title, priority) VALUES (%s, %s) "
                "RETURNING id, created_at",
                (title, priority),
            )
            task_id, created_at = cur.fetchone()
    except Exception as exc:
        log.error("create_task failed: %s", exc)
        return jsonify(error="database unavailable"), 503
    return (
        jsonify(
            {
                "id": task_id,
                "title": title,
                "priority": priority,
                "created_at": created_at.isoformat(),
            }
        ),
        201,
    )


if __name__ == "__main__":  # local development only; containers use gunicorn
    app.run(host="0.0.0.0", port=5000)
