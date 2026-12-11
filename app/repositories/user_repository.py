from typing import Protocol
from uuid import UUID

from app.schemas.user import UserCreate, UserPatch, UserRead


class DuplicateUsernameError(Exception):
    """Raised when a username is already reserved."""


class UserRepository(Protocol):
    def create(self, user: UserCreate) -> UserRead: ...

    def get(self, user_id: UUID) -> UserRead | None: ...

    def list(self, limit: int, after: tuple[str, UUID] | None) -> list[UserRead]: ...

    def update(self, user_id: UUID, patch: UserPatch) -> UserRead | None: ...

    def delete(self, user_id: UUID) -> bool: ...
