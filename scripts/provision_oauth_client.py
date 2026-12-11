import argparse
import json
import os
from uuid import uuid4

from google.auth.credentials import AnonymousCredentials
from google.cloud import firestore

from app.repositories.firestore_oauth_client_repository import (
    FirestoreOAuthClientRepository,
)
from app.security.client_registry import ClientProvisioner


def main() -> None:
    parser = argparse.ArgumentParser(description="Provision a confidential API client")
    parser.add_argument("--client-id", default=None)
    parser.add_argument("--scope", action="append", required=True)
    args = parser.parse_args()

    project_id = os.getenv("GOOGLE_CLOUD_PROJECT")
    if not project_id:
        parser.error("GOOGLE_CLOUD_PROJECT must be set")

    credentials = (
        AnonymousCredentials() if os.getenv("FIRESTORE_EMULATOR_HOST") else None
    )
    client = firestore.Client(project=project_id, credentials=credentials)
    repository = FirestoreOAuthClientRepository(client)
    try:
        client_id = args.client_id or f"client_{uuid4().hex}"
        provisioned = ClientProvisioner(repository).provision(client_id, args.scope)
        result = {
            "client_id": provisioned.client_id,
            "scopes": provisioned.scopes,
            "created": provisioned.client_secret is not None,
        }
        if provisioned.client_secret:
            result["client_secret"] = provisioned.client_secret
        print(json.dumps(result))
    finally:
        repository.close()


if __name__ == "__main__":
    main()
