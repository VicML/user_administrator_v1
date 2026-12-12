import os
import subprocess
from pathlib import Path

REPOSITORY_ROOT = Path(__file__).resolve().parents[2]
PREPARE_SCRIPT = REPOSITORY_ROOT / "scripts" / "prepare_gcp_project.sh"


def run_prepare_script(
    tmp_path: Path, billing_enabled: str
) -> subprocess.CompletedProcess[str]:
    fake_bin = tmp_path / "bin"
    fake_bin.mkdir()
    fake_gcloud = fake_bin / "gcloud"
    fake_gcloud.write_text(
        "#!/usr/bin/env bash\n"
        "if [[ \"$1 $2\" == 'auth list' ]]; then echo user@example.test; exit 0; fi\n"
        "if [[ \"$1 $2 $3\" == 'projects describe test-project' ]]; then echo test-project; exit 0; fi\n"
        "if [[ \"$1 $2 $3\" == 'billing projects describe' ]]; then "
        f"echo {billing_enabled}; exit 0; fi\n"
        "exit 0\n",
        encoding="utf-8",
    )
    fake_gcloud.chmod(0o755)
    env = os.environ | {
        "PATH": f"{fake_bin}:{os.environ['PATH']}",
        "GCP_PROJECT_ID": "test-project",
        "BOOTSTRAP_SERVICE_ACCOUNT": "bootstrap-deployer",
    }
    return subprocess.run(
        [str(PREPARE_SCRIPT)],
        input="n\n",
        capture_output=True,
        text=True,
        env=env,
        check=False,
    )


def test_billing_check_accepts_gcloud_title_case_true(tmp_path: Path) -> None:
    result = run_prepare_script(tmp_path, "True")

    assert "must have an active billing account linked" not in result.stderr
    assert "Cancelled; no changes applied." in result.stderr


def test_billing_check_rejects_false(tmp_path: Path) -> None:
    result = run_prepare_script(tmp_path, "False")

    assert result.returncode != 0
    assert "must have an active billing account linked" in result.stderr
