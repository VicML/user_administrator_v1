import secrets
from dataclasses import dataclass
from typing import Protocol

from pwdlib import PasswordHash

ALLOWED_SCOPES = frozenset({"users:read", "users:write", "users:admin"})


@dataclass(frozen=True)
class OAuthClient:
    client_id: str
    secret_hash: str
    scopes: list[str]
    active: bool = True


@dataclass(frozen=True)
class ProvisionedClient:
    client_id: str
    client_secret: str | None
    scopes: list[str]


class OAuthClientRepository(Protocol):
    def get(self, client_id: str) -> OAuthClient | None: ...

    def create_if_absent(self, client: OAuthClient) -> bool: ...


class ClientProvisioner:
    def __init__(self, repository: OAuthClientRepository) -> None:
        self._repository = repository
        self._password_hash = PasswordHash.recommended()

    def provision(self, client_id: str, scopes: list[str]) -> ProvisionedClient:
        normalized_scopes = sorted(set(scopes))
        unknown = set(normalized_scopes) - ALLOWED_SCOPES
        if unknown:
            raise ValueError(f"unsupported scopes: {', '.join(sorted(unknown))}")

        existing = self._repository.get(client_id)
        if existing is not None:
            return ProvisionedClient(client_id, None, existing.scopes)

        secret = secrets.token_urlsafe(32)
        client = OAuthClient(
            client_id=client_id,
            secret_hash=self._password_hash.hash(secret),
            scopes=normalized_scopes,
        )
        if self._repository.create_if_absent(client):
            return ProvisionedClient(client_id, secret, normalized_scopes)

        winner = self._repository.get(client_id)
        if winner is None:
            raise RuntimeError("client registration raced without a stored client")
        return ProvisionedClient(client_id, None, winner.scopes)

    def authenticate(self, client_id: str, client_secret: str) -> OAuthClient | None:
        client = self._repository.get(client_id)
        if client is None or not client.active:
            return None
        try:
            verified = self._password_hash.verify(client_secret, client.secret_hash)
        except (ValueError, TypeError):
            return None
        return client if verified else None

    def is_active(self, client_id: str) -> bool:
        client = self._repository.get(client_id)
        return client is not None and client.active
