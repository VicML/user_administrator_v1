import re

_RC_TAG = re.compile(
    r"^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)-rc\.([1-9][0-9]*)$"
)
_STABLE_TAG = re.compile(r"^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$")


class ReleasePolicyError(ValueError):
    pass


def release_target(tag: str) -> str:
    if _RC_TAG.fullmatch(tag):
        return "staging"
    if _STABLE_TAG.fullmatch(tag):
        return "prod"
    raise ReleasePolicyError("release tag must be vX.Y.Z or vX.Y.Z-rc.N")
