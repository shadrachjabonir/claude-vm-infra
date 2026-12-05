"""Launch one clone of claude-vm when Cloud Monitoring reports high CPU.

Triggered by a Pub/Sub message from the alert policy in alert-policy.json.
Creates VM CLONE_NAME from instance template TEMPLATE, unless it already exists.
Runs with its own service account (claude-autoscale-sa), not with claude-vm-sa.
"""

import base64
import json
import os

import functions_framework
import google.auth
from google.auth.transport.requests import AuthorizedSession

PROJECT = os.environ["PROJECT_ID"]
ZONE = os.environ.get("ZONE", "us-central1-a")
TEMPLATE = os.environ.get("TEMPLATE", "claude-vm-template")
CLONE = os.environ.get("CLONE_NAME", "claude-vm-test2")
BASE = f"https://compute.googleapis.com/compute/v1/projects/{PROJECT}/zones/{ZONE}"
SCOPES = ["https://www.googleapis.com/auth/cloud-platform"]


def _incident_state(cloud_event):
    raw = cloud_event.data.get("message", {}).get("data", "")
    if not raw:
        return "open"
    try:
        payload = json.loads(base64.b64decode(raw).decode("utf-8"))
    except (ValueError, UnicodeDecodeError):
        return "open"
    return str((payload.get("incident") or {}).get("state", "open")).lower()


@functions_framework.cloud_event
def launch_clone(cloud_event):
    # Closing notifications arrive too; only act when the alert opens.
    if _incident_state(cloud_event) != "open":
        return "incident not open; nothing to do"

    creds, _ = google.auth.default(scopes=SCOPES)
    session = AuthorizedSession(creds)

    lookup = session.get(f"{BASE}/instances/{CLONE}")
    if lookup.status_code == 200:
        return f"{CLONE} already exists; nothing to do"
    if lookup.status_code != 404:
        raise RuntimeError(f"lookup failed: {lookup.status_code} {lookup.text[:300]}")

    url = (
        f"{BASE}/instances"
        f"?sourceInstanceTemplate=projects/{PROJECT}/global/instanceTemplates/{TEMPLATE}"
    )
    created = session.post(url, json={"name": CLONE})
    if created.status_code >= 300:
        raise RuntimeError(f"create failed: {created.status_code} {created.text[:300]}")
    return f"creating {CLONE} from {TEMPLATE}"
