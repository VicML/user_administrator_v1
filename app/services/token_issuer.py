from datetime import UTC, datetime, timedelta
from uuid import uuid4

import jwt


class TokenIssuer:
    def __init__(
        self,
        signing_key: str | None,
        issuer: str,
        audience: str,
        lifetime_seconds: int = 900,
        signing_keys: dict[str, str] | None = None,
        active_kid: str | None = None,
    ) -> None:
        if signing_keys is None:
            if signing_key is None:
                raise ValueError("a signing key or keyring is required")
            active_kid = active_kid or "active"
            signing_keys = {active_kid: signing_key}
        if not signing_keys or not active_kid or active_kid not in signing_keys:
            raise ValueError("active_kid must reference a key in the signing keyring")
        if any(len(key.encode()) < 32 for key in signing_keys.values()):
            raise ValueError("each JWT signing key must contain at least 32 bytes")
        self._signing_keys = signing_keys.copy()
        self.active_kid = active_kid
        self.issuer = issuer
        self.audience = audience
        self.lifetime_seconds = lifetime_seconds

    def issue(self, client_id: str, scopes: list[str]) -> str:
        now = datetime.now(UTC)
        return jwt.encode(
            {
                "sub": client_id,
                "iss": self.issuer,
                "aud": self.audience,
                "iat": now,
                "exp": now + timedelta(seconds=self.lifetime_seconds),
                "jti": str(uuid4()),
                "scope": " ".join(sorted(scopes)),
            },
            self._signing_keys[self.active_kid],
            algorithm="HS256",
            headers={"kid": self.active_kid, "typ": "JWT"},
        )

    def verify(self, token: str) -> dict | None:
        try:
            header = jwt.get_unverified_header(token)
            kid = header.get("kid")
            if header.get("alg") != "HS256" or not isinstance(kid, str):
                return None
            signing_key = self._signing_keys.get(kid)
            if signing_key is None:
                return None
            claims = jwt.decode(
                token,
                signing_key,
                algorithms=["HS256"],
                issuer=self.issuer,
                audience=self.audience,
                options={
                    "require": ["sub", "iss", "aud", "iat", "exp", "jti", "scope"]
                },
            )
        except jwt.InvalidTokenError:
            return None
        if not isinstance(claims.get("sub"), str) or not claims["sub"]:
            return None
        if not isinstance(claims.get("scope"), str):
            return None
        if not isinstance(claims.get("jti"), str) or not claims["jti"]:
            return None
        return claims
