import os
from dataclasses import dataclass

from fastapi import FastAPI

from . import ai, auth, plans, reminders, sync


@dataclass(frozen=True)
class Settings:
    database_url: str
    username: str
    password_hash: str


def create_app(settings: Settings, *, review_model: ai.ReviewModel | None = None) -> FastAPI:
    app = FastAPI(title="Daynote", docs_url=None, redoc_url=None, openapi_url=None)
    app.state.database_url = settings.database_url
    app.include_router(auth.router(settings.database_url, auth.Account(settings.username, settings.password_hash)))
    app.include_router(sync.router(settings.database_url))
    app.include_router(reminders.router(settings.database_url))
    app.include_router(ai.router(settings.database_url, review_model))
    app.include_router(plans.router(settings.database_url, review_model))
    return app


def from_environment() -> FastAPI:
    return create_app(Settings(
        database_url=os.environ["JOURNAL_DATABASE_URL"],
        username=os.environ["JOURNAL_USERNAME"],
        password_hash=os.environ["JOURNAL_PASSWORD_HASH"],
    ), review_model=ai.model_from_environment())
