from typing import Annotated

from fastapi import Depends, HTTPException, Request
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer

from app.security.client_registry import ClientProvisioner
from app.services.token_issuer import TokenIssuer

bearer_auth = HTTPBearer(
    auto_error=False,
    description=(
        "Paste the JWT returned by POST /oauth/token. Swagger UI adds the "
        "`Bearer` prefix. The token's scopes authorize user API operations."
    ),
)
BearerCredentials = Annotated[
    HTTPAuthorizationCredentials | None,
    Depends(bearer_auth),
]


def unauthorized() -> HTTPException:
    return HTTPException(
        status_code=401,
        detail="Invalid or missing bearer token",
        headers={"WWW-Authenticate": "Bearer"},
    )


def get_current_claims(
    request: Request,
    credentials: BearerCredentials,
) -> dict:
    if credentials is None:
        raise unauthorized()
    issuer: TokenIssuer | None = request.app.state.token_issuer
    if issuer is None:
        raise HTTPException(status_code=503, detail="Token verification unavailable")
    claims = issuer.verify(credentials.credentials)
    if claims is None:
        raise unauthorized()
    provisioner: ClientProvisioner = request.app.state.client_provisioner
    if not provisioner.is_active(claims["sub"]):
        raise unauthorized()
    return claims


def require_scopes(*required_scopes: str):
    def check_scopes(claims: Annotated[dict, Depends(get_current_claims)]) -> dict:
        granted = set(claims["scope"].split())
        if not set(required_scopes).issubset(granted):
            raise HTTPException(status_code=403, detail="Insufficient scope")
        return claims

    return check_scopes
