from concurrent.futures import ThreadPoolExecutor
from datetime import UTC, datetime, timedelta
from threading import Event
from uuid import uuid4

from test_sync import app_client, login, memo, sync


def register_phone(client, headers, device_id=None):
    response = client.put(f"/v1/devices/{device_id or uuid4()}", headers=headers, json={
        "token": "ae" * 32, "environment": "development",
    })
    assert response.status_code == 204


def schedule(client, headers, due, record_id=None, base_version=0):
    operation = memo(record_id, base_version, "私人标题")
    operation["payload"].update(due_at=due.isoformat(), time_zone="UTC")
    result = sync(client, headers, mutations=[operation])
    assert result["results"][0]["status"] == "applied"
    return operation["record_id"]


def test_reschedule_cancel_and_no_repeat(app_client):
    from journal.reminders import run_due_notifications

    headers = login(app_client)
    register_phone(app_client, headers)
    due = datetime.now(UTC) + timedelta(minutes=5)
    new_due = due + timedelta(minutes=5)
    record = schedule(app_client, headers, due)
    schedule(app_client, headers, new_due, record, 1)
    cancelled = schedule(app_client, headers, new_due)
    sync(app_client, headers, mutations=[memo(cancelled, 1, delete=True)])
    sent = []

    def send(device, notification):
        sent.append((device, notification))
        return "sent"

    url = app_client.app.state.database_url
    assert run_due_notifications(url, due, send) == 0
    assert run_due_notifications(url, new_due, send) == 1
    assert run_due_notifications(url, new_due, send) == 0
    assert len(sent) == 1
    assert sent[0][1].record_id == record
    assert "私人标题" not in str(sent[0][1].payload)


def test_two_workers_cannot_send_the_same_reminder(app_client):
    from journal.reminders import run_due_notifications

    headers = login(app_client)
    register_phone(app_client, headers)
    due = datetime.now(UTC) + timedelta(minutes=5)
    schedule(app_client, headers, due)
    url = app_client.app.state.database_url
    sending, release = Event(), Event()
    sent = []

    def send(device, notification):
        sent.append(notification)
        sending.set()
        assert release.wait(timeout=5)
        return "sent"

    with ThreadPoolExecutor(max_workers=2) as pool:
        first = pool.submit(run_due_notifications, url, due, send)
        try:
            assert sending.wait(timeout=5)
            assert pool.submit(run_due_notifications, url, due, send).result(timeout=4) == 0
        finally:
            release.set()
        assert first.result(timeout=5) == 1
    assert len(sent) == 1


def test_expired_device_is_not_used_for_later_reminders(app_client):
    from journal.reminders import run_due_notifications

    headers = login(app_client)
    register_phone(app_client, headers)
    due = datetime.now(UTC) + timedelta(minutes=5)
    schedule(app_client, headers, due)
    schedule(app_client, headers, due + timedelta(minutes=3))
    sent = []

    def send(device, notification):
        sent.append(notification)
        return "invalid_device"

    url = app_client.app.state.database_url
    assert run_due_notifications(url, due, send) == 0
    assert run_due_notifications(url, due + timedelta(minutes=3), send) == 0
    assert len(sent) == 1


def test_completing_memo_stops_unsent_reminder(app_client):
    from journal.reminders import run_due_notifications

    headers = login(app_client)
    register_phone(app_client, headers)
    due = datetime.now(UTC) + timedelta(minutes=5)
    record_id = schedule(app_client, headers, due)
    update = memo(record_id, 1, "交作业")
    update["payload"].update(due_at=due.isoformat(), time_zone="UTC", status="completed")
    result = sync(app_client, headers, mutations=[update])["results"][0]
    assert result["record"]["payload"]["status"] == "completed"
    sent = []

    def send(device, notification):
        sent.append(notification)
        return "sent"

    assert run_due_notifications(app_client.app.state.database_url, due, send) == 0
    assert sent == []
