import json
from datetime import UTC, datetime, timedelta
from uuid import NAMESPACE_URL, uuid4, uuid5

import psycopg
import pytest

from test_ai import FakeModel, start_request
from test_sync import app_client, login, memo, sync


class PlanModel(FakeModel):
    def complete(self, messages):
        reply = super().complete(messages)
        if "目标日" not in messages[0]["content"]:
            return reply
        return """```json
        {"items": [{"title":"交报告","time":"09:30"},
                   {"title":"读书","time":null},
                   {"title":"已有会议","time":"11:00"}]}
        ```"""


@pytest.mark.parametrize("app_client", [PlanModel()], indirect=True)
def test_only_selected_plan_items_become_memos(app_client, request):
    model = request.node.callspec.params["app_client"]
    headers = login(app_client)
    second_device = login(app_client)
    day = datetime.now(UTC).date()
    tomorrow = day + timedelta(days=1)
    journal_id = str(uuid5(NAMESPACE_URL, f"daynote:journal:{day}"))
    meeting = memo(title="已有会议")
    meeting["payload"].update(due_at=f"{tomorrow}T11:00:00+01:00", time_zone="Europe/Paris")
    sync(app_client, headers, mutations=[meeting, {
        "operation_id": str(uuid4()), "record_id": journal_id, "kind": "journal", "base_version": 0,
        "payload": {"date": str(day), "text": "报告写好，明天交。还想读书。", "status": "finished"},
    }])
    settings = {"provider": model.provider, "consent": True, "tone": "brother"}
    app_client.put("/v1/review-settings", headers=headers, json=settings).raise_for_status()
    review = app_client.post("/v1/reviews", headers=headers, json=start_request(journal_id)).json()
    path = f"/v1/reviews/{review['review_id']}/plan"
    window = {"start": f"{tomorrow}T00:00:00+01:00", "end": f"{tomorrow + timedelta(days=1)}T00:00:00+01:00"}
    assert app_client.get(path, headers=headers).json() == {"plan": None}

    app_client.put("/v1/review-settings", headers=headers, json={**settings, "consent": False}).raise_for_status()
    assert app_client.post(path, headers=headers, json=window).status_code == 403
    app_client.put("/v1/review-settings", headers=headers, json=settings).raise_for_status()
    generated = app_client.post(path, headers=headers, json=window)
    assert generated.status_code == 200, generated.text
    plan = generated.json()
    assert app_client.post(path, headers=second_device, json=window).json() == plan
    assert len(model.calls) == 2
    assert json.loads(model.calls[-1][1]["content"])["existing_memos"] == [{"title": "已有会议", "time": "11:00"}]
    report, reading = plan["items"]
    assert report["time"] == "09:30" and reading["time"] is None
    assert len(sync(app_client, second_device)["changes"]) == 2

    save_path = f"/v1/plans/{plan['plan_id']}/memos"
    body = {"revision": plan["revision"], "time_zone": "Europe/Paris"}
    assert app_client.post(save_path, headers=headers, json={
        **body, "items": {report["item_id"]: f"{tomorrow}T09:30:00+01:00", reading["item_id"]: f"{tomorrow}T09:00:00+01:00"},
    }).status_code == 422
    assert len(sync(app_client, second_device)["changes"]) == 2
    edited = app_client.put(f"/v1/plans/{plan['plan_id']}/items/{report['item_id']}", headers=headers, json={
        "revision": plan["revision"], "title": "交修改后的报告", "time": "10:25",
    }).json()
    selection = {**body, "items": {report["item_id"]: f"{tomorrow}T10:25:00+01:00"}}
    assert app_client.post(save_path, headers=second_device, json=selection).status_code == 409
    selection["revision"] = edited["revision"]
    result = app_client.post(save_path, headers=headers, json=selection)
    assert result.status_code == 200, result.text
    assert app_client.post(save_path, headers=second_device, json=selection).json() == result.json()
    saved = app_client.get(path, headers=second_device).json()["plan"]
    assert saved["items"][1] == reading
    reminders = [item for item in sync(app_client, second_device)["changes"] if item["kind"] == "memo"]
    assert [item["payload"]["title"] for item in reminders] == ["已有会议", "交修改后的报告"]
    assert reminders[1]["payload"]["due_at"] == f"{tomorrow}T09:25:00Z"
    with psycopg.connect(app_client.app.state.database_url) as connection:
        assert connection.execute(
            "SELECT count(*) FROM journal_reminders WHERE record_id = %s AND state = 'pending'",
            (saved["items"][0]["memo_id"],),
        ).fetchone()[0] == 1
