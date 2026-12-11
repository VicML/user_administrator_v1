from fastapi import FastAPI

from app.api.routes.users import router as users_router
from app.repositories.memory_user_repository import MemoryUserRepository
from app.repositories.user_repository import UserRepository


def create_app(user_repository: UserRepository | None = None) -> FastAPI:
    app = FastAPI(title="User Administration API", version="0.1.0")
    app.state.user_repository = user_repository or MemoryUserRepository()

    @app.get("/health", tags=["health"])
    def health() -> dict[str, str]:
        return {"status": "ok"}

    app.include_router(users_router)
    return app


app = create_app()
