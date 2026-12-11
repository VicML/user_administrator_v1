import base64
from dataclasses import replace

import jwt
import pytest
from fastapi.testclient import TestClient

from app.main import create_app
from app.security.client_registry import OAuthClient


class MemoryClientRepository:
    def __init__(self, client):
        self.client = client

    def get(self, client_id):
        return self.client if self.client.client_id == client_id else None

    def create_if_absent(self, client):
        if self.client is not None:
            return False
        self.client = client
        return True

    def set_active(self, client_id, active):
        self.client = replace(self.client, active=active)


def make_client(scopes=("users:read",), active=True):
    from pwdlib import PasswordHash

    raw_secret = "test-client-secret"
    stored_client = OAuthClient(
        client_id="test-client",
        secret_hash=PasswordHash.recommended().hash(raw_secret),
        scopes=list(scopes),
        active=active,
    )
    repository = MemoryClientRepository(stored_client)
    app = create_app(
        client_repository=repository,
        token_signing_key="test-signing-key-that-is-at-least-32-bytes-long",
        token_issuer="test-api",
        token_audience="test-api",
    )
    basic = base64.b64encode(f"test-client:{raw_secret}".encode()).decode()
    return TestClient(app), {"Authorization": f"Basic {basic}"}


def test_client_credentials_issues_scoped_short_lived_jwt():
    client, headers = make_client()
    response = client.post(
        "/oauth/token",
        data={"grant_type": "client_credentials", "scope": "users:read"},
        headers=headers,
    )

    assert response.status_code == 200
    assert response.headers["cache-control"] == "no-store"
    assert response.headers["pragma"] == "no-cache"
    body = response.json()
    assert body["token_type"] == "Bearer"
    assert body["expires_in"] == 900
    claims = jwt.decode(
        body["access_token"],
        "test-signing-key-that-is-at-least-32-bytes-long",
        algorithms=["HS256"],
        issuer="test-api",
        audience="test-api",
    )
    assert claims["sub"] == "test-client"
    assert claims["scope"] == "users:read"
    assert claims["exp"] - claims["iat"] == 900
    client.close()


@pytest.mark.parametrize(
    ("credentials", "form", "status", "error"),
    [
        (
            "wrong-client:wrong-secret",
            {"grant_type": "client_credentials"},
            401,
            "invalid_client",
        ),
        (
            "test-client:test-client-secret",
            {"grant_type": "password"},
            400,
            "unsupported_grant_type",
        ),
        (
            "test-client:test-client-secret",
            {"grant_type": "client_credentials", "scope": "users:admin"},
            400,
            "invalid_scope",
        ),
    ],
)
def test_token_endpoint_oauth_errors(credentials, form, status, error):
    client, _ = make_client(scopes=("users:read",))
    basic = base64.b64encode(credentials.encode()).decode()
    response = client.post(
        "/oauth/token",
        data=form,
        headers={"Authorization": f"Basic {basic}"},
    )
    assert response.status_code == status
    assert response.json()["error"] == error
    assert response.headers["cache-control"] == "no-store"
    client.close()


def test_missing_client_credentials_returns_oauth_error():
    client, _ = make_client()
    response = client.post("/oauth/token", data={"grant_type": "client_credentials"})
    assert response.status_code == 401
    assert response.json()["error"] == "invalid_client"
    assert response.headers["www-authenticate"] == "Basic"
    client.close()
