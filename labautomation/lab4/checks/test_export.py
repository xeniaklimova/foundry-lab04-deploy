"""Distribution and configuration contracts; no Azure access."""

import ast
from pathlib import Path
import re
import subprocess
import tomllib

import yaml

ROOT = Path(__file__).resolve().parents[3]
LAB = ROOT / "labs" / "04-deploy"
SOURCE = LAB / "src" / "support_agent"


def test_patch_applies_and_preserves_hosting_entry_points():
    import main
    from test_routing import repaired_namespace

    subprocess.run(
        ["git", "apply", "--check", "--directory=labs/04-deploy",
         str(LAB / "workshop" / "solution.patch")],
        cwd=ROOT, check=True, capture_output=True, text=True,
    )
    repaired = repaired_namespace()
    assert set(repaired) >= {"create_agent", "INSTRUCTIONS", "create_server"}
    for name in ("classify", "create_server", "main"):
        original_code = getattr(main, name).__code__
        repaired_code = repaired[name].__code__
        assert repaired_code.co_code == original_code.co_code
        assert repaired_code.co_consts == original_code.co_consts


def test_exported_runtime_dependencies_and_modules_are_complete():
    manifest = tomllib.loads((SOURCE / "pyproject.toml").read_text())
    modules = manifest["tool"]["setuptools"]["py-modules"]
    assert set(modules) == {"main", "routing", "workflow", "egress_probe"}
    for module in modules:
        assert (SOURCE / f"{module}.py").is_file()
    for file in SOURCE.glob("*.py"):
        tree = ast.parse(file.read_text())
        for node in ast.walk(tree):
            if isinstance(node, ast.ImportFrom) and node.module in modules:
                assert (SOURCE / f"{node.module}.py").is_file()
    assert (SOURCE / "requirements.txt").read_text().splitlines() == [
        "agent-framework-core==1.26.0",
        "agent-framework-foundry==1.16.2",
        "agent-framework-foundry-hosting==1.0.0b261112",
        "azure-ai-projects==2.11.0",
        "azure-identity==1.27.0",
        "pydantic==2.14.4",
        "python-dotenv==1.2.4",
        "opentelemetry-api==1.45.2",
    ]


def test_source_allowlist_and_native_ignore_contract():
    expected = {
        "main.py", "routing.py", "workflow.py", "egress_probe.py",
        "requirements.txt", "pyproject.toml", ".agentignore", ".azdignore",
    }
    files = {path.name for path in SOURCE.iterdir()}
    assert files == expected
    for ignore in (".agentignore", ".azdignore"):
        patterns = (SOURCE / ignore).read_text().splitlines()
        assert {
            ".env", ".env.*", ".venv", "__pycache__", "*.egg-info",
            ".azure", ".git", ".foundry", ".agentserver", "artifacts",
            "*.log", "*.zip", "build", "dist",
        } <= set(patterns)
    config = yaml.safe_load((LAB / "azure.yaml").read_text())
    assert config["services"]["support-agent"]["project"] == "src/support_agent"
    assert config["services"]["support-agent"]["codeConfiguration"] == {
        "dependencyResolution": "remote_build",
        "entryPoint": "main.py",
        "runtime": "python_3_13",
    }
    assert "deployments" not in config["services"]["ai-project"]
    assert config["services"]["ai-project"]["monitoring"]["enabled"] is False


def test_values_are_blank_and_bound_to_the_actual_native_endpoint_key():
    for environment in ("dev", "test"):
        content = (LAB / f"{environment}.values.env.example").read_text()
        values = dict(line.split("=", 1) for line in content.splitlines()
                      if line and not line.startswith("#"))
        assert all(value == "" for value in values.values())
        assert "FOUNDRY_PROJECT_ENDPOINT" in values
        assert "AZURE_AI_PROJECT_ID" in values
        assert "RAI_POLICY_ID" in values
        assert "AZURE_AI_PROJECT_ENDPOINT" not in values
        assert "AZD_ALPHA_ENABLE_AGENTS_LONG_RUNNING" not in values
        assert "AZURE_DEV_USER_AGENT" not in values


def test_learner_assets_contain_no_assigned_state_or_local_paths():
    excluded = {".azure", ".venv", "__pycache__", ".pytest_cache"}
    for path in LAB.rglob("*"):
        if not path.is_file() or excluded.intersection(path.relative_to(LAB).parts):
            continue
        text = path.read_text(encoding="utf-8")
        assert not re.search(r"[A-Za-z]:[\\/](?:Users|home)[\\/]", text), path
        assert not re.search(
            r"/subscriptions/[0-9a-f]{8}-[0-9a-f-]{27,}/resourceGroups/", text,
            flags=re.IGNORECASE,
        ), path
        assert "InstrumentationKey=" not in text, path
        assert not re.search(r"(?i)(?:api[_-]?key|client_secret)\s*=\s*\S+", text), path
