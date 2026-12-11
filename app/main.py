import os
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager

from fastapi import FastAPI
from google.auth.credentials import AnonymousCredentials
from google.cloud import firestore

from app.api.routes.users import router as users_router
from app.repositories.firestore_user_repository import FirestoreUserRepository
from app.repositories.memory_user_repository import MemoryUserRepository
from app.repositories.user_repository import UserRepository


def create_app(user_repository: UserRepository | None = None) -> FastAPI:
    if user_repository is None:
        project_id = os.getenv("GOOGLE_CLOUD_PROJECT")
        if project_id:
            credentials = (
                AnonymousCredentials() if os.getenv("FIRESTORE_EMULATOR_HOST") else None
            )
            client = firestore.Client(project=project_id, credentials=credentials)
            user_repository = FirestoreUserRepository(client)
        else:
            user_repository = MemoryUserRepository()

    @asynccontextmanager
    async def lifespan(app: FastAPI) -> AsyncIterator[None]:
        yield
        close = getattr(app.state.user_repository, "close", None)
        if close is not None:
            close()

    app = FastAPI(
        title="User Administration API",
        version="0.1.0",
        lifespan=lifespan,
    )
    app.state.user_repository = user_repository

    @app.get("/health", tags=["health"])
    def health() -> dict[str, str]:
        return {"status": "ok"}

    app.include_router(users_router)
    return app


app = create_app()
