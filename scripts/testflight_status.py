#!/usr/bin/env python3
"""Attend qu'un build soit installable sur TestFlight (lecture seule de l'API App Store Connect).

Usage : testflight_status.py <bundle_id> <build>
Variables : ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8.
"""
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

import jwt

API = "https://api.appstoreconnect.apple.com/v1"
READY = {"READY_FOR_BETA_TESTING", "IN_BETA_TESTING"}
BLOCKED = {"PROCESSING_EXCEPTION", "MISSING_EXPORT_COMPLIANCE", "EXPIRED"}


def auth_header():
    now = int(time.time())
    token = jwt.encode(
        {"iss": os.environ["ASC_ISSUER_ID"].strip(), "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"},
        os.environ["ASC_KEY_P8"].strip(),
        algorithm="ES256",
        headers={"kid": os.environ["ASC_KEY_ID"].strip()},
    )
    return {"Authorization": f"Bearer {token}"}


def get(path, **params):
    url = f"{API}{path}?{urllib.parse.urlencode(params)}"
    request = urllib.request.Request(url, headers=auth_header())
    with urllib.request.urlopen(request, timeout=30) as response:
        return json.load(response)


def main():
    bundle_id, build = sys.argv[1:3]
    # Le filtre d'Apple n'est pas exact : l'app et sa préprod ont le même début d'identifiant.
    apps = get("/apps", **{"filter[bundleId]": bundle_id})["data"]
    app_id = next(app["id"] for app in apps if app["attributes"]["bundleId"] == bundle_id)
    deadline = time.time() + 45 * 60
    while time.time() < deadline:
        try:
            data = get("/builds", **{"filter[app]": app_id, "filter[version]": build, "include": "buildBetaDetail"})
        except (urllib.error.URLError, TimeoutError) as error:
            print("Nouvel essai :", error, flush=True)
            time.sleep(30)
            continue
        processing = data["data"][0]["attributes"]["processingState"] if data["data"] else "ABSENT"
        details = [i["attributes"].get("internalBuildState") for i in data.get("included", []) if i["type"] == "buildBetaDetails"]
        state = details[0] if details else None
        print(f"Build {build} : {processing} / {state}", flush=True)
        if processing in {"FAILED", "INVALID"} or state in BLOCKED:
            print(f"::error::Build {build} bloqué : {processing} / {state}")
            return 1
        if state in READY:
            print(f"::notice::Build {build} prêt : {state}")
            return 0
        time.sleep(30)
    print(f"::error::Build {build} toujours en traitement après 45 min")
    return 1


if __name__ == "__main__":
    sys.exit(main())
