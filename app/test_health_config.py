import pytest

import app as appmodule


@pytest.fixture
def client():
    appmodule.app.config["TESTING"] = True
    return appmodule.app.test_client()


def test_health_reports_missing_config(monkeypatch, client):
    monkeypatch.setenv("DB_HOST", "db")
    monkeypatch.delenv("DB_PORT", raising=False)
    resp = client.get("/health")
    assert resp.status_code == 500
    assert "DB_PORT" in resp.get_json()["reason"]
