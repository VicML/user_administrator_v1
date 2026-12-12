import json
import os
import time
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from uuid import uuid4

from fastapi import FastAPI
from google.auth.credentials import AnonymousCredentials
from google.cloud import firestore

from app.api.routes.oauth import router as oauth_router
from app.api.routes.users import router as users_router
from app.observability.logging import configure_logging, trace_id_from_header
from app.repositories.firestore_oauth_client_repository import (
    FirestoreOAuthClientRepository,
)
from app.repositories.firestore_user_repository import FirestoreUserRepository
from app.repositories.memory_oauth_client_repository import MemoryOAuthClientRepository
from app.repositories.memory_user_repository import MemoryUserRepository
from app.repositories.user_repository import UserRepository
from app.security.client_registry import ClientProvisioner, OAuthClientRepository
from app.security.token_rate_limiter import (
    FirestoreTokenRateLimiter,
    MemoryTokenRateLimiter,
    TokenRateLimiter,
)
from app.services.token_issuer import TokenIssuer


def create_app(
    user_repository: UserRepository | None = None,
    client_repository: OAuthClientRepository | None = None,
    token_signing_key: str | None = None,
    token_issuer: str | None = None,
    token_audience: str | None = None,
    token_signing_keys: dict[str, str] | None = None,
    token_active_kid: str | None = None,
    token_rate_limiter: TokenRateLimiter | None = None,
) -> FastAPI:
    logger = configure_logging()
    project_id = os.getenv("GOOGLE_CLOUD_PROJECT")
    credentials = (
        AnonymousCredentials() if os.getenv("FIRESTORE_EMULATOR_HOST") else None
    )
    if user_repository is None:
        if project_id:
            client = firestore.Client(project=project_id, credentials=credentials)
            user_repository = FirestoreUserRepository(client)
        else:
            user_repository = MemoryUserRepository()
    if client_repository is None:
        if project_id:
            client = firestore.Client(project=project_id, credentials=credentials)
            client_repository = FirestoreOAuthClientRepository(client)
        else:
            client_repository = MemoryOAuthClientRepository()

    rate_limit = int(os.getenv("TOKEN_RATE_LIMIT_MAX_REQUESTS", "10"))
    rate_window = int(os.getenv("TOKEN_RATE_LIMIT_WINDOW_SECONDS", "60"))
    if rate_limit < 1 or rate_window < 1:
        raise ValueError("token rate limit and window must be positive integers")
    if token_rate_limiter is None:
        if project_id:
            limiter_client = firestore.Client(
                project=project_id, credentials=credentials
            )
            token_rate_limiter = FirestoreTokenRateLimiter(
                limiter_client, rate_limit, rate_window
            )
        else:
            token_rate_limiter = MemoryTokenRateLimiter(rate_limit, rate_window)

    signing_key = token_signing_key or os.getenv("JWT_SIGNING_KEY")
    keys_json = os.getenv("JWT_SIGNING_KEYS_JSON")
    if token_signing_keys is None and keys_json:
        parsed_keys = json.loads(keys_json)
        if not isinstance(parsed_keys, dict) or not all(
            isinstance(kid, str) and isinstance(key, str)
            for kid, key in parsed_keys.items()
        ):
            raise ValueError("JWT_SIGNING_KEYS_JSON must be a string-to-string object")
        token_signing_keys = parsed_keys
    active_kid = token_active_kid or os.getenv("JWT_ACTIVE_KID")
    issuer = token_issuer or os.getenv("JWT_ISSUER", "user-administrator")
    audience = token_audience or os.getenv("JWT_AUDIENCE", "user-administrator")
    issuer_service = (
        TokenIssuer(
            signing_key,
            issuer,
            audience,
            signing_keys=token_signing_keys,
            active_kid=active_kid,
        )
        if signing_key or token_signing_keys
        else None
    )

    @asynccontextmanager
    async def lifespan(app: FastAPI) -> AsyncIterator[None]:
        yield
        for repository in (
            app.state.user_repository,
            app.state.client_repository,
            app.state.token_rate_limiter,
        ):
            close = getattr(repository, "close", None)
            if close is not None:
                close()

    app = FastAPI(
        title="User Administration API",
        version="0.1.0",
        description=(
            "## Authentication in Swagger\n\n"
            "1. Call `POST /oauth/token` with the provisioned client credentials "
            "using HTTP Basic (client ID as username, client secret as password) "
            "and the `client_credentials` grant.\n"
            "2. Copy `access_token` from the response.\n"
            "3. Select **Authorize**, paste the token into the HTTP Bearer field "
            "without the `Bearer ` prefix, and authorize. Swagger UI will then "
            "send it as `Authorization: Bearer <token>` to protected routes.\n\n"
            "The token endpoint's HTTP Basic credentials are not automatically "
            "converted into Bearer authorization. Read operations require "
            "`users:read`; create, update, and delete require `users:write`. "
            "Assigning the `admin` role also requires `users:admin`."
        ),
        lifespan=lifespan,
    )
    app.state.user_repository = user_repository
    app.state.client_repository = client_repository
    app.state.client_provisioner = ClientProvisioner(client_repository)
    app.state.token_issuer = issuer_service
    app.state.token_rate_limiter = token_rate_limiter

    @app.middleware("http")
    async def log_http_request(request, call_next):
        request_id = str(uuid4())
        request.state.request_id = request_id
        started = time.perf_counter()
        status_code = 500
        try:
            response = await call_next(request)
            status_code = response.status_code
            response.headers["X-Request-ID"] = request_id
            return response
        except Exception:
            status_code = 500
            raise
        finally:
            route = request.scope.get("route")
            route_path = getattr(route, "path", "unmatched")
            severity = 40 if status_code >= 500 else 30 if status_code >= 400 else 20
            logger.log(
                severity,
                "HTTP request completed",
                extra={
                    "event": "http_request",
                    "request_id": request_id,
                    "method": request.method,
                    "route": route_path,
                    "status_code": status_code,
                    "duration_ms": round((time.perf_counter() - started) * 1000, 2),
                    "release": os.getenv("APP_VERSION", "local"),
                    "trace": trace_id_from_header(
                        request.headers.get("X-Cloud-Trace-Context")
                    ),
                },
            )

    @app.get("/health", tags=["health"])
    def health() -> dict[str, str]:
        return {"status": "ok"}

    app.include_router(users_router)
    app.include_router(oauth_router)
    return app


app = create_app()
