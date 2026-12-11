from google.api_core.exceptions import AlreadyExists
from google.cloud import firestore

from app.security.client_registry import OAuthClient


class FirestoreOAuthClientRepository:
    def __init__(
        self, client: firestore.Client, collection: str = "oauth_clients"
    ) -> None:
        self._client = client
        self._clients = client.collection(collection)

    def get(self, client_id: str) -> OAuthClient | None:
        snapshot = self._clients.document(client_id).get()
        if not snapshot.exists:
            return None
        data = snapshot.to_dict()
        return OAuthClient(
            client_id=client_id,
            secret_hash=data["secret_hash"],
            scopes=data["scopes"],
            active=data["active"],
        )

    def create_if_absent(self, client: OAuthClient) -> bool:
        reference = self._clients.document(client.client_id)
        try:
            reference.create(
                {
                    "secret_hash": client.secret_hash,
                    "scopes": client.scopes,
                    "active": client.active,
                }
            )
        except AlreadyExists:
            return False
        return True

    def set_active(self, client_id: str, active: bool) -> None:
        self._clients.document(client_id).update({"active": active})

    def close(self) -> None:
        self._client.close()
