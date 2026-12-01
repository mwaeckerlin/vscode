#!/usr/bin/env python3
"""Compose contract: docker-compose.yaml publishes the editor on the loopback
address unless BIND_ADDRESS names another one, PORT moves the host port, and
AUTH reaches the container with the default password; production.yaml runs
fix-access once.
Renders the file only, starts no container. --env-file /dev/null keeps a
local .env out of the measurement.

Usage: python3 tests/compose-contract.py
"""
import json
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
failures = 0


def report(name, ok, detail=""):
    global failures
    print(f"  {'PASS' if ok else 'FAIL'}  {name}" + ("" if ok else f": {detail}"))
    if not ok:
        failures += 1


def vscode(env):
    """The vscode service of docker-compose.yaml rendered with env alone, or the error."""
    full = {k: v for k, v in os.environ.items() if k not in ("BIND_ADDRESS", "PORT", "AUTH")}
    full.update(env)
    result = subprocess.run(
        ["docker", "compose", "-p", "vscode-compose-contract", "--env-file", "/dev/null", "-f", "docker-compose.yaml",
         "config", "--format", "json"], cwd=ROOT, env=full, capture_output=True, text=True)
    if result.returncode != 0:
        return {}, f"rc={result.returncode}: {result.stderr[-300:]}"
    return json.loads(result.stdout)["services"]["vscode"], ""


print("==> Compose contract")
for name, env, expected in (("compose_port_on_loopback", {}, ("127.0.0.1", "8080")),
                            ("compose_port_from_environment", {"BIND_ADDRESS": "0.0.0.0", "PORT": "9000"},
                             ("0.0.0.0", "9000"))):
    service, error = vscode(env)
    published = [(p.get("host_ip"), str(p.get("published"))) for p in service.get("ports", [])
                 if str(p.get("target")) == "8080"]
    report(name, published == [expected], error or published)

for name, env, expected in (("compose_auth_defaults_to_password", {}, "password"),
                            ("compose_passes_auth", {"AUTH": "none"}, "none")):
    service, error = vscode(env)
    auth = service.get("environment", {}).get("AUTH")
    report(name, auth == expected, error or auth)

# in production.yaml, Swarm restarts fix-access only when told so
full = {k: v for k, v in os.environ.items()}
full.update({"VSCODE_HOSTNAME": "code.example.org", "ACME_EMAIL": "ops@example.org"})
result = subprocess.run(
    ["docker", "compose", "-p", "vscode-compose-contract", "--env-file", "/dev/null", "-f", "production.yaml",
     "config", "--format", "json"], cwd=ROOT, env=full, capture_output=True, text=True)
restart = (json.loads(result.stdout)["services"]["fix-access"].get("deploy", {}).get("restart_policy", {})
           .get("condition") if result.returncode == 0 else result.stderr[-300:])
report("fix_access_runs_once", restart == "none", f"restart_policy condition {restart}")

print(f"==> Compose contract: {failures} failed")
sys.exit(1 if failures else 0)
