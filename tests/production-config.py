#!/usr/bin/env python3
"""Production contract: VSCODE_HOSTNAME and ACME_EMAIL reach the
configuration Kong loads from production.yaml, and both are required; the
write access to the volume works as in docker-compose.yaml.

Usage: python3 tests/production-config.py
"""
import hashlib
import json
import os
import re
import signal
import subprocess
import sys
import time
import urllib.error
import urllib.request
import uuid


def interrupted(number, _frame):
    """TERM and INT end the script through its `finally`, which removes its containers."""
    sys.exit(128 + number)


signal.signal(signal.SIGTERM, interrupted)
signal.signal(signal.SIGINT, interrupted)

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OWNER = hashlib.sha256(os.path.realpath(ROOT).encode()).hexdigest()[:8]
# this invocation of the script; a signal between the creation of a container
# and its id leaves the container known only by this label
RUN = uuid.uuid4().hex
# the run of the machine queue and the owner, as on the containers of tests/stack.sh
LABELS = ["--label", f"claude.machine-run={os.environ.get('PACTA_LOCK_HOLDER_MACHINE', '')}",
          "--label", f"vscode.e2e-owner={OWNER}",
          "--label", f"vscode.production-run={RUN}"]
# the containers of this script, each the 64-digit id that docker run printed
CONTAINERS = []
ID = re.compile(r"[0-9a-f]{64}")
failures = 0


def report(name, ok, detail=""):
    global failures
    print(f"  {'PASS' if ok else 'FAIL'}  {name}" + ("" if ok else f": {detail}"))
    if not ok:
        failures += 1


def render(env, compose="production.yaml"):
    full = {k: v for k, v in os.environ.items() if k not in ("VSCODE_HOSTNAME", "ACME_EMAIL")}
    full.update(env)
    return subprocess.run(
        ["docker", "compose", "-p", "vscode-production-config", "-f", compose, "config", "--format", "json"],
        cwd=ROOT, env=full, capture_output=True, text=True)


def mounts(service):
    return sorted((v.get("source"), v.get("target")) for v in service.get("volumes", []))


def remove():
    """Remove every container of this invocation by its id: the ids docker run printed and the
    ids the label of the invocation lists; a listing or a removal that fails is a failure."""
    # a further TERM or INT does not end the removal
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
    signal.signal(signal.SIGINT, signal.SIG_IGN)
    listing = subprocess.run(["docker", "ps", "-a", "--no-trunc", "--quiet", "--filter", f"label=vscode.production-run={RUN}"],
                             capture_output=True, text=True)
    if listing.returncode != 0:
        report("containers_listed", False, f"the containers of the run {RUN} could not be listed: {listing.stderr.strip()}")
    else:
        for line in listing.stdout.splitlines():
            if ID.fullmatch(line):
                if line not in CONTAINERS:
                    CONTAINERS.append(line)
            elif line.strip():
                report("containers_listed", False, f"the listing of the run {RUN} printed a line that is no container id: {line}")
    while CONTAINERS:
        container = CONTAINERS.pop()
        result = subprocess.run(["docker", "rm", "-fv", container], capture_output=True, text=True)
        if result.returncode != 0:
            report("container_removed", False, f"the container {container} could not be removed: {result.stderr.strip()}")


def start_gateway(env):
    """Start the gateway of production.yaml with the rendered environment, return the admin URL or the logs."""
    result = render(env)
    if result.returncode != 0:
        return None, result.stderr
    gateway = json.loads(result.stdout)["services"]["gateway"]
    cmd = ["docker", "run", "-d", *LABELS, "-p", "127.0.0.1::8001",
           "--tmpfs", "/var/run/kong", "--tmpfs", "/tmp"]
    for key, value in gateway["environment"].items():
        if value is not None:
            cmd += ["-e", f"{key}={value}"]
    cmd.append(gateway["image"])
    run = subprocess.run(cmd, capture_output=True, text=True)
    if run.returncode != 0:
        return None, run.stderr
    # only the id on the last line of the output is the container of this run
    container = run.stdout.strip().splitlines()[-1] if run.stdout.strip() else ""
    if not ID.fullmatch(container):
        return None, f"docker run printed no container id: {run.stdout}"
    CONTAINERS.append(container)
    port = subprocess.run(["docker", "port", container, "8001"], capture_output=True, text=True).stdout.strip()
    url = "http://" + port.splitlines()[0] if port else None
    for _ in range(90):
        try:
            with urllib.request.urlopen(url + "/status", timeout=2):
                return url, ""
        except urllib.error.HTTPError as error:
            # closed, since Python 3.15 reports an HTTPError left open as a ResourceWarning
            error.close()
            time.sleep(1)
        except Exception:
            time.sleep(1)
    logs = subprocess.run(["docker", "logs", container], capture_output=True, text=True)
    return None, logs.stdout + logs.stderr


def get(url, path):
    with urllib.request.urlopen(url + path, timeout=5) as response:
        return json.loads(response.read())


print("==> Production gateway configuration")

for missing in ("VSCODE_HOSTNAME", "ACME_EMAIL"):
    env = {"VSCODE_HOSTNAME": "code.example.org", "ACME_EMAIL": "ops@example.org"}
    del env[missing]
    result = render(env)
    report(f"requires_{missing.lower()}", result.returncode != 0 and missing in result.stderr,
           f"rc={result.returncode}: {result.stderr[-300:]}")

plain = subprocess.run(["docker", "compose", "-f", "production.yaml", "config", "--no-interpolate", "--quiet"],
                       cwd=ROOT, capture_output=True, text=True)
report("renders_without_warning", plain.returncode == 0 and not plain.stdout.strip() and not plain.stderr.strip(),
       f"rc={plain.returncode}: {(plain.stdout + plain.stderr)[-300:]}")

VALID = {"VSCODE_HOSTNAME": "code.example.org", "ACME_EMAIL": "ops@example.org"}
production, development = render(VALID), render(VALID, "docker-compose.yaml")
if production.returncode == 0 and development.returncode == 0:
    prod = json.loads(production.stdout)["services"]
    dev = json.loads(development.stdout)["services"]
    report("fix_access_as_in_compose",
           prod["fix-access"]["image"] == dev["fix-access"]["image"] == "mwaeckerlin/allow-write-access"
           and mounts(prod["fix-access"]) == mounts(dev["fix-access"]),
           f"production {prod['fix-access']}, compose {dev['fix-access']}")
    report("fix_access_on_the_volume_of_vscode",
           {s for s, _ in mounts(prod["fix-access"])} == {s for s, _ in mounts(prod["vscode"])},
           f"fix-access {mounts(prod['fix-access'])}, vscode {mounts(prod['vscode'])}")
else:
    report("fix_access_as_in_compose", False, production.stderr + development.stderr)

try:
    url, logs = start_gateway({"VSCODE_HOSTNAME": "code.example.org", "ACME_EMAIL": "ops@example.org"})
    report("gateway_starts", url is not None, logs[-500:])
    if url:
        vscode = get(url, "/routes/vscode")
        report("vscode_route_host", vscode.get("hosts") == ["code.example.org"], vscode)
        challenge = get(url, "/routes/acme-dummy")
        report("acme_challenge_route_host", challenge.get("hosts") == ["code.example.org"], challenge)
        acme = [p for p in get(url, "/plugins")["data"] if p["name"] == "acme"]
        config = acme[0]["config"] if acme else {}
        report("acme_domain", config.get("domains") == ["code.example.org"], config)
        report("acme_account_email", config.get("account_email") == "ops@example.org", config)
finally:
    remove()

print(f"==> Production gateway configuration: {failures} failed")
sys.exit(1 if failures else 0)
