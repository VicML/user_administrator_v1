import base64
from dataclasses import replace
from datetime import UTC, datetime, timedelta

import jwt
import pytest
from fastapi.testclient import TestClient
from pwdlib import PasswordHash

from app.main import create_app
from app.repositories.memory_oauth_client_repository import MemoryOAuthClientRepository
from app.security.client_registry import OAuthClient

JWT_KEY = "authorization-test-key-at-least-32-bytes-long"


class MutableClientRepository(MemoryOAuthClientRepository):
    pass


@pytest.fixture
def api():
    client_repository = MutableClientRepository()
    raw_secret = "authorization-client-secret"
    client_repository.create_if_absent(
        OAuthClient(
            client_id="auth-client",
            secret_hash=PasswordHash.recommended().hash(raw_secret),
            scopes=["users:read", "users:write", "users:admin"],
        )
    )
    app = create_app(
        client_repository=client_repository,
        token_signing_key=JWT_KEY,
        token_issuer="auth-test",
        token_audience="auth-test",
    )
    with TestClient(app) as client:
        basic = base64.b64encode(f"auth-client:{raw_secret}".encode()).decode()

        def token(scope="users:read users:write"):
            response = client.post(
                "/oauth/token",
                data={"grant_type": "client_credentials", "scope": scope},
                headers={"Authorization": f"Basic {basic}"},
            )
            return response.json().get("access_token")

        yield client, token, client_repository


def user_body(role="user"):
    return {
        "username": "auth.user",
        "email": "auth@example.com",
        "first_name": "Auth",
        "last_name": "User",
        "role": role,
    }


def test_user_routes_require_bearer_token(api):
    client, _, _ = api
    response = client.get("/api/v1/users")
    assert response.status_code == 401
    assert response.headers["www-authenticate"] == "Bearer"
    assert client.get("/health").status_code == 200


def test_read_scope_can_read_but_cannot_create(api):
    client, token, _ = api
    headers = {"Authorization": f"Bearer {token('users:read')}"}
    assert client.get("/api/v1/users", headers=headers).status_code == 200
    assert (
        client.post("/api/v1/users", json=user_body(), headers=headers).status_code
        == 403
    )


def test_write_scope_can_create_but_not_read(api):
    client, token, _ = api
    headers = {"Authorization": f"Bearer {token('users:write')}"}
    assert (
        client.post("/api/v1/users", json=user_body(), headers=headers).status_code
        == 201
    )
    assert client.get("/api/v1/users", headers=headers).status_code == 403


def test_admin_role_requires_users_admin_scope(api):
    client, token, _ = api
    headers = {"Authorization": f"Bearer {token('users:write')}"}
    response = client.post(
        "/api/v1/users", json=user_body(role="admin"), headers=headers
    )
    assert response.status_code == 403
    admin_headers = {"Authorization": f"Bearer {token('users:write users:admin')}"}
    assert (
        client.post(
            "/api/v1/users",
            json=user_body(role="admin"),
            headers=admin_headers,
        ).status_code
        == 201
    )


@pytest.mark.parametrize(
    "bad_token", ["malformed", "eyJhbGciOiJub25lIn0.eyJzdWIiOiJ4In0."]
)
def test_invalid_or_tampered_tokens_return_401(api, bad_token):
    client, _, _ = api
    response = client.get(
        "/api/v1/users", headers={"Authorization": f"Bearer {bad_token}"}
    )
    assert response.status_code == 401


def test_expired_token_returns_401(api):
    client, _, _ = api
    now = datetime.now(UTC)
    expired = jwt.encode(
        {
            "sub": "auth-client",
            "iss": "auth-test",
            "aud": "auth-test",
            "iat": now - timedelta(minutes=2),
            "exp": now - timedelta(minutes=1),
            "jti": "expired-token",
            "scope": "users:read",
        },
        JWT_KEY,
        algorithm="HS256",
        headers={"kid": "active"},
    )
    response = client.get(
        "/api/v1/users", headers={"Authorization": f"Bearer {expired}"}
    )
    assert response.status_code == 401


@pytest.mark.parametrize(
    "claims",
    [
        {
            "sub": "auth-client",
            "iss": "wrong-issuer",
            "aud": "auth-test",
            "iat": datetime.now(UTC),
            "exp": datetime.now(UTC) + timedelta(minutes=1),
            "jti": "wrong-issuer-token",
            "scope": "users:read",
        },
        {
            "sub": "auth-client",
            "iss": "auth-test",
            "aud": "wrong-audience",
            "iat": datetime.now(UTC),
            "exp": datetime.now(UTC) + timedelta(minutes=1),
            "jti": "wrong-audience-token",
            "scope": "users:read",
        },
        {"sub": "auth-client", "scope": "users:read"},
    ],
)
def test_wrong_issuer_audience_or_missing_claims_return_401(api, claims):
    client, _, _ = api
    token = jwt.encode(claims, JWT_KEY, algorithm="HS256", headers={"kid": "active"})
    response = client.get("/api/v1/users", headers={"Authorization": f"Bearer {token}"})
    assert response.status_code == 401


def test_deactivated_client_token_is_rejected(api):
    client, token, registry = api
    access_token = token()
    registry._clients["auth-client"] = replace(
        registry.get("auth-client"), active=False
    )
    response = client.get(
        "/api/v1/users", headers={"Authorization": f"Bearer {access_token}"}
    )
    assert response.status_code == 401
