import json
import os
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager

from fastapi import FastAPI
from google.auth.credentials import AnonymousCredentials
from google.cloud import firestore

from app.api.routes.oauth import router as oauth_router
from app.api.routes.users import router as users_router
from app.repositories.firestore_oauth_client_repository import (
    FirestoreOAuthClientRepository,
)
from app.repositories.firestore_user_repository import FirestoreUserRepository
from app.repositories.memory_oauth_client_repository import MemoryOAuthClientRepository
from app.repositories.memory_user_repository import MemoryUserRepository
from app.repositories.user_repository import UserRepository
from app.security.client_registry import ClientProvisioner, OAuthClientRepository
from app.services.token_issuer import TokenIssuer


def create_app(
    user_repository: UserRepository | None = None,
    client_repository: OAuthClientRepository | None = None,
    token_signing_key: str | None = None,
    token_issuer: str | None = None,
    token_audience: str | None = None,
    token_signing_keys: dict[str, str] | None = None,
    token_active_kid: str | None = None,
) -> FastAPI:
    project_id = os.getenv("GOOGLE_CLOUD_PROJECT")
    credentials = (
        AnonymousCredentials() if os.getenv("FIRESTORE_EMULATOR_HOST") else None
    )
    if user_repository is None:
        if project_id:
            client = firestore.Client(project=project_id, credentials=credentials)
            user_repository = FirestoreUserRepository(client)
        else:
            user_repository = MemoryUserRepository()
    if client_repository is None:
        if project_id:
            client = firestore.Client(project=project_id, credentials=credentials)
            client_repository = FirestoreOAuthClientRepository(client)
        else:
            client_repository = MemoryOAuthClientRepository()

    signing_key = token_signing_key or os.getenv("JWT_SIGNING_KEY")
    keys_json = os.getenv("JWT_SIGNING_KEYS_JSON")
    if token_signing_keys is None and keys_json:
        parsed_keys = json.loads(keys_json)
        if not isinstance(parsed_keys, dict) or not all(
            isinstance(kid, str) and isinstance(key, str)
            for kid, key in parsed_keys.items()
        ):
            raise ValueError("JWT_SIGNING_KEYS_JSON must be a string-to-string object")
        token_signing_keys = parsed_keys
    active_kid = token_active_kid or os.getenv("JWT_ACTIVE_KID")
    issuer = token_issuer or os.getenv("JWT_ISSUER", "user-administrator")
    audience = token_audience or os.getenv("JWT_AUDIENCE", "user-administrator")
    issuer_service = (
        TokenIssuer(
            signing_key,
            issuer,
            audience,
            signing_keys=token_signing_keys,
            active_kid=active_kid,
        )
        if signing_key or token_signing_keys
        else None
    )

    @asynccontextmanager
    async def lifespan(app: FastAPI) -> AsyncIterator[None]:
        yield
        for repository in (app.state.user_repository, app.state.client_repository):
            close = getattr(repository, "close", None)
            if close is not None:
                close()

    app = FastAPI(
        title="User Administration API",
        version="0.1.0",
        lifespan=lifespan,
    )
    app.state.user_repository = user_repository
    app.state.client_repository = client_repository
    app.state.client_provisioner = ClientProvisioner(client_repository)
    app.state.token_issuer = issuer_service

    @app.get("/health", tags=["health"])
    def health() -> dict[str, str]:
        return {"status": "ok"}

    app.include_router(users_router)
    app.include_router(oauth_router)
    return app


app = create_app()
