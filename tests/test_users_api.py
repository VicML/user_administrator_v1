import base64

import pytest
from fastapi.testclient import TestClient

from app.main import create_app
from app.repositories.memory_oauth_client_repository import MemoryOAuthClientRepository
from app.repositories.memory_user_repository import MemoryUserRepository
from app.security.client_registry import ClientProvisioner


def make_client():
    clients = MemoryOAuthClientRepository()
    secret = (
        ClientProvisioner(clients)
        .provision("users-api-tests", ["users:read", "users:write", "users:admin"])
        .client_secret
    )
    app = create_app(
        user_repository=MemoryUserRepository(),
        client_repository=clients,
        token_signing_key="users-api-test-signing-key-at-least-32-bytes",
        token_issuer="users-api-tests",
        token_audience="users-api-tests",
    )
    client = TestClient(app)
    basic = base64.b64encode(f"users-api-tests:{secret}".encode()).decode()
    token = client.post(
        "/oauth/token",
        data={"grant_type": "client_credentials"},
        headers={"Authorization": f"Basic {basic}"},
    ).json()["access_token"]
    client.headers.update({"Authorization": f"Bearer {token}"})
    return client


def user_payload(username="jane.doe"):
    return {
        "username": username,
        "email": f"{username.replace('.', '')}@example.com",
        "first_name": "Jane",
        "last_name": "Doe",
        "role": "user",
    }


def test_create_user_returns_resource_location_and_server_fields():
    with make_client() as client:
        response = client.post("/api/v1/users", json=user_payload())

    assert response.status_code == 201
    body = response.json()
    assert response.headers["location"] == f"/api/v1/users/{body['id']}"
    assert body["username"] == "jane.doe"
    assert body["active"] is True
    assert body["created_at"] == body["updated_at"]


def test_get_user_returns_created_user():
    with make_client() as client:
        created = client.post("/api/v1/users", json=user_payload()).json()
        response = client.get(f"/api/v1/users/{created['id']}")

    assert response.status_code == 200
    assert response.json() == created


def test_get_user_with_unknown_uuid_returns_404():
    with make_client() as client:
        response = client.get("/api/v1/users/1b49bea9-cc63-40fd-a5c5-5d98e3c6460d")

    assert response.status_code == 404


def test_duplicate_username_returns_409():
    with make_client() as client:
        first = client.post("/api/v1/users", json=user_payload())
        second = client.post("/api/v1/users", json=user_payload("JANE.DOE"))

    assert first.status_code == 201
    assert second.status_code == 409


def test_list_users_returns_empty_page():
    with make_client() as client:
        response = client.get("/api/v1/users")

    assert response.status_code == 200
    assert response.json() == {"items": [], "next_cursor": None}


def test_list_users_paginates_without_gaps_or_duplicates():
    with make_client() as client:
        for username in ("userone", "usertwo", "userthree"):
            assert (
                client.post("/api/v1/users", json=user_payload(username)).status_code
                == 201
            )
        first = client.get("/api/v1/users", params={"limit": 2})
        cursor = first.json()["next_cursor"]
        second = client.get("/api/v1/users", params={"limit": 2, "cursor": cursor})

    assert first.status_code == second.status_code == 200
    assert len(first.json()["items"]) == 2
    assert len(second.json()["items"]) == 1
    ids = [item["id"] for page in (first, second) for item in page.json()["items"]]
    assert len(ids) == len(set(ids)) == 3
    assert second.json()["next_cursor"] is None


@pytest.mark.parametrize(
    "params", [{"limit": 0}, {"limit": 101}, {"cursor": "not-a-cursor"}]
)
def test_list_users_rejects_invalid_pagination(params):
    with make_client() as client:
        response = client.get("/api/v1/users", params=params)

    assert response.status_code == 422


def test_patch_user_updates_only_supplied_fields():
    with make_client() as client:
        created = client.post("/api/v1/users", json=user_payload()).json()
        response = client.patch(
            f"/api/v1/users/{created['id']}", json={"first_name": "Janet"}
        )

    assert response.status_code == 200
    assert response.json()["first_name"] == "Janet"
    assert response.json()["last_name"] == "Doe"
    assert response.json()["created_at"] == created["created_at"]
    assert response.json()["updated_at"] >= created["updated_at"]


def test_patch_user_returns_404_for_unknown_id():
    with make_client() as client:
        response = client.patch(
            "/api/v1/users/1b49bea9-cc63-40fd-a5c5-5d98e3c6460d",
            json={"first_name": "Janet"},
        )
    assert response.status_code == 404


def test_patch_username_conflict_returns_409():
    with make_client() as client:
        first = client.post("/api/v1/users", json=user_payload("firstuser")).json()
        client.post("/api/v1/users", json=user_payload("seconduser"))
        response = client.patch(
            f"/api/v1/users/{first['id']}", json={"username": "seconduser"}
        )
    assert response.status_code == 409


def test_delete_user_returns_204_and_then_404():
    with make_client() as client:
        created = client.post("/api/v1/users", json=user_payload()).json()
        deleted = client.delete(f"/api/v1/users/{created['id']}")
        missing = client.get(f"/api/v1/users/{created['id']}")

    assert deleted.status_code == 204
    assert deleted.content == b""
    assert missing.status_code == 404
