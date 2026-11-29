import json

import httpx

from journal import ai


def test_deepseek_preset_uses_official_endpoint_and_its_own_key(monkeypatch):
    monkeypatch.setenv("JOURNAL_AI_PROVIDER", "deepseek")
    monkeypatch.setenv("DEEPSEEK_API_KEY", "test-deepseek-key")
    monkeypatch.setenv("JOURNAL_AI_BASE_URL", "https://another-provider.example")
    monkeypatch.setenv("JOURNAL_AI_API_KEY", "another-provider-key")
    monkeypatch.setenv("JOURNAL_AI_MODEL", "another-provider-model")
    monkeypatch.delenv("DEEPSEEK_MODEL", raising=False)

    adapter = ai.model_from_environment()
    assert adapter is not None
    assert adapter.provider == "https://api.deepseek.com"
    assert adapter.model == "deepseek-flash"
    assert adapter.api_key == "test-deepseek-key"
    assert "test-deepseek-key" not in repr(adapter)

    monkeypatch.delenv("DEEPSEEK_API_KEY")
    assert ai.model_from_environment() is None


def test_deepseek_sends_a_standard_followup_without_thinking_history(monkeypatch):
    messages = [{"role": "system", "content": "Review this day."},
                {"role": "user", "content": "Finished my work."},
                {"role": "assistant", "content": "How did it go?"},
                {"role": "user", "content": "It went well."}]

    def handle(request):
        assert str(request.url) == "https://api.deepseek.com/chat/completions"
        assert request.headers["Authorization"] == "Bearer fixture-key"
        assert json.loads(request.content) == {
            "model": "deepseek-flash", "messages": messages,
            "thinking": {"type": "disabled"}, "max_tokens": 1200,
        }
        return httpx.Response(200, json={"choices": [{"message": {"content": "Good to hear."}}]})

    client = httpx.Client(transport=httpx.MockTransport(handle))
    monkeypatch.setattr(ai.httpx, "Client", lambda **_: client)
    model = ai.ChatCompletions("https://api.deepseek.com", "deepseek-flash", "fixture-key")
    assert model.complete(messages) == "Good to hear."
