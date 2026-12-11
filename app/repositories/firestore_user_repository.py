import time
from datetime import UTC, datetime
from uuid import UUID, uuid4

from google.api_core.exceptions import GoogleAPICallError
from google.cloud import firestore

from app.repositories.user_repository import DuplicateUsernameError
from app.schemas.user import UserCreate, UserPatch, UserRead


class FirestoreUserRepository:
    """Firestore persistence adapter; authorization remains in the API layer."""

    def __init__(self, client: firestore.Client, collection: str = "users") -> None:
        self._client = client
        self._users = client.collection(collection)

    def close(self) -> None:
        self._client.close()

    def create(self, user: UserCreate) -> UserRead:
        user_id = uuid4()
        now = datetime.now(UTC)
        record = UserRead(
            id=user_id,
            **user.model_dump(mode="json"),
            created_at=now,
            updated_at=now,
        )
        data = record.model_dump(mode="python")
        data["id"] = str(user_id)
        data["email"] = str(record.email)
        user_ref = self._users.document(str(user_id))
        username_ref = self._client.collection("usernames").document(user.username)
        for attempt in range(5):
            transaction = self._client.transaction()

            @firestore.transactional
            def reserve_and_create(tx):
                reservation = next(tx.get(username_ref))
                if reservation.exists:
                    raise DuplicateUsernameError(user.username)
                tx.create(username_ref, {"user_id": str(user_id)})
                tx.create(user_ref, data)

            try:
                reserve_and_create(transaction)
                break
            except (GoogleAPICallError, ValueError):
                if username_ref.get().exists:
                    raise DuplicateUsernameError(user.username) from None
                if attempt == 4:
                    raise
                time.sleep(0.01 * (attempt + 1))
        return record

    def get(self, user_id: UUID) -> UserRead | None:
        snapshot = self._users.document(str(user_id)).get()
        if not snapshot.exists:
            return None
        return UserRead.model_validate(snapshot.to_dict())

    def list(self, limit: int, after: tuple[str, UUID] | None) -> list[UserRead]:
        query = self._users.order_by("created_at").order_by("id")
        if after is not None:
            created_at, user_id = after
            query = query.start_after(
                {"created_at": datetime.fromisoformat(created_at), "id": str(user_id)}
            )
        snapshots = query.limit(limit).stream()
        return [UserRead.model_validate(snapshot.to_dict()) for snapshot in snapshots]

    def update(self, user_id: UUID, patch: UserPatch) -> UserRead | None:
        reference = self._users.document(str(user_id))
        changes = patch.model_dump(exclude_unset=True, mode="json")
        transaction = self._client.transaction()
        reservations = self._client.collection("usernames")

        @firestore.transactional
        def update_transaction(tx):
            snapshot = next(tx.get(reference))
            if not snapshot.exists:
                return False
            current = snapshot.to_dict()
            old_username = current["username"]
            new_username = changes.get("username", old_username)
            new_reservation = None
            if new_username != old_username:
                new_reservation = reservations.document(new_username)
                reservation_snapshot = next(tx.get(new_reservation))
                if reservation_snapshot.exists:
                    raise DuplicateUsernameError(new_username)

            changes["updated_at"] = datetime.now(UTC)
            tx.update(reference, changes)
            if new_reservation is not None:
                tx.delete(reservations.document(old_username))
                tx.create(new_reservation, {"user_id": str(user_id)})
            return True

        try:
            updated = update_transaction(transaction)
        except (GoogleAPICallError, ValueError):
            new_username = changes.get("username")
            if new_username and reservations.document(new_username).get().exists:
                raise DuplicateUsernameError(new_username) from None
            raise
        if not updated:
            return None
        return self.get(user_id)

    def delete(self, user_id: UUID) -> bool:
        reference = self._users.document(str(user_id))
        reservations = self._client.collection("usernames")
        transaction = self._client.transaction()

        @firestore.transactional
        def delete_transaction(tx):
            snapshot = next(tx.get(reference))
            if not snapshot.exists:
                return False
            username = snapshot.to_dict()["username"]
            reservation = reservations.document(username)
            reservation_snapshot = next(tx.get(reservation))
            tx.delete(reference)
            owns_reservation = reservation_snapshot.exists and reservation_snapshot.get(
                "user_id"
            ) == str(user_id)
            if owns_reservation:
                tx.delete(reservation)
            return True

        return delete_transaction(transaction)
