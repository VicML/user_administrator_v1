import os
from uuid import uuid4

import pytest
from httpx import BasicAuth, Client

pytestmark = pytest.mark.integration


def test_container_authenticates_and_completes_user_crud():
    base_url = os.getenv("API_URL")
    client_id = os.getenv("CLIENT_ID")
    client_secret = os.getenv("CLIENT_SECRET")
    if not all((base_url, client_id, client_secret)):
        pytest.fail(
            "API_URL, CLIENT_ID and CLIENT_SECRET are required"
        )

    with Client(base_url=base_url, timeout=10) as client:
        health = client.get("/health")
        assert health.status_code == 200
        token_response = client.post(
            "/oauth/token",
            data={
                "grant_type": "client_credentials",
                "scope": "users:read users:write",
            },
            auth=BasicAuth(client_id, client_secret),
        )
        assert token_response.status_code == 200
        token = token_response.json()["access_token"]
        headers = {"Authorization": f"Bearer {token}"}

        username = f"smoke-{uuid4().hex[:12]}"
        created = client.post(
            "/api/v1/users",
            json={
                "username": username,
                "email": f"{username}@example.com",
                "first_name": "Smoke",
                "last_name": "Test",
                "role": "user",
            },
            headers=headers,
        )
        assert created.status_code == 201
        user_id = created.json()["id"]
        assert (
            client.get(f"/api/v1/users/{user_id}", headers=headers).status_code == 200
        )
        assert (
            client.delete(f"/api/v1/users/{user_id}", headers=headers).status_code
            == 204
        )
