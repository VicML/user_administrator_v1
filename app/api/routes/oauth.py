from typing import Annotated

from fastapi import APIRouter, Depends, Form, Request, Response, status
from fastapi.responses import JSONResponse
from fastapi.security import HTTPBasic, HTTPBasicCredentials

from app.security.client_registry import ClientProvisioner
from app.services.token_issuer import TokenIssuer

router = APIRouter(tags=["oauth"])
basic_auth = HTTPBasic(
    auto_error=False,
    description=(
        "Authenticates the OAuth client only when requesting a token from "
        "POST /oauth/token. Enter the client_id as username and client_secret "
        "as password. The returned access token must be authorized separately "
        "with the Bearer scheme for protected API routes."
    ),
)
BasicCredentials = Annotated[HTTPBasicCredentials | None, Depends(basic_auth)]


def oauth_error(error: str, status_code: int, challenge: str | None = None):
    headers = {"Cache-Control": "no-store", "Pragma": "no-cache"}
    if challenge:
        headers["WWW-Authenticate"] = challenge
    return JSONResponse(
        status_code=status_code,
        content={"error": error},
        headers=headers,
    )


@router.post(
    "/oauth/token",
    summary="Issue an OAuth access token",
    description=(
        "Uses the OAuth 2.0 client_credentials grant. Authenticate with HTTP "
        "Basic using the provisioned client_id and client_secret, and send "
        "grant_type=client_credentials plus the requested space-separated "
        "scopes as form data. For read-only access, enter the scope exactly "
        "as `users:read`; for create, update, and delete operations, enter it "
        "exactly as `users:write`. To request both, enter `users:read "
        "users:write` in the same scope field. The client must have each "
        "requested scope assigned. The response contains a short-lived JWT in "
        "access_token. Swagger UI does not transfer this response token to "
        "Bearer authorization automatically: copy access_token, open "
        "Authorize, and paste it into the Bearer scheme without the `Bearer ` "
        "prefix. Use only scopes assigned to the client."
    ),
)
def issue_token(
    request: Request,
    response: Response,
    credentials: BasicCredentials,
    grant_type: Annotated[str | None, Form()] = None,
    scope: Annotated[str, Form()] = "",
):
    if credentials is None:
        return oauth_error("invalid_client", status.HTTP_401_UNAUTHORIZED, "Basic")
    if grant_type != "client_credentials":
        return oauth_error("unsupported_grant_type", status.HTTP_400_BAD_REQUEST)

    provisioner: ClientProvisioner = request.app.state.client_provisioner
    client = provisioner.authenticate(credentials.username, credentials.password)
    if client is None:
        return oauth_error("invalid_client", status.HTTP_401_UNAUTHORIZED, "Basic")

    retry_after = request.app.state.token_rate_limiter.consume(client.client_id)
    if retry_after is not None:
        limited = oauth_error("slow_down", status.HTTP_429_TOO_MANY_REQUESTS)
        limited.headers["Retry-After"] = str(retry_after)
        return limited

    requested_scopes = set(scope.split()) if scope else set(client.scopes)
    if not requested_scopes.issubset(client.scopes):
        return oauth_error("invalid_scope", status.HTTP_400_BAD_REQUEST)

    token_issuer: TokenIssuer | None = request.app.state.token_issuer
    if token_issuer is None:
        return oauth_error("server_error", status.HTTP_503_SERVICE_UNAVAILABLE)

    response.headers["Cache-Control"] = "no-store"
    response.headers["Pragma"] = "no-cache"
    return {
        "access_token": token_issuer.issue(client.client_id, list(requested_scopes)),
        "token_type": "Bearer",
        "expires_in": token_issuer.lifetime_seconds,
        "scope": " ".join(sorted(requested_scopes)),
    }
