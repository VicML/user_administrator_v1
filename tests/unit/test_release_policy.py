import pytest

from app.release_policy import ReleasePolicyError, release_target
from ci.validate_release import validate_release


@pytest.mark.parametrize(
    ("tag", "expected_environment"),
    [
        ("v1.0.0-rc.1", "staging"),
        ("v0.1.0-rc.2", "staging"),
        ("v1.0.0", "prod"),
    ],
)
def test_release_tag_selects_target_environment(tag, expected_environment):
    assert release_target(tag) == expected_environment


@pytest.mark.parametrize("tag", ["1.0.0", "v01.0.0", "v1.0.0-rc.0", "v1.0.0-rc.01"])
def test_release_target_rejects_invalid_tags(tag):
    with pytest.raises(ReleasePolicyError):
        release_target(tag)


def test_release_validator_accepts_rc_tag_for_staging():
    result = validate_release("v1.0.0-rc.1", "a" * 40, "staging")

    assert result == {
        "tag": "v1.0.0-rc.1",
        "commit": "a" * 40,
        "environment": "staging",
    }


def test_release_validator_rejects_tag_for_wrong_environment():
    with pytest.raises(ValueError, match="requires environment staging"):
        validate_release("v1.0.0-rc.1", "a" * 40, "prod")
