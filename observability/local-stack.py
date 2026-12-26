#!/usr/bin/env python3
"""Run the ERP observability stack locally with filesystem storage only."""
import os
from pathlib import Path
import secrets
import subprocess
import sys

HERE = Path(__file__).resolve().parent
state = Path.home() / ".local/share/workwife/observability"
state.mkdir(mode=0o700, parents=True, exist_ok=True)
state.chmod(0o700)
password = state / "admin-password"
if not password.exists():
    with open(password, "x", opener=lambda path, flags: os.open(path, flags, 0o600)) as file:
        file.write(secrets.token_urlsafe(32))


def render(name, source, replacements):
    text = (HERE / source).read_text()
    for old, new in replacements:
        if old not in text:
            raise SystemExit(f"Review local override for {source}: {old}")
        text = text.replace(old, new, 1)
    output = state / name
    if not output.exists() or output.read_text() != text:
        output.write_text(text)
        output.chmod(0o644)


# Bind inside the isolated Docker network. Compose publishes only to host loopback.
render("loki.yaml", "loki.yaml", [
    ("http_listen_address: 127.0.0.1", "http_listen_address: 0.0.0.0"),
    ("object_store: s3", "object_store: filesystem"),
    ("  aws:\n    bucketnames: ${LOKI_BUCKET}\n    region: ${AWS_REGION}",
     "  filesystem:\n    directory: ${LOKI_DATA_DIR}/chunks"),
])
render("sidecar.alloy", "sidecar.alloy", [
    ('listen_address = "127.0.0.1"', 'listen_address = "0.0.0.0"'),
])
render("datasource.yaml", "grafana/provisioning/datasources/loki.yaml", [
    ("http://127.0.0.1:3100", "http://loki:3100"),
])
subprocess.run(["docker", "compose", "-f", "compose.local.yaml", *sys.argv[1:]],
               cwd=HERE, env={**os.environ, "WW_LOG_DIR": str(state)}, check=True)
