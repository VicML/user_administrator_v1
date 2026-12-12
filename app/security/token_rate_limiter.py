"""Shared application-level rate limiting for OAuth token issuance."""

from __future__ import annotations

import hashlib
import time
from threading import Lock
from typing import Protocol

from google.cloud import firestore


class TokenRateLimiter(Protocol):
    def consume(self, client_id: str) -> int | None:
        """Return retry-after seconds when limited; otherwise return None."""


class MemoryTokenRateLimiter:
    """Single-process limiter for local development and isolated tests."""

    def __init__(self, limit: int, window_seconds: int) -> None:
        self._limit = limit
        self._window_seconds = window_seconds
        self._windows: dict[str, tuple[int, int]] = {}
        self._lock = Lock()

    def consume(self, client_id: str) -> int | None:
        now = int(time.time())
        window_id = now // self._window_seconds
        retry_after = self._window_seconds - (now % self._window_seconds)
        with self._lock:
            previous_window, count = self._windows.get(client_id, (window_id, 0))
            if previous_window != window_id:
                count = 0
            if count >= self._limit:
                return retry_after
            self._windows[client_id] = (window_id, count + 1)
        return None


class FirestoreTokenRateLimiter:
    """Atomic fixed-window limiter shared by all Cloud Run instances."""

    def __init__(
        self,
        client: firestore.Client,
        limit: int,
        window_seconds: int,
        collection: str = "oauth_token_rate_limits",
    ) -> None:
        self._client = client
        self._collection = client.collection(collection)
        self._limit = limit
        self._window_seconds = window_seconds

    def close(self) -> None:
        self._client.close()

    def consume(self, client_id: str) -> int | None:
        now = int(time.time())
        window_id = now // self._window_seconds
        retry_after = self._window_seconds - (now % self._window_seconds)
        document_id = hashlib.sha256(client_id.encode("utf-8")).hexdigest()
        reference = self._collection.document(document_id)
        transaction = self._client.transaction()

        @firestore.transactional
        def update_window(transaction):
            snapshot = reference.get(transaction=transaction)
            data = snapshot.to_dict() if snapshot.exists else {}
            count = data.get("count", 0) if data.get("window_id") == window_id else 0
            if count >= self._limit:
                return False
            transaction.set(reference, {"window_id": window_id, "count": count + 1})
            return True

        return None if update_window(transaction) else retry_after
