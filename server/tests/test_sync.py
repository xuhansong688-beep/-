import os
from datetime import UTC, datetime, timedelta
from pathlib import Path
from uuid import NAMESPACE_URL, uuid4, uuid5

import psycopg
import pytest
from argon2 import PasswordHasher
from fastapi.testclient import TestClient
from psycopg import sql
from psycopg.conninfo import make_conninfo


@pytest.fixture
def app_client(request):
    from journal.main import Settings, create_app

    database_url = os.environ["JOURNAL_TEST_DATABASE_URL"]
    schema = f"journal_test_{uuid4().hex}"
    with psycopg.connect(database_url, autocommit=True) as admin:
        admin.execute(sql.SQL("CREATE SCHEMA {}").format(sql.Identifier(schema)))
        test_url = make_conninfo(database_url, options=f"-c search_path={schema}")
        try:
            with psycopg.connect(test_url) as connection:
                for migration in sorted((Path(__file__).parents[1] / "migrations").glob("*.sql")):
                    connection.execute(migration.read_text(encoding="utf-8"))
            settings = Settings(test_url, "owner", PasswordHasher().hash("test password"))
            app = create_app(settings, review_model=request.param) if hasattr(request, "param") else create_app(settings)
            with TestClient(app) as client:
                yield client
        finally:
            admin.execute(sql.SQL("DROP SCHEMA {} CASCADE").format(sql.Identifier(schema)))


def login(client):
    response = client.post("/v1/session", json={"username": "owner", "password": "test password"})
    assert response.status_code == 200
    return {"Authorization": f"Bearer {response.json()['token']}"}


def sync(client, headers, cursor=0, mutations=()):
    response = client.post("/v1/sync", headers=headers, json={"cursor": cursor, "mutations": list(mutations)})
    assert response.status_code == 200, response.text
    return response.json()


def memo(record_id=None, base_version=0, title="交作业", delete=False):
    return {
        "operation_id": str(uuid4()),
        "record_id": record_id or str(uuid4()),
        "kind": "memo",
        "base_version": base_version,
        "delete": delete,
        "payload": None if delete else {
            "title": title,
            "due_at": "2026-11-30T15:00:00+01:00",
            "time_zone": "Europe/Paris",
            "status": "active",
        },
    }


def test_private_account_requires_credentials(app_client):
    assert app_client.post("/v1/sync", json={"cursor": 0, "mutations": []}).status_code == 401
    response = app_client.post("/v1/session", json={"username": "owner", "password": "wrong"})
    assert response.status_code == 401


def test_memo_round_trip_and_retry(app_client):
    windows = login(app_client)
    phone = login(app_client)
    operation = memo()
    created = sync(app_client, windows, mutations=[operation])
    assert created["results"][0]["status"] == "applied"

    retried = sync(app_client, windows, created["cursor"], [operation])
    assert retried["results"] == created["results"]
    assert retried["changes"] == []

    pulled = sync(app_client, phone)
    assert [(item["record_id"], item["payload"]["title"]) for item in pulled["changes"]] == [
        (operation["record_id"], "交作业")
    ]
    assert pulled["changes"][0]["payload"]["due_at"] == "2026-11-30T14:00:00Z"


def test_stale_edit_cannot_overwrite_newer_version(app_client):
    device = login(app_client)
    first = memo()
    created = sync(app_client, device, mutations=[first])
    updated = sync(app_client, device, created["cursor"], [memo(first["record_id"], 1, "交数学作业")])
    stale = sync(app_client, device, updated["cursor"], [memo(first["record_id"], 1, "旧的修改")])
    assert stale["changes"] == []
    assert stale["results"][0]["status"] == "conflict"
    assert stale["results"][0]["record"]["payload"]["title"] == "交数学作业"


def test_deleted_memo_stays_deleted_for_other_clients(app_client):
    device = login(app_client)
    first = memo()
    created = sync(app_client, device, mutations=[first])
    sync(app_client, device, created["cursor"], [memo(first["record_id"], 1, delete=True)])
    pulled = sync(app_client, login(app_client), created["cursor"])
    assert len(pulled["changes"]) == 1
    assert pulled["changes"][0]["record_id"] == first["record_id"]
    assert pulled["changes"][0]["deleted"] is True
    assert pulled["changes"][0]["payload"] is None


def test_concurrent_journal_edits_keep_both_versions(app_client):
    windows, iphone = login(app_client), login(app_client)
    day = "2026-11-29"
    record_id = str(uuid5(NAMESPACE_URL, f"daynote:journal:{day}"))

    def edit(text, version, status="draft"):
        return {
            "operation_id": str(uuid4()), "record_id": record_id, "kind": "journal",
            "base_version": version, "payload": {"date": day, "text": text, "status": status},
        }

    first = sync(app_client, windows, mutations=[edit("第一版", 0)])
    synced = sync(app_client, iphone)
    assert synced["changes"][0]["payload"]["text"] == "第一版"
    windows_edit = sync(app_client, windows, first["cursor"], [edit("电脑版本", 1)])
    phone_edit = edit("手机版本", 1)
    conflict = sync(app_client, iphone, synced["cursor"], [phone_edit])["results"][0]
    assert conflict["status"] == "conflict"
    assert conflict["record"]["payload"]["text"] == "电脑版本"
    assert conflict["candidate"]["payload"]["text"] == "手机版本"
    assert sync(app_client, iphone, mutations=[phone_edit])["results"] == [conflict]

    sync(app_client, iphone, mutations=[edit("手机版本", 2, "finished")])
    resolved = sync(app_client, windows, windows_edit["cursor"])["changes"][0]
    assert resolved["version"] == 3
    assert resolved["payload"] == {"date": day, "text": "手机版本", "status": "finished"}


def test_completion_timestamp_is_stable_until_reopened(app_client):
    headers = login(app_client)
    pending = memo()
    record_id = pending["record_id"]
    sync(app_client, headers, mutations=[pending])
    completed = memo(record_id, 1)
    completed["payload"]["status"] = "completed"
    start = datetime.now(UTC) - timedelta(seconds=1)
    result = sync(app_client, headers, mutations=[completed])["results"][0]
    payload = result["record"]["payload"]
    timestamp = payload["completed_at"]
    assert start < datetime.fromisoformat(timestamp) <= datetime.now(UTC)
    assert payload["due_at"] == "2026-11-30T14:00:00Z"
    assert sync(app_client, headers, mutations=[completed])["results"] == [result]

    renamed = memo(record_id, 2, "修改标题")
    renamed["payload"]["status"] = "completed"
    sync(app_client, headers, mutations=[renamed])
    latest = sync(app_client, login(app_client))["changes"][-1]["payload"]
    assert latest["completed_at"] == timestamp
    restored = sync(app_client, headers, mutations=[memo(record_id, 3)])["results"][0]["record"]["payload"]
    assert restored.get("completed_at") is None
