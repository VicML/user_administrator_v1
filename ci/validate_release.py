import argparse
import json
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from app.release_policy import ReleasePolicyError, release_target


def validate_release(tag: str, commit: str, environment: str) -> dict[str, str]:
    if not re.fullmatch(r"(?:[0-9a-f]{40}|[0-9a-f]{64})", commit):
        raise ValueError("COMMIT_SHA must be a full commit hash")
    try:
        expected_environment = release_target(tag)
    except ReleasePolicyError as error:
        raise ValueError(str(error)) from error
    if environment != expected_environment:
        raise ValueError(f"tag {tag} requires environment {expected_environment}")
    return {"tag": tag, "commit": commit, "environment": environment}


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("tag")
    parser.add_argument("commit")
    parser.add_argument("environment")
    args = parser.parse_args()
    try:
        result = validate_release(args.tag, args.commit, args.environment)
    except ValueError as error:
        parser.error(str(error))
    print(json.dumps(result))


if __name__ == "__main__":
    main()
