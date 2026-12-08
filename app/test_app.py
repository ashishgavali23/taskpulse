"""Unit tests. They need no real database: a small in-memory fake replaces it."""
from contextlib import contextmanager
from datetime import datetime, timezone

import pytest

import app as appmodule


class FakeDB:
    """Just enough of a cursor to run the app's SQL in memory."""

    def __init__(self):
        self.tasks = []
        self._last = None

    @contextmanager
    def cursor(self):
        yield self

    def execute(self, sql, params=None):
        s = " ".join(sql.split()).upper()
        if s.startswith("INSERT INTO TASKS"):
            row = (len(self.tasks) + 1, params[0], params[1], datetime.now(timezone.utc))
            self.tasks.append(row)
            self._last = (row[0], row[3])  # RETURNING id, created_at
        elif s.startswith("SELECT ID, TITLE, PRIORITY, CREATED_AT"):
            self._rows = list(self.tasks)

    def fetchone(self):
        return self._last

    def fetchall(self):
        return self._rows


@pytest.fixture
def fake(monkeypatch):
    store = FakeDB()

    @contextmanager
    def fake_db():
        yield store

    monkeypatch.setattr(appmodule, "db", fake_db)
    monkeypatch.setattr(appmodule, "_schema_ready", True)
    return store


@pytest.fixture
def client():
    appmodule.app.config["TESTING"] = True
    return appmodule.app.test_client()


def test_health_ok_when_database_answers(fake, client):
    resp = client.get("/health")
    assert resp.status_code == 200
    assert resp.get_json() == {"status": "ok", "db": "up"}


def test_health_503_when_database_is_unreachable(monkeypatch, client):
    def broken():
        raise RuntimeError("cannot connect")

    monkeypatch.setattr(appmodule, "db", broken)
    monkeypatch.setattr(appmodule, "_schema_ready", True)
    resp = client.get("/health")
    assert resp.status_code == 503
    assert resp.get_json()["status"] == "error"


def test_version_reports_version_and_hostname(monkeypatch, client):
    monkeypatch.setenv("APP_VERSION", "9.9.9")
    body = client.get("/api/version").get_json()
    assert body["version"] == "9.9.9"
    assert body["hostname"]


def test_create_task_returns_201(fake, client):
    resp = client.post("/api/tasks", json={"title": "write notes"})
    assert resp.status_code == 201
    assert resp.get_json()["title"] == "write notes"


def test_create_task_without_title_returns_400(fake, client):
    resp = client.post("/api/tasks", json={"title": "   "})
    assert resp.status_code == 400


def test_created_task_appears_in_list(fake, client):
    client.post("/api/tasks", json={"title": "first"})
    client.post("/api/tasks", json={"title": "second"})
    titles = [t["title"] for t in client.get("/api/tasks").get_json()]
    assert titles == ["first", "second"]


def test_priority_defaults_to_three(fake, client):
    resp = client.post("/api/tasks", json={"title": "no priority given"})
    assert resp.status_code == 201
    assert resp.get_json()["priority"] == 3


def test_priority_is_stored_and_listed(fake, client):
    client.post("/api/tasks", json={"title": "urgent", "priority": 1})
    tasks = client.get("/api/tasks").get_json()
    assert tasks[0]["priority"] == 1


def test_invalid_priority_returns_400(fake, client):
    for bad in (0, 6, "high", True):
        resp = client.post("/api/tasks", json={"title": "x", "priority": bad})
        assert resp.status_code == 400
