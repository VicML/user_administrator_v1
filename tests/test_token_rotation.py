import jwt
import pytest

from app.services.token_issuer import TokenIssuer

OLD_KEY = "old-signing-key-that-is-definitely-32-bytes-long"
NEW_KEY = "new-signing-key-that-is-definitely-32-bytes-long"


def test_active_key_signs_token_and_rotated_keyring_verifies_both():
    old_issuer = TokenIssuer(
        None,
        issuer="rotation-test",
        audience="rotation-api",
        signing_keys={"2026-01": OLD_KEY},
        active_kid="2026-01",
    )
    old_token = old_issuer.issue("client-1", ["users:read"])
    assert jwt.get_unverified_header(old_token)["kid"] == "2026-01"

    rotated_issuer = TokenIssuer(
        None,
        issuer="rotation-test",
        audience="rotation-api",
        signing_keys={"2026-01": OLD_KEY, "2026-02": NEW_KEY},
        active_kid="2026-02",
    )
    new_token = rotated_issuer.issue("client-1", ["users:read"])

    assert jwt.get_unverified_header(new_token)["kid"] == "2026-02"
    assert rotated_issuer.verify(old_token)["sub"] == "client-1"
    assert rotated_issuer.verify(new_token)["sub"] == "client-1"


def test_retired_or_unknown_kid_is_rejected():
    old_issuer = TokenIssuer(
        None,
        issuer="rotation-test",
        audience="rotation-api",
        signing_keys={"old": OLD_KEY},
        active_kid="old",
    )
    old_token = old_issuer.issue("client-1", ["users:read"])
    current_issuer = TokenIssuer(
        None,
        issuer="rotation-test",
        audience="rotation-api",
        signing_keys={"new": NEW_KEY},
        active_kid="new",
    )
    assert current_issuer.verify(old_token) is None

    forged_header_token = jwt.encode(
        {
            "sub": "client-1",
            "iss": "rotation-test",
            "aud": "rotation-api",
            "iat": 1_900_000_000,
            "exp": 1_900_000_900,
            "jti": "unknown-kid",
            "scope": "users:read",
        },
        NEW_KEY,
        algorithm="HS256",
        headers={"kid": "unknown"},
    )
    assert current_issuer.verify(forged_header_token) is None


def test_signing_keyring_requires_valid_active_key_and_key_length():
    with pytest.raises(ValueError):
        TokenIssuer(
            None,
            issuer="rotation-test",
            audience="rotation-api",
            signing_keys={"old": OLD_KEY},
            active_kid="missing",
        )
    with pytest.raises(ValueError):
        TokenIssuer(
            None,
            issuer="rotation-test",
            audience="rotation-api",
            signing_keys={"short": "tiny"},
            active_kid="short",
        )
