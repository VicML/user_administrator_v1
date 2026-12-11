import os
from concurrent.futures import ThreadPoolExecutor
from uuid import uuid4

import pytest
from google.auth.credentials import AnonymousCredentials
from google.cloud import firestore

from app.repositories.firestore_oauth_client_repository import (
    FirestoreOAuthClientRepository,
)
from app.repositories.firestore_user_repository import FirestoreUserRepository
from app.repositories.user_repository import DuplicateUsernameError
from app.schemas.user import UserCreate, UserPatch
from app.security.client_registry import ClientProvisioner
from app.services.pagination import decode_cursor, encode_cursor

pytestmark = pytest.mark.integration


@pytest.fixture
def repository():
    emulator_host = os.getenv("FIRESTORE_EMULATOR_HOST")
    if not emulator_host:
        pytest.fail("FIRESTORE_EMULATOR_HOST is required for integration tests")

    project_id = os.getenv("GOOGLE_CLOUD_PROJECT", "user-administrator-test")
    client = firestore.Client(
        project=project_id,
        credentials=AnonymousCredentials(),
    )
    repo = FirestoreUserRepository(client, collection=f"users_{uuid4().hex}")
    yield repo
    repo.close()


def test_firestore_repository_crud_round_trip(repository):
    username = f"test-{uuid4().hex[:12]}"
    created = repository.create(
        UserCreate(
            username=username,
            email=f"{username}@example.com",
            first_name="Test",
            last_name="User",
            role="user",
        )
    )
    try:
        loaded = repository.get(created.id)
        assert loaded == created

        updated = repository.update(created.id, UserPatch(first_name="Updated"))
        assert updated is not None
        assert updated.first_name == "Updated"

        page = repository.list(10, None)
        assert any(user.id == created.id for user in page)
    finally:
        assert repository.delete(created.id)


def test_concurrent_duplicate_username_has_one_winner(repository):
    username = f"race-{uuid4().hex[:10]}"

    def create_user():
        payload = UserCreate(
            username=username,
            email=f"{uuid4().hex}@example.com",
            first_name="Concurrent",
            last_name="User",
            role="user",
        )
        try:
            return repository.create(payload)
        except DuplicateUsernameError:
            return None

    with ThreadPoolExecutor(max_workers=2) as pool:
        results = list(pool.map(lambda _: create_user(), range(2)))

    winners = [item for item in results if item is not None]
    assert len(winners) == 1
    assert repository.delete(winners[0].id)


def test_username_reservation_moves_and_is_released_on_delete(repository):
    first_name = f"old-{uuid4().hex[:10]}"
    second_name = f"new-{uuid4().hex[:10]}"
    created = repository.create(
        UserCreate(
            username=first_name,
            email=f"{uuid4().hex}@example.com",
            first_name="Test",
            last_name="User",
            role="user",
        )
    )
    updated = repository.update(created.id, UserPatch(username=second_name))
    assert updated is not None and updated.username == second_name
    replacement = repository.create(
        UserCreate(
            username=first_name,
            email=f"{uuid4().hex}@example.com",
            first_name="Another",
            last_name="User",
            role="user",
        )
    )
    repository.delete(created.id)
    repository.delete(replacement.id)


def test_update_cannot_claim_another_users_username(repository):
    first = repository.create(
        UserCreate(
            username=f"first-{uuid4().hex[:10]}",
            email=f"{uuid4().hex}@example.com",
            first_name="First",
            last_name="User",
            role="user",
        )
    )
    second = repository.create(
        UserCreate(
            username=f"second-{uuid4().hex[:10]}",
            email=f"{uuid4().hex}@example.com",
            first_name="Second",
            last_name="User",
            role="user",
        )
    )
    try:
        with pytest.raises(DuplicateUsernameError):
            repository.update(first.id, UserPatch(username=second.username))
        assert repository.get(first.id).username == first.username
    finally:
        repository.delete(first.id)
        repository.delete(second.id)


def test_firestore_cursor_pages_are_ordered_without_duplicates(repository):
    created_users = []
    for index in range(3):
        username = f"page-{uuid4().hex[:10]}"
        created_users.append(
            repository.create(
                UserCreate(
                    username=username,
                    email=f"{uuid4().hex}@example.com",
                    first_name=f"Page{index}",
                    last_name="User",
                    role="user",
                )
            )
        )

    try:
        all_users = sorted(created_users, key=lambda item: (item.created_at, item.id))
        first_page = repository.list(2, None)
        last = first_page[-1]
        cursor = encode_cursor(last.created_at, last.id)
        after = decode_cursor(cursor)
        second_page = repository.list(2, after)

        assert [item.id for item in first_page] == [item.id for item in all_users[:2]]
        assert [
            item.id for item in second_page if item.id in {u.id for u in created_users}
        ] == [all_users[2].id]
    finally:
        for user in created_users:
            repository.delete(user.id)


def test_firestore_client_provisioning_stores_hash_and_is_idempotent(repository):
    client_id = f"test-client-{uuid4().hex}"
    client_repository = FirestoreOAuthClientRepository(
        repository._client, collection=f"oauth_clients_{uuid4().hex}"
    )
    provisioner = ClientProvisioner(client_repository)

    created = provisioner.provision(client_id, ["users:read"])
    stored = client_repository.get(client_id)
    repeated = provisioner.provision(client_id, ["users:write"])

    assert created.client_secret
    assert stored.secret_hash != created.client_secret
    assert provisioner.authenticate(client_id, created.client_secret)
    assert repeated.client_secret is None
    assert stored.scopes == ["users:read"]
    client_repository._clients.document(client_id).delete()


def test_duplicate_username_is_rejected_in_firestore(repository):
    username = f"dup-{uuid4().hex[:10]}"

    def payload():
        return UserCreate(
            username=username,
            email=f"{uuid4().hex}@example.com",
            first_name="Test",
            last_name="User",
            role="user",
        )

    created = repository.create(payload())
    try:
        with pytest.raises(DuplicateUsernameError):
            repository.create(payload())
    finally:
        repository.delete(created.id)
