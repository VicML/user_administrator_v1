from typing import Annotated
from uuid import UUID

from fastapi import (
    APIRouter,
    Depends,
    HTTPException,
    Query,
    Request,
    Response,
    status,
)

from app.repositories.user_repository import (
    DuplicateUsernameError,
    UserRepository,
)
from app.schemas.user import UserCreate, UserPage, UserPatch, UserRead
from app.security.authorization import require_scopes
from app.services.pagination import InvalidCursorError, decode_cursor, encode_cursor

router = APIRouter(prefix="/api/v1/users", tags=["users"])


def get_user_repository(request: Request) -> UserRepository:
    return request.app.state.user_repository


RepositoryDep = Annotated[UserRepository, Depends(get_user_repository)]


@router.post("", response_model=UserRead, status_code=status.HTTP_201_CREATED)
def create_user(
    user: UserCreate,
    response: Response,
    repository: RepositoryDep,
    claims: Annotated[dict, Depends(require_scopes("users:write"))],
):
    if user.role == "admin" and "users:admin" not in claims["scope"].split():
        raise HTTPException(status_code=403, detail="users:admin scope is required")
    try:
        created = repository.create(user)
    except DuplicateUsernameError as exc:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Username already exists",
        ) from exc

    response.headers["Location"] = f"/api/v1/users/{created.id}"
    return created


@router.get("/{user_id}", response_model=UserRead)
def get_user(
    user_id: UUID,
    repository: RepositoryDep,
    _: Annotated[dict, Depends(require_scopes("users:read"))],
):
    user = repository.get(user_id)
    if user is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="User not found",
        )
    return user


@router.get("", response_model=UserPage)
def list_users(
    repository: RepositoryDep,
    _: Annotated[dict, Depends(require_scopes("users:read"))],
    limit: int = Query(default=20, ge=1, le=100),
    cursor: str | None = None,
):
    try:
        after = decode_cursor(cursor) if cursor else None
    except InvalidCursorError as exc:
        raise HTTPException(status_code=422, detail="Invalid cursor") from exc

    users = repository.list(limit + 1, after)
    has_more = len(users) > limit
    items = users[:limit]
    next_cursor = (
        encode_cursor(items[-1].created_at, items[-1].id)
        if has_more and items
        else None
    )
    return UserPage(items=items, next_cursor=next_cursor)


@router.patch("/{user_id}", response_model=UserRead)
def update_user(
    user_id: UUID,
    patch: UserPatch,
    repository: RepositoryDep,
    claims: Annotated[dict, Depends(require_scopes("users:write"))],
):
    if patch.role == "admin" and "users:admin" not in claims["scope"].split():
        raise HTTPException(status_code=403, detail="users:admin scope is required")
    try:
        user = repository.update(user_id, patch)
    except DuplicateUsernameError as exc:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Username already exists",
        ) from exc
    if user is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="User not found",
        )
    return user


@router.delete("/{user_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_user(
    user_id: UUID,
    repository: RepositoryDep,
    _: Annotated[dict, Depends(require_scopes("users:write"))],
) -> Response:
    if not repository.delete(user_id):
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="User not found",
        )
    return Response(status_code=status.HTTP_204_NO_CONTENT)
