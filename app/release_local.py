import json
import re
import subprocess
import tempfile
from pathlib import Path
from typing import Any

_RELEASE_LABEL = re.compile(r"^v\d+\.\d+\.\d+(?:-rc\.\d+)?$")


class ReleaseError(RuntimeError):
    pass


def _run(command: list[str], *, cwd: Path) -> subprocess.CompletedProcess[str]:
    result = subprocess.run(
        command, check=False, cwd=cwd, capture_output=True, text=True
    )
    if result.returncode:
        detail = result.stderr.strip() or result.stdout.strip()
        raise ReleaseError(f"command failed ({' '.join(command)}): {detail}")
    return result


def release_local(
    reference: str,
    release: str,
    artifact_dir: Path,
    *,
    repo: Path,
) -> dict[str, Any]:
    if not _RELEASE_LABEL.fullmatch(release):
        raise ReleaseError("release label must match vMAJOR.MINOR.PATCH[-rc.N]")

    status = _run(
        ["git", "status", "--porcelain", "--untracked-files=normal"], cwd=repo
    )
    if status.stdout.strip():
        raise ReleaseError("release requires a clean worktree")

    resolved = _run(
        ["git", "rev-parse", "--verify", "--end-of-options", f"{reference}^{{commit}}"],
        cwd=repo,
    ).stdout.strip()
    if not re.fullmatch(r"(?:[0-9a-f]{40}|[0-9a-f]{64})", resolved):
        raise ReleaseError("reference did not resolve to a full commit hash")

    artifact_dir.mkdir(parents=True, exist_ok=True)
    manifest_path = artifact_dir / f"{release}.json"
    image = f"user-admin:{release}"
    if manifest_path.exists():
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        if manifest.get("commit") != resolved:
            raise ReleaseError("release label is already assigned to another commit")
        inspected = subprocess.run(
            ["docker", "inspect", "--format={{.Id}}", image],
            cwd=repo,
            capture_output=True,
            text=True,
            check=False,
        )
        if inspected.returncode or inspected.stdout.strip() != manifest.get("image_id"):
            raise ReleaseError("previous local image artifact is missing or changed")
        return {**manifest, "reused": True}

    worktree_path = None
    try:
        with tempfile.TemporaryDirectory(prefix="release-") as temporary:
            worktree_path = Path(temporary) / "source"
            _run(
                ["git", "worktree", "add", "--detach", str(worktree_path), resolved],
                cwd=repo,
            )
            _run(
                ["uv", "run", "--project", str(worktree_path), "pytest", "-q"], cwd=repo
            )
            _run(
                [
                    "docker",
                    "build",
                    "--tag",
                    image,
                    "--label",
                    f"org.opencontainers.image.revision={resolved}",
                    str(worktree_path),
                ],
                cwd=repo,
            )
            image_id = _run(
                ["docker", "inspect", "--format={{.Id}}", image], cwd=repo
            ).stdout.strip()
            manifest = {
                "release": release,
                "commit": resolved,
                "image": image,
                "image_id": image_id,
            }
            temporary_manifest = manifest_path.with_suffix(".tmp")
            temporary_manifest.write_text(
                json.dumps(manifest, sort_keys=True) + "\n", encoding="utf-8"
            )
            temporary_manifest.replace(manifest_path)
            return {**manifest, "reused": False}
    finally:
        if worktree_path is not None:
            subprocess.run(
                ["git", "worktree", "remove", "--force", str(worktree_path)],
                cwd=repo,
                capture_output=True,
                text=True,
                check=False,
            )
