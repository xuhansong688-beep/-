from uuid import NAMESPACE_URL, uuid4, uuid5

import httpx
import pytest

from test_sync import app_client, login, memo, sync


class FakeModel:
    provider = "model.example.test"

    def __init__(self):
        self.calls = []
        self.fail = False

    def complete(self, messages):
        self.calls.append(messages)
        if self.fail:
            raise httpx.ReadTimeout("test model timeout")
        return "今天最值得记下的是你完成了报告。"


def save_journal(client, headers, status, version=0):
    day = "2026-11-30"
    journal_id = str(uuid5(NAMESPACE_URL, f"daynote:journal:{day}"))
    sync(client, headers, mutations=[{
        "operation_id": str(uuid4()), "record_id": journal_id, "kind": "journal",
        "base_version": version, "payload": {"date": day, "text": "我完成了报告。", "status": status},
    }])
    return journal_id


def start_request(journal_id):
    return {"journal_id": journal_id, "tone": "brother", "operation_id": str(uuid4())}


@pytest.mark.parametrize("app_client", [FakeModel()], indirect=True)
def test_review_requires_finished_journal_and_consent(app_client, request):
    model = request.node.callspec.params["app_client"]
    headers = login(app_client)
    journal_id = save_journal(app_client, headers, "draft")
    request_body = start_request(journal_id)
    assert app_client.post("/v1/reviews", headers=headers, json=request_body).status_code == 409
    save_journal(app_client, headers, "finished", 1)
    assert app_client.post("/v1/reviews", headers=headers, json=request_body).status_code == 403
    assert model.calls == []

    consent = {"provider": model.provider, "consent": True, "tone": "brother"}
    assert app_client.put("/v1/review-settings", headers=headers, json=consent).status_code == 200
    other_day = memo(title="外部日期的任务")
    other_day["payload"]["due_at"] = "2026-12-01T15:00:00+01:00"
    sync(app_client, headers, mutations=[memo(title="交今天的作业"), other_day])

    result = app_client.post("/v1/reviews", headers=headers, json=request_body)
    assert result.status_code == 200, result.text
    assert result.json()["messages"][0]["text"] == "今天最值得记下的是你完成了报告。"
    sent = str(model.calls[0])
    assert "我完成了报告" in sent and "交今天的作业" in sent and "外部日期的任务" not in sent
    assert app_client.post("/v1/reviews", headers=login(app_client), json=start_request(journal_id)).json() == result.json()
    assert len(model.calls) == 1

    path = f"/v1/reviews/{result.json()['review_id']}/messages"
    followup = {"operation_id": str(uuid4()), "text": "我有点累。"}
    followed = app_client.post(path, headers=headers, json=followup)
    assert followed.status_code == 200
    assert followed.json()["messages"][1] == {"role": "user", "text": "我有点累。"}
    assert app_client.post(path, headers=headers, json=followup).json() == followed.json()
    assert len(model.calls) == 2


@pytest.mark.parametrize("app_client", [FakeModel()], indirect=True)
def test_review_timeout_preserves_journal_and_allows_retry(app_client, request):
    model = request.node.callspec.params["app_client"]
    headers = login(app_client)
    journal_id = save_journal(app_client, headers, "finished")
    app_client.put("/v1/review-settings", headers=headers, json={
        "provider": model.provider, "consent": True, "tone": "brother",
    })
    body = start_request(journal_id)
    model.fail = True
    assert app_client.post("/v1/reviews", headers=headers, json=body).status_code == 502
    assert sync(app_client, headers)["changes"][0]["payload"]["text"] == "我完成了报告。"
    model.fail = False
    assert app_client.post("/v1/reviews", headers=headers, json=body).status_code == 200
