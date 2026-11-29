import logging
from dataclasses import dataclass
from datetime import datetime, timedelta
from typing import Annotated, Callable, Literal
from uuid import UUID

import psycopg
from fastapi import APIRouter, Header, Response
from psycopg.rows import dict_row
from pydantic import BaseModel, Field, field_validator

from .auth import require_session

logger = logging.getLogger(__name__)
Outcome = Literal["sent", "retry", "invalid_device", "failed", "uncertain"]
Environment = Literal["development", "production"]


@dataclass(frozen=True)
class Device:
    token: str
    environment: Environment


@dataclass(frozen=True)
class Notification:
    id: str
    kind: str
    record_id: str

    @property
    def payload(self) -> dict:
        return {
            "aps": {"alert": {"title": "日记与备忘", "body": "你有一条提醒。"}, "sound": "default"},
            "kind": self.kind,
            "record_id": self.record_id,
        }


class DeviceRegistration(BaseModel):
    token: Annotated[str, Field(min_length=2, max_length=512, pattern=r"^[0-9a-fA-F]+$")]
    environment: Environment

    @field_validator("token")
    @classmethod
    def complete_bytes(cls, value: str) -> str:
        if len(value) % 2:
            raise ValueError("Invalid APNs token")
        return value.lower()


def router(database_url: str) -> APIRouter:
    routes = APIRouter(prefix="/v1")

    @routes.put("/devices/{device_id}", status_code=204)
    def register(device_id: UUID, device: DeviceRegistration,
                 authorization: Annotated[str | None, Header()] = None) -> Response:
        require_session(database_url, authorization)
        with psycopg.connect(database_url) as connection:
            connection.execute(
                """INSERT INTO journal_push_device (device_id, token, environment) VALUES (%s, %s, %s)
                   ON CONFLICT (slot) DO UPDATE SET device_id = EXCLUDED.device_id,
                       token = EXCLUDED.token, environment = EXCLUDED.environment""",
                (device_id, device.token, device.environment),
            )
        return Response(status_code=204)

    @routes.delete("/devices/{device_id}", status_code=204)
    def unregister(device_id: UUID, authorization: Annotated[str | None, Header()] = None) -> Response:
        require_session(database_url, authorization)
        with psycopg.connect(database_url) as connection:
            connection.execute("DELETE FROM journal_push_device WHERE device_id = %s", (device_id,))
        return Response(status_code=204)

    return routes


def update_schedule(connection, kind: str, record_id: UUID, occurrence: datetime | None) -> None:
    connection.execute(
        """UPDATE journal_reminders SET state = 'cancelled'
           WHERE kind = %s AND record_id = %s AND state = 'pending'
               AND occurrence_at IS DISTINCT FROM %s::timestamptz""",
        (kind, record_id, occurrence),
    )
    if occurrence is None:
        return
    connection.execute(
        """INSERT INTO journal_reminders (kind, record_id, occurrence_at, next_attempt_at)
               SELECT %s, %s, %s::timestamptz, %s::timestamptz WHERE %s::timestamptz > now()
           ON CONFLICT (kind, record_id, occurrence_at) DO UPDATE
               SET state = 'pending', attempts = 0, next_attempt_at = EXCLUDED.next_attempt_at
               WHERE journal_reminders.state = 'cancelled'""",
        (kind, record_id, occurrence, occurrence, occurrence),
    )


def run_due_notifications(
    database_url: str, now: datetime, send: Callable[[Device, Notification], Outcome],
) -> int:
    delivered = 0
    for _ in range(50):
        with psycopg.connect(database_url, row_factory=dict_row) as connection:
            device = connection.execute("SELECT token, environment FROM journal_push_device").fetchone()
            if device is None:
                break
            minimum = now - timedelta(minutes=10)
            job = connection.execute(
                """SELECT * FROM journal_reminders WHERE state = 'pending'
                       AND next_attempt_at <= %s AND occurrence_at > %s
                   ORDER BY next_attempt_at, notification_id LIMIT 1 FOR UPDATE SKIP LOCKED""",
                (now, minimum),
            ).fetchone()
            if job is None:
                break
            notification = Notification(str(job["notification_id"]), job["kind"], str(job["record_id"]))
            result = send(Device(**device), notification)
            attempts = job["attempts"] + 1
            state = result if result in {"sent", "uncertain"} else "failed"
            next_attempt = now
            if result == "retry" and attempts < 3:
                state = "pending"
                next_attempt += timedelta(seconds=30 * attempts)
            if result != "sent":
                logger.warning("Notification %s: %s (attempt %s)", notification.id, result, attempts)
            if result == "invalid_device":
                connection.execute(
                    "DELETE FROM journal_push_device WHERE token = %s AND environment = %s",
                    (device["token"], device["environment"]),
                )
            connection.execute(
                "UPDATE journal_reminders SET state = %s, attempts = %s, next_attempt_at = %s WHERE notification_id = %s",
                (state, attempts, next_attempt, job["notification_id"]),
            )
            delivered += result == "sent"
    return delivered
