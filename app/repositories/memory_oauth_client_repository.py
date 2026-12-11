from app.security.client_registry import OAuthClient


class MemoryOAuthClientRepository:
    """Ephemeral client registry for local development without cloud config."""

    def __init__(self) -> None:
        self._clients: dict[str, OAuthClient] = {}

    def get(self, client_id: str) -> OAuthClient | None:
        return self._clients.get(client_id)

    def create_if_absent(self, client: OAuthClient) -> bool:
        if client.client_id in self._clients:
            return False
        self._clients[client.client_id] = client
        return True

    def set_active(self, client_id: str, active: bool) -> None:
        from dataclasses import replace

        self._clients[client_id] = replace(self._clients[client_id], active=active)
