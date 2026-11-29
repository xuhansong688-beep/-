import hashlib
import secrets
from dataclasses import dataclass

import psycopg
from argon2 import PasswordHasher
from argon2.exceptions import InvalidHashError, VerificationError
from fastapi import APIRouter, HTTPException
from pydantic import BaseModel, Field, SecretStr


@dataclass(frozen=True)
class Account:
    username: str
    password_hash: str


class Login(BaseModel):
    username: str = Field(min_length=1, max_length=254)
    password: SecretStr = Field(min_length=1, max_length=1024)


def _digest(token: str) -> str:
    return hashlib.sha256(token.encode()).hexdigest()


def require_session(database_url: str, authorization: str | None) -> None:
    scheme, _, token = (authorization or "").partition(" ")
    if scheme.lower() != "bearer" or len(token) != 43:
        raise HTTPException(401, "Sign in to continue", headers={"WWW-Authenticate": "Bearer"})
    with psycopg.connect(database_url) as connection:
        session = connection.execute(
            "SELECT 1 FROM journal_sessions WHERE token_digest = %s AND expires_at > now()",
            (_digest(token),),
        ).fetchone()
    if session is None:
        raise HTTPException(401, "Sign in to continue", headers={"WWW-Authenticate": "Bearer"})


def router(database_url: str, account: Account) -> APIRouter:
    routes = APIRouter(prefix="/v1")
    hasher = PasswordHasher()

    @routes.post("/session")
    def login(request: Login) -> dict[str, str]:
        try:
            hasher.verify(account.password_hash, request.password.get_secret_value())
        except (InvalidHashError, VerificationError):
            raise HTTPException(401, "Invalid sign-in details") from None
        if not secrets.compare_digest(account.username.encode(), request.username.encode()):
            raise HTTPException(401, "Invalid sign-in details")

        token = secrets.token_urlsafe(32)
        with psycopg.connect(database_url) as connection:
            connection.execute("DELETE FROM journal_sessions WHERE expires_at <= now()")
            connection.execute(
                "INSERT INTO journal_sessions VALUES (%s, now() + interval '30 days')",
                (_digest(token),),
            )
        return {"token": token}

    return routes
