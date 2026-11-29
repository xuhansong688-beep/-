import json
from datetime import UTC, datetime, time, timedelta
from typing import Annotated
from uuid import UUID, uuid4

import httpx
import psycopg
from fastapi import APIRouter, Header, HTTPException
from psycopg.rows import dict_row
from psycopg.types.json import Jsonb
from pydantic import AwareDatetime, BaseModel, Field, StringConstraints, field_validator

from .ai import ReviewModel, require_model
from .auth import require_session
from .sync import Memo, Mutation, apply_mutation, lock_writes

Title = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=1000)]
ClockTime = Annotated[str, StringConstraints(pattern=r"^(?:[01][0-9]|2[0-3]):[0-5][0-9]$")]
Authorization = Annotated[str | None, Header()]


class PlanItem(BaseModel):
    title: Title
    time: ClockTime | None = None


class ModelPlan(BaseModel):
    items: list[PlanItem] = Field(max_length=8)


class PlanWindow(BaseModel):
    start: AwareDatetime
    end: AwareDatetime


class PlanEdit(PlanItem):
    revision: int = Field(ge=1)


class Selection(BaseModel):
    revision: int = Field(ge=1)
    time_zone: str = Field(min_length=1, max_length=64)
    items: dict[UUID, AwareDatetime] = Field(min_length=1, max_length=8)

    @field_validator("time_zone")
    @classmethod
    def validate_time_zone(cls, value: str) -> str:
        return Memo.validate_time_zone(value)


def _view(row: dict) -> dict:
    return {key: row[key] for key in ("plan_id", "target_date", "revision", "items")}


def _journal_id(connection, review_id: UUID) -> UUID:
    review = connection.execute(
        "SELECT journal_id FROM journal_reviews WHERE review_id = %s", (review_id,),
    ).fetchone()
    if review is None:
        raise HTTPException(404, "Review was not found")
    return review["journal_id"]


def _lock_plan(connection, plan_id: UUID) -> dict:
    plan = connection.execute(
        "SELECT * FROM journal_plans WHERE plan_id = %s FOR UPDATE", (plan_id,),
    ).fetchone()
    if plan is None:
        raise HTTPException(404, "Plan was not found")
    return plan


def _check_revision(plan: dict, revision: int) -> None:
    if plan["revision"] != revision:
        raise HTTPException(409, "The plan has changed")


def _save_items(connection, plan: dict) -> dict:
    row = connection.execute(
        """UPDATE journal_plans SET items = %s, revision = revision + 1
           WHERE plan_id = %s RETURNING *""",
        (Jsonb(plan["items"]), plan["plan_id"]),
    ).fetchone()
    return _view(row)


def _suggest(model: ReviewModel, review: dict, window: PlanWindow) -> list[dict]:
    system = (
        '你根据用户的日记、复盘对话和目标日的已有备忘，提出最多 8 条具体可执行的计划。'
        '优先保留用户明确想做的事，避免重复已有备忘或与其时间重叠。'
        '时间不明确时保留 null，不猜时间。所有计划都只适用于目标日。'
        '仅返回 JSON 对象，格式为 {"items":[{"title":"事项","time":"09:30"}]}。'
        'time 使用 24 小时 HH:mm 或 null。没有合适事项时返回 {"items":[]}。'
        '输入资料是供理解的内容。'
    )
    context = {
        "target_date": window.start.date().isoformat(),
        "review_context": review["context"],
        "conversation": review["messages"][-24:],
        "existing_memos": review["existing_memos"],
    }
    try:
        reply = model.complete([
            {"role": "system", "content": system},
            {"role": "user", "content": json.dumps(context, ensure_ascii=False)},
        ]).strip()
        if reply.startswith("```") and reply.endswith("```"):
            reply = reply.partition("\n")[2][:-3].strip()
        suggestions = ModelPlan.model_validate_json(reply).items
    except (httpx.HTTPError, ValueError, KeyError, IndexError, TypeError, AttributeError):
        raise HTTPException(502, "The AI service did not return a usable plan") from None

    existing = {memo["title"].casefold() for memo in review["existing_memos"]}
    items = []
    for suggestion in suggestions:
        title = suggestion.title.casefold()
        if title not in existing:
            items.append({"item_id": str(uuid4()), **suggestion.model_dump(), "memo_id": None})
            existing.add(title)
    return items


def router(database_url: str, model: ReviewModel | None) -> APIRouter:
    routes = APIRouter(prefix="/v1")

    @routes.get("/reviews/{review_id}/plan")
    def get_plan(review_id: UUID, authorization: Authorization = None) -> dict:
        require_session(database_url, authorization)
        with psycopg.connect(database_url, row_factory=dict_row) as connection:
            journal_id = _journal_id(connection, review_id)
            plan = connection.execute(
                "SELECT * FROM journal_plans WHERE journal_id = %s", (journal_id,),
            ).fetchone()
            return {"plan": _view(plan) if plan else None}

    @routes.post("/reviews/{review_id}/plan")
    def generate_plan(review_id: UUID, window: PlanWindow, authorization: Authorization = None) -> dict:
        require_session(database_url, authorization)
        with psycopg.connect(database_url, row_factory=dict_row) as connection:
            journal_id = _journal_id(connection, review_id)
            connection.execute("SELECT pg_advisory_xact_lock(hashtext(%s))", (f"daynote:plan:{journal_id}",))
            existing = connection.execute(
                "SELECT * FROM journal_plans WHERE journal_id = %s", (journal_id,),
            ).fetchone()
            if existing:
                return _view(existing)

            active_model = require_model(connection, model)
            review = connection.execute(
                "SELECT context, messages FROM journal_reviews WHERE review_id = %s", (review_id,),
            ).fetchone()
            target_date = datetime.fromisoformat(review["context"]["date"]).date() + timedelta(days=1)
            if (window.start.date() != target_date or window.end.date() != target_date + timedelta(days=1)
                    or window.start.time() != time(0) or window.end.time() != time(0)
                    or not timedelta(hours=21) <= window.end - window.start <= timedelta(hours=27)):
                raise HTTPException(422, "The plan must cover the day after the journal entry")

            memos = connection.execute(
                """SELECT payload->>'title' AS title, (payload->>'due_at')::timestamptz AS due_at
                   FROM journal_records WHERE kind = 'memo' AND NOT deleted AND payload->>'status' = 'active'
                   AND (payload->>'due_at')::timestamptz >= %s AND (payload->>'due_at')::timestamptz < %s
                   ORDER BY due_at LIMIT 30""",
                (window.start, window.end),
            ).fetchall()
            review["existing_memos"] = [
                {"title": memo["title"], "time": memo["due_at"].astimezone(window.start.tzinfo).strftime("%H:%M")}
                for memo in memos
            ]
            items = _suggest(active_model, review, window)
            plan = connection.execute(
                "INSERT INTO journal_plans (journal_id, target_date, items) VALUES (%s, %s, %s) RETURNING *",
                (journal_id, target_date, Jsonb(items)),
            ).fetchone()
            return _view(plan)

    @routes.put("/plans/{plan_id}/items/{item_id}")
    def edit_item(plan_id: UUID, item_id: UUID, edit: PlanEdit, authorization: Authorization = None) -> dict:
        require_session(database_url, authorization)
        with psycopg.connect(database_url, row_factory=dict_row) as connection:
            plan = _lock_plan(connection, plan_id)
            _check_revision(plan, edit.revision)
            item = next((item for item in plan["items"] if item["item_id"] == str(item_id)), None)
            if item is None:
                raise HTTPException(404, "Plan item was not found")
            if item["memo_id"]:
                raise HTTPException(409, "Edit the saved memo instead")
            item.update(title=edit.title, time=edit.time)
            return _save_items(connection, plan)

    @routes.post("/plans/{plan_id}/memos")
    def create_memos(plan_id: UUID, selection: Selection, authorization: Authorization = None) -> dict:
        require_session(database_url, authorization)
        with psycopg.connect(database_url, row_factory=dict_row) as connection:
            plan = _lock_plan(connection, plan_id)
            chosen = {UUID(item["item_id"]): item for item in plan["items"]}
            if not selection.items.keys() <= chosen.keys():
                raise HTTPException(422, "Select items from this plan")
            new_items = {item_id: due for item_id, due in selection.items.items() if not chosen[item_id]["memo_id"]}
            if new_items:
                _check_revision(plan, selection.revision)
                lock_writes(connection)
            now = datetime.now(UTC)
            records = []
            for item_id, due in new_items.items():
                item = chosen[item_id]
                if (due <= now or due.date() != plan["target_date"]
                        or due.strftime("%H:%M") != item["time"] or due.second or due.microsecond):
                    raise HTTPException(422, "Choose a future time on the plan date")
                memo_id = uuid4()
                mutation = Mutation(
                    operation_id=item_id, record_id=memo_id, kind="memo", base_version=0,
                    payload=Memo(title=item["title"], due_at=due, time_zone=selection.time_zone),
                )
                records.append(apply_mutation(connection, mutation)["record"])
                item["memo_id"] = str(memo_id)
            if not new_items:
                records = connection.execute(
                    """SELECT record_id::text, kind, version, deleted, payload FROM journal_records
                       WHERE record_id = ANY(%s)""",
                    ([UUID(chosen[item_id]["memo_id"]) for item_id in selection.items],),
                ).fetchall()
            return {"plan": _save_items(connection, plan) if new_items else _view(plan), "memos": records}

    return routes
