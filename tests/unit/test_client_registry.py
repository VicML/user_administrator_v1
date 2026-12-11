from dataclasses import dataclass, replace

from app.security.client_registry import ClientProvisioner


@dataclass
class StoredClient:
    client_id: str
    secret_hash: str
    scopes: list[str]
    active: bool = True


class MemoryClientRepository:
    def __init__(self):
        self.clients = {}

    def get(self, client_id):
        return self.clients.get(client_id)

    def create_if_absent(self, client):
        if client.client_id in self.clients:
            return False
        self.clients[client.client_id] = client
        return True

    def set_active(self, client_id, active):
        self.clients[client_id] = replace(self.clients[client_id], active=active)


def test_provisioned_secret_is_hashed_and_authenticates():
    repository = MemoryClientRepository()
    provisioner = ClientProvisioner(repository)

    issued = provisioner.provision("challenge-client", ["users:read"])

    stored = repository.get("challenge-client")
    assert issued.client_secret
    assert issued.client_secret != stored.secret_hash
    assert provisioner.authenticate("challenge-client", issued.client_secret) is stored


def test_invalid_secret_and_inactive_client_do_not_authenticate():
    repository = MemoryClientRepository()
    provisioner = ClientProvisioner(repository)
    issued = provisioner.provision("challenge-client", ["users:read"])

    assert provisioner.authenticate("challenge-client", "wrong-secret") is None
    repository.set_active("challenge-client", False)
    assert provisioner.authenticate("challenge-client", issued.client_secret) is None


def test_reprovisioning_is_idempotent_and_does_not_rotate_secret():
    repository = MemoryClientRepository()
    provisioner = ClientProvisioner(repository)
    first = provisioner.provision("challenge-client", ["users:read"])

    second = provisioner.provision("challenge-client", ["users:write"])

    assert second.client_secret is None
    assert repository.get("challenge-client").scopes == ["users:read"]
    assert provisioner.authenticate("challenge-client", first.client_secret)
