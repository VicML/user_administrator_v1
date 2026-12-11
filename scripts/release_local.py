import argparse
import json
from pathlib import Path

from app.release_local import ReleaseError, release_local


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Test and build an immutable local release from a Git commit"
    )
    parser.add_argument(
        "--ref", required=True, help="Git commit, branch, or existing tag"
    )
    parser.add_argument(
        "--release", required=True, help="Label, e.g. v1.2.3 or v1.2.3-rc.1"
    )
    parser.add_argument(
        "--artifact-dir",
        type=Path,
        default=Path.home() / ".cache/user-admin/releases",
    )
    args = parser.parse_args()
    repo = Path(__file__).resolve().parents[1]
    try:
        result = release_local(args.ref, args.release, args.artifact_dir, repo=repo)
    except ReleaseError as error:
        parser.error(str(error))
    print(json.dumps(result, sort_keys=True))


if __name__ == "__main__":
    main()
