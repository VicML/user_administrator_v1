import base64
import json
from datetime import datetime
from uuid import UUID


class InvalidCursorError(ValueError):
    """Raised when an opaque page cursor is malformed."""


def encode_cursor(created_at: datetime, user_id: UUID) -> str:
    payload = json.dumps([created_at.isoformat(), str(user_id)], separators=(",", ":"))
    return base64.urlsafe_b64encode(payload.encode()).decode().rstrip("=")


def decode_cursor(cursor: str) -> tuple[str, UUID]:
    try:
        padded = cursor + "=" * (-len(cursor) % 4)
        created_at, user_id = json.loads(base64.urlsafe_b64decode(padded).decode())
        datetime.fromisoformat(created_at)
        return created_at, UUID(user_id)
    except (ValueError, TypeError, json.JSONDecodeError) as exc:
        raise InvalidCursorError from exc
