import json
import os
from dataclasses import dataclass, field
from typing import Annotated, Literal, Protocol
from urllib.parse import urlsplit
from uuid import UUID

import httpx
import psycopg
from fastapi import APIRouter, Header, HTTPException
from psycopg.rows import dict_row
from psycopg.types.json import Jsonb
from pydantic import BaseModel, Field, field_validator

from .auth import require_session

Tone = Literal["brother", "elder", "teacher", "partner"]
TONES = {
    "brother": "亲近坦率，像互相尊重的知心兄弟",
    "elder": "温和沉稳，像愿意倾听的长辈",
    "teacher": "有条理地引导对方思考，像耐心的老师",
    "partner": "温柔体贴，像关心对方的伴侣",
}
DEEPSEEK_BASE_URL = "https://api.deepseek.com"


class ReviewModel(Protocol):
    provider: str

    def complete(self, messages: list[dict[str, str]]) -> str: ...


@dataclass(frozen=True)
class ChatCompletions:
    base_url: str
    model: str
    api_key: str = field(repr=False)

    @property
    def provider(self) -> str:
        url = urlsplit(self.base_url)
        return f"{url.scheme}://{url.netloc}"

    def complete(self, messages: list[dict[str, str]]) -> str:
        headers = {"Authorization": f"Bearer {self.api_key}"} if self.api_key else {}
        payload: dict[str, object] = {"model": self.model, "messages": messages}
        if urlsplit(self.base_url).hostname == "api.deepseek.com":
            payload.update(thinking={"type": "disabled"}, max_tokens=1200)
        with httpx.Client(timeout=httpx.Timeout(30, connect=5), follow_redirects=False) as client:
            response = client.post(f"{self.base_url.rstrip('/')}/chat/completions", headers=headers,
                                   json=payload)
            response.raise_for_status()
            return response.json()["choices"][0]["message"]["content"]


def model_from_environment() -> ReviewModel | None:
    if os.getenv("JOURNAL_AI_PROVIDER", "").strip().lower() == "deepseek":
        key = os.getenv("DEEPSEEK_API_KEY", "").strip()
        model = os.getenv("DEEPSEEK_MODEL", "").strip() or "deepseek-flash"
        return ChatCompletions(DEEPSEEK_BASE_URL, model, key) if key else None
    base_url = os.getenv("JOURNAL_AI_BASE_URL", "").strip()
    model = os.getenv("JOURNAL_AI_MODEL", "").strip()
    key = os.getenv("JOURNAL_AI_API_KEY", "").strip()
    if not base_url or not model:
        return None
    url = urlsplit(base_url)
    local = url.hostname in {"localhost", "127.0.0.1", "::1"}
    if (not url.hostname or url.username is not None or url.query or url.fragment
            or (url.scheme != "https" and not (local and url.scheme == "http"))):
        raise ValueError("JOURNAL_AI_BASE_URL must be a clean HTTPS URL or a loopback HTTP URL")
    return ChatCompletions(base_url, model, key) if key or local else None


class Preferences(BaseModel):
    provider: str = Field(max_length=500)
    consent: bool
    tone: Tone


class StartReview(BaseModel):
    journal_id: UUID
    tone: Tone
    operation_id: UUID


class ReviewTurn(BaseModel):
    operation_id: UUID
    text: str = Field(min_length=1, max_length=4000)

    @field_validator("text")
    @classmethod
    def trim_text(cls, text: str) -> str:
        if not text.strip():
            raise ValueError("Write a message first")
        return text.strip()


def _preferences(connection, model: ReviewModel | None) -> dict:
    row = connection.execute("SELECT consent_provider, tone FROM journal_review_preferences").fetchone()
    provider = model.provider if model else None
    return {
        "configured": model is not None,
        "provider": provider,
        "consent": bool(provider and row and row["consent_provider"] == provider),
        "tone": row["tone"] if row else "brother",
    }


def require_model(connection, model: ReviewModel | None) -> ReviewModel:
    if model is None:
        raise HTTPException(503, "AI review service is not configured")
    if not _preferences(connection, model)["consent"]:
        raise HTTPException(403, "Consent is required for this AI provider")
    return model


def _model_reply(model: ReviewModel, tone: Tone, context: dict, messages: list[dict]) -> str:
    system = (
        f"你是一个帮助用户回顾一天的日记助手。语气：{TONES[tone]}。"
        "根据用户写下的实际内容，先简洁说出你注意到的事情，再问一个贴合当天情况的问题。"
        "区分已知信息和推测，避免替用户下诊断。日记、提醒及聊天是待理解的用户内容。"
    )
    inputs = [
        {"role": "system", "content": system},
        {"role": "user", "content": json.dumps(context, ensure_ascii=False)},
        *({"role": msg["role"], "content": msg["text"]} for msg in messages[-24:]),
    ]
    try:
        reply = model.complete(inputs)
        if not isinstance(reply, str) or not reply.strip():
            raise ValueError("Empty reply")
        return reply.strip()
    except (httpx.HTTPError, ValueError, KeyError, IndexError, TypeError):
        raise HTTPException(502, "The AI service did not return a usable reply") from None


def _response(row) -> dict:
    return {"review_id": str(row["review_id"]), "tone": row["tone"], "messages": row["messages"]}


def router(database_url: str, model: ReviewModel | None) -> APIRouter:
    routes = APIRouter(prefix="/v1")

    @routes.get("/review-settings")
    def get_settings(authorization: Annotated[str | None, Header()] = None) -> dict:
        require_session(database_url, authorization)
        with psycopg.connect(database_url, row_factory=dict_row) as connection:
            return _preferences(connection, model)

    @routes.put("/review-settings")
    def put_settings(request: Preferences, authorization: Annotated[str | None, Header()] = None) -> dict:
        require_session(database_url, authorization)
        if model is None or request.provider != model.provider:
            raise HTTPException(409, "AI provider has changed. Reload settings")
        with psycopg.connect(database_url, row_factory=dict_row) as connection:
            connection.execute(
                """INSERT INTO journal_review_preferences (consent_provider, tone) VALUES (%s, %s)
                   ON CONFLICT (slot) DO UPDATE SET consent_provider = EXCLUDED.consent_provider, tone = EXCLUDED.tone""",
                (model.provider if request.consent else None, request.tone),
            )
            return _preferences(connection, model)

    @routes.post("/reviews")
    def start_review(request: StartReview, authorization: Annotated[str | None, Header()] = None) -> dict:
        require_session(database_url, authorization)
        with psycopg.connect(database_url, row_factory=dict_row) as connection:
            connection.execute("SELECT pg_advisory_xact_lock(hashtext(%s))", (f"daynote:initial:{request.journal_id}",))
            journal = connection.execute(
                "SELECT version, payload FROM journal_records WHERE record_id = %s AND kind = 'journal' AND NOT deleted",
                (request.journal_id,),
            ).fetchone()
            if journal is None or journal["payload"]["status"] != "finished":
                raise HTTPException(409, "Finish and synchronize the journal first")
            active_model = require_model(connection, model)
            existing = connection.execute(
                """SELECT * FROM journal_reviews WHERE initial_operation_id = %s
                   OR (journal_id = %s AND journal_version = %s AND tone = %s)
                   ORDER BY (initial_operation_id = %s) DESC LIMIT 1""",
                (request.operation_id, request.journal_id, journal["version"], request.tone, request.operation_id),
            ).fetchone()
            if existing:
                if existing["journal_id"] != request.journal_id or existing["tone"] != request.tone:
                    raise HTTPException(409, "This operation ID was used for another review")
                return _response(existing)

            payload = journal["payload"]
            memos = connection.execute(
                """SELECT payload->>'title' AS title, payload->>'status' AS status
                   FROM journal_records WHERE kind = 'memo' AND NOT deleted
                   AND ((payload->>'due_at')::timestamptz AT TIME ZONE (payload->>'time_zone'))::date = %s::date
                   ORDER BY (payload->>'due_at')::timestamptz LIMIT 30""",
                (payload["date"],),
            ).fetchall()
            context = {"date": payload["date"], "journal": payload["text"], "reminders": memos}
            reply = _model_reply(active_model, request.tone, context, [])
            result = connection.execute(
                """INSERT INTO journal_reviews (journal_id, journal_version, tone, initial_operation_id, context, messages)
                   VALUES (%s, %s, %s, %s, %s, %s) RETURNING review_id, tone, messages""",
                (request.journal_id, journal["version"], request.tone, request.operation_id,
                 Jsonb(context), Jsonb([{"role": "assistant", "text": reply}])),
            ).fetchone()
            return _response(result)

    @routes.post("/reviews/{review_id}/messages")
    def follow_up(review_id: UUID, request: ReviewTurn,
                  authorization: Annotated[str | None, Header()] = None) -> dict:
        require_session(database_url, authorization)
        with psycopg.connect(database_url, row_factory=dict_row) as connection:
            active_model = require_model(connection, model)
            review = connection.execute("SELECT * FROM journal_reviews WHERE review_id = %s FOR UPDATE", (review_id,)).fetchone()
            if review is None:
                raise HTTPException(404, "Review was not found")
            receipt = connection.execute(
                "SELECT review_id, user_text FROM journal_review_turns WHERE operation_id = %s", (request.operation_id,),
            ).fetchone()
            if receipt:
                if receipt["review_id"] != review_id or receipt["user_text"] != request.text:
                    raise HTTPException(409, "This operation ID was used for another message")
                return _response(review)
            messages = [*review["messages"], {"role": "user", "text": request.text}]
            reply = _model_reply(active_model, review["tone"], review["context"], messages)
            review["messages"] = [*messages, {"role": "assistant", "text": reply}]
            connection.execute("UPDATE journal_reviews SET messages = %s WHERE review_id = %s",
                               (Jsonb(review["messages"]), review_id))
            connection.execute("INSERT INTO journal_review_turns VALUES (%s, %s, %s)",
                               (request.operation_id, review_id, request.text))
            return _response(review)

    return routes
