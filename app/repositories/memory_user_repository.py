from collections.abc import Callable
from datetime import UTC, datetime
from uuid import UUID, uuid4

from app.repositories.user_repository import DuplicateUsernameError
from app.schemas.user import UserCreate, UserPatch, UserRead


class MemoryUserRepository:
    """In-memory repository for local API tests and early development."""

    def __init__(self, clock: Callable[[], datetime] | None = None) -> None:
        self._users: dict[UUID, UserRead] = {}
        self._usernames: set[str] = set()
        self._clock = clock or (lambda: datetime.now(UTC))

    def create(self, user: UserCreate) -> UserRead:
        if user.username in self._usernames:
            raise DuplicateUsernameError(user.username)

        now = self._clock()
        record = UserRead(
            id=uuid4(),
            **user.model_dump(mode="json"),
            created_at=now,
            updated_at=now,
        )
        self._users[record.id] = record
        self._usernames.add(record.username)
        return record

    def get(self, user_id: UUID) -> UserRead | None:
        return self._users.get(user_id)

    def list(self, limit: int, after: tuple[str, UUID] | None) -> list[UserRead]:
        users = sorted(
            self._users.values(), key=lambda item: (item.created_at, item.id)
        )
        if after is not None:
            users = [
                user for user in users if (user.created_at.isoformat(), user.id) > after
            ]
        return users[:limit]

    def update(self, user_id: UUID, patch: UserPatch) -> UserRead | None:
        current = self._users.get(user_id)
        if current is None:
            return None

        changes = patch.model_dump(exclude_unset=True, mode="json")
        new_username = changes.get("username", current.username)
        if new_username != current.username and new_username in self._usernames:
            raise DuplicateUsernameError(new_username)

        updated = current.model_copy(update={**changes, "updated_at": self._clock()})
        if new_username != current.username:
            self._usernames.remove(current.username)
            self._usernames.add(new_username)
        self._users[user_id] = updated
        return updated

    def delete(self, user_id: UUID) -> bool:
        user = self._users.pop(user_id, None)
        if user is None:
            return False
        self._usernames.remove(user.username)
        return True
