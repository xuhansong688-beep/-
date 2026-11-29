from datetime import UTC, date
from typing import Annotated, Literal
from uuid import NAMESPACE_URL, UUID, uuid5
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

import psycopg
from fastapi import APIRouter, Header, HTTPException
from psycopg.rows import dict_row
from psycopg.types.json import Jsonb
from pydantic import AwareDatetime, BaseModel, ConfigDict, Field, field_validator, model_validator

from .auth import require_session
from .reminders import update_schedule

PAGE_SIZE = 100


def lock_writes(connection) -> None:
    # Serializing writers for the private account keeps cursors ordered by commit.
    connection.execute("SELECT pg_advisory_xact_lock(1920121102)")


def _utc_iso(value):
    return value.astimezone(UTC).isoformat().replace("+00:00", "Z")


class Memo(BaseModel):
    model_config = ConfigDict(extra="forbid")

    title: str = Field(min_length=1, max_length=1000)
    due_at: AwareDatetime | None = None
    time_zone: str = Field(min_length=1, max_length=64)
    status: Literal["active", "completed", "cancelled"] = "active"

    @field_validator("title")
    @classmethod
    def validate_title(cls, value: str) -> str:
        if not value.strip():
            raise ValueError("Title cannot be blank")
        return value.strip()

    @field_validator("time_zone")
    @classmethod
    def validate_time_zone(cls, value: str) -> str:
        try:
            ZoneInfo(value)
        except (ValueError, ZoneInfoNotFoundError):
            raise ValueError("Use an IANA time zone") from None
        return value


class JournalEntry(BaseModel):
    model_config = ConfigDict(extra="forbid")

    date: date
    text: str = Field(max_length=100_000)
    status: Literal["draft", "finished"]

    @model_validator(mode="after")
    def validate_finished_entry(self):
        if self.status == "finished" and not self.text.strip():
            raise ValueError("A finished journal entry cannot be empty")
        return self


class Mutation(BaseModel):
    operation_id: UUID
    record_id: UUID
    kind: Literal["memo", "journal"]
    base_version: int = Field(ge=0, lt=2**63 - 1)
    payload: Memo | JournalEntry | None = None
    delete: bool = False

    @model_validator(mode="after")
    def validate_payload(self):
        if self.delete == (self.payload is not None):
            raise ValueError("Provide a payload for edits and omit it for deletion")
        if self.kind == "journal":
            if not isinstance(self.payload, JournalEntry):
                raise ValueError("Provide the journal date, text and status")
            day_id = uuid5(NAMESPACE_URL, f"daynote:journal:{self.payload.date.isoformat()}")
            if self.record_id != day_id:
                raise ValueError("Journal record ID must match its date")
        elif isinstance(self.payload, JournalEntry):
            raise ValueError("Use the journal type for journal entries")
        return self


class SyncRequest(BaseModel):
    cursor: int = Field(ge=0, lt=2**63)
    mutations: list[Mutation] = Field(default_factory=list, max_length=PAGE_SIZE)


def apply_mutation(connection, mutation: Mutation) -> dict:
    submitted = mutation.model_dump(mode="json")
    receipt = connection.execute(
        "SELECT mutation, result FROM journal_operations WHERE operation_id = %s", (mutation.operation_id,)
    ).fetchone()
    if receipt is not None:
        if receipt["mutation"] != submitted:
            raise HTTPException(409, "An operation ID cannot be used for two edits")
        return receipt["result"]

    current = connection.execute(
        "SELECT record_id::text, kind, version, deleted, payload FROM journal_records WHERE record_id = %s",
        (mutation.record_id,),
    ).fetchone()
    version = current["version"] if current else 0
    result = {"operation_id": str(mutation.operation_id)}
    incompatible = current and (current["deleted"] or current["kind"] != mutation.kind)
    if version != mutation.base_version or incompatible or (not current and mutation.delete):
        result.update(status="conflict", record=current)
        if mutation.kind == "journal":
            result["candidate"] = {
                "record_id": str(mutation.record_id), "kind": mutation.kind, "version": mutation.base_version,
                "deleted": False, "payload": submitted["payload"],
            }
    else:
        payload = mutation.payload.model_dump(mode="json") if mutation.payload else None
        memo = mutation.payload if isinstance(mutation.payload, Memo) else None
        if memo and memo.due_at:
            payload["due_at"] = _utc_iso(memo.due_at)
        if memo and memo.status == "completed":
            previous = current["payload"] if current is not None else None
            if previous and previous.get("status") == "completed":
                completed_at = previous.get("completed_at")
            else:
                row = connection.execute("SELECT clock_timestamp() AS completed_at").fetchone()
                completed_at = _utc_iso(row["completed_at"])
            if completed_at is not None:
                payload["completed_at"] = completed_at
        record = {
            "record_id": str(mutation.record_id), "kind": mutation.kind, "version": version + 1,
            "deleted": mutation.delete, "payload": payload,
        }
        connection.execute(
            """INSERT INTO journal_records (record_id, kind, version, deleted, payload)
               VALUES (%s, %s, %s, %s, %s)
               ON CONFLICT (record_id) DO UPDATE
               SET version = EXCLUDED.version, deleted = EXCLUDED.deleted, payload = EXCLUDED.payload""",
            (mutation.record_id, mutation.kind, version + 1, mutation.delete, Jsonb(payload)),
        )
        connection.execute("INSERT INTO journal_changes (value) VALUES (%s)", (Jsonb(record),))
        if mutation.kind == "memo":
            due = memo.due_at if memo and memo.status == "active" else None
            update_schedule(connection, mutation.kind, mutation.record_id, due)
        result.update(status="applied", record=record)

    connection.execute(
        "INSERT INTO journal_operations (operation_id, mutation, result) VALUES (%s, %s, %s)",
        (mutation.operation_id, Jsonb(submitted), Jsonb(result)),
    )
    return result


def router(database_url: str) -> APIRouter:
    routes = APIRouter(prefix="/v1")

    @routes.post("/sync")
    def sync(request: SyncRequest, authorization: Annotated[str | None, Header()] = None) -> dict:
        require_session(database_url, authorization)
        with psycopg.connect(database_url, row_factory=dict_row) as connection:
            if request.mutations:
                lock_writes(connection)
            results = [apply_mutation(connection, mutation) for mutation in request.mutations]
            page = connection.execute(
                "SELECT cursor, value FROM journal_changes WHERE cursor > %s ORDER BY cursor LIMIT %s",
                (request.cursor, PAGE_SIZE + 1),
            ).fetchall()
            changes = page[:PAGE_SIZE]
            return {
                "cursor": changes[-1]["cursor"] if changes else request.cursor,
                "has_more": len(page) > PAGE_SIZE,
                "changes": [row["value"] for row in changes],
                "results": results,
            }

    return routes
