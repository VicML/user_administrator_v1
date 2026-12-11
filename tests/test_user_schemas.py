from uuid import UUID

import pytest
from pydantic import ValidationError

from app.schemas.user import UserCreate, UserPatch, UserRead


def test_user_create_normalizes_username_and_email():
    user = UserCreate(
        username="  Jane.Doe  ",
        email="JANE@EXAMPLE.COM",
        first_name="Jane",
        last_name="Doe",
        role="user",
    )

    assert user.username == "jane.doe"
    assert str(user.email) == "jane@example.com"
    assert user.active is True


@pytest.mark.parametrize(
    "changes",
    [
        {"username": "  "},
        {"username": "bad user"},
        {"username": "bad/name"},
        {"email": "not-an-email"},
        {"role": "superuser"},
        {"first_name": "x" * 101},
        {"id": "client-controlled"},
        {"created_at": "2020-01-01T00:00:00Z"},
    ],
)
def test_user_create_rejects_invalid_or_server_owned_fields(changes):
    data = {
        "username": "janedoe",
        "email": "jane@example.com",
        "first_name": "Jane",
        "last_name": "Doe",
        "role": "user",
    }
    data.update(changes)

    with pytest.raises(ValidationError):
        UserCreate.model_validate(data)


def test_user_patch_requires_at_least_one_non_null_field():
    with pytest.raises(ValidationError):
        UserPatch.model_validate({})

    with pytest.raises(ValidationError):
        UserPatch.model_validate({"first_name": None})


def test_user_patch_preserves_omitted_fields_and_rejects_extra_fields():
    patch = UserPatch.model_validate({"first_name": "Janet"})
    assert patch.model_dump(exclude_unset=True) == {"first_name": "Janet"}

    with pytest.raises(ValidationError):
        UserPatch.model_validate({"active": False, "created_at": "2020-01-01"})


def test_user_read_exposes_server_managed_fields():
    user = UserRead.model_validate(
        {
            "id": "1b49bea9-cc63-40fd-a5c5-5d98e3c6460d",
            "username": "janedoe",
            "email": "jane@example.com",
            "first_name": "Jane",
            "last_name": "Doe",
            "role": "user",
            "active": True,
            "created_at": "2026-01-01T00:00:00Z",
            "updated_at": "2026-01-01T00:00:00Z",
        }
    )
    assert user.id == UUID("1b49bea9-cc63-40fd-a5c5-5d98e3c6460d")
