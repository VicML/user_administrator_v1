import json
import subprocess
from pathlib import Path

import pytest

from app.release_local import ReleaseError, release_local

COMMIT = "0123456789abcdef0123456789abcdef01234567"


def _git_result(
    command: list[str], dirty: bool = False
) -> subprocess.CompletedProcess[str]:
    if "status" in command:
        return subprocess.CompletedProcess(
            command, 0, " M app/main.py\n" if dirty else "", ""
        )
    if "rev-parse" in command:
        return subprocess.CompletedProcess(command, 0, f"{COMMIT}\n", "")
    return subprocess.CompletedProcess(command, 0, "", "")


def test_rejects_invalid_release_label_before_running_commands(tmp_path: Path):
    with pytest.raises(ReleaseError, match="release label"):
        release_local("main", "not-a-version", tmp_path, repo=tmp_path)


def test_rejects_dirty_worktree_before_building(tmp_path: Path, monkeypatch):
    commands: list[list[str]] = []

    def run(command, **kwargs):
        commands.append(command)
        return _git_result(command, dirty=True)

    monkeypatch.setattr("app.release_local.subprocess.run", run)
    with pytest.raises(ReleaseError, match="clean worktree"):
        release_local("main", "v1.2.3", tmp_path, repo=tmp_path)
    assert not any(command[0] == "docker" for command in commands)


def test_rejects_reference_that_does_not_resolve_to_commit(tmp_path: Path, monkeypatch):
    def run(command, **kwargs):
        if "status" in command:
            return subprocess.CompletedProcess(command, 0, "", "")
        return subprocess.CompletedProcess(command, 128, "", "unknown revision")

    monkeypatch.setattr("app.release_local.subprocess.run", run)
    with pytest.raises(ReleaseError, match="command failed"):
        release_local("missing-ref", "v1.2.3", tmp_path, repo=tmp_path)


def test_builds_once_and_reuses_artifact_for_same_commit(tmp_path: Path, monkeypatch):
    commands: list[list[str]] = []

    def run(command, **kwargs):
        commands.append(command)
        if command[0] == "git":
            return _git_result(command)
        if command[:2] == ["docker", "inspect"]:
            return subprocess.CompletedProcess(command, 0, "sha256:image-id\n", "")
        return subprocess.CompletedProcess(command, 0, "", "")

    monkeypatch.setattr("app.release_local.subprocess.run", run)
    first = release_local("main", "v1.2.3", tmp_path, repo=tmp_path)
    second = release_local("main", "v1.2.3", tmp_path, repo=tmp_path)

    assert {key: value for key, value in first.items() if key != "reused"} == {
        key: value for key, value in second.items() if key != "reused"
    }
    assert first["commit"] == COMMIT
    assert first["image_id"] == "sha256:image-id"
    assert first["reused"] is False
    assert second["reused"] is True
    assert sum(command[:2] == ["docker", "build"] for command in commands) == 1
    assert json.loads((tmp_path / "v1.2.3.json").read_text()) == {
        "release": "v1.2.3",
        "commit": COMMIT,
        "image": "user-admin:v1.2.3",
        "image_id": "sha256:image-id",
    }
