#!/usr/bin/env python3
"""Attach an uploaded build to an App Store version in App Store Connect.

Does one thing: waits until the build has finished processing, then sets it as
the build of the given App Store version (replacing whatever build was there).
It never submits for review and changes nothing else.

    asc_attach_build.py <build number> [version string, default 1.0]

Credentials come from RW_ASC_KEY_ID, RW_ASC_ISSUER_ID and RW_ASC_KEY_P8 (the
.p8 key, base64), the same secrets the TestFlight workflow uses.
"""
import base64
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

import jwt  # PyJWT

API = "https://api.appstoreconnect.apple.com/v1"
BUNDLE_ID = "works.rainn.tilecam"
EDITABLE = {"PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED"}


def token() -> str:
    key = base64.b64decode(os.environ["RW_ASC_KEY_P8"]).decode()
    now = int(time.time())
    return jwt.encode(
        {"iss": os.environ["RW_ASC_ISSUER_ID"], "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1"},
        key, algorithm="ES256", headers={"kid": os.environ["RW_ASC_KEY_ID"]},
    )


def call(method: str, path: str, body=None, query=None):
    url = API + path + ("?" + urllib.parse.urlencode(query) if query else "")
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method, headers={
        "Authorization": f"Bearer {token()}", "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req) as r:
            raw = r.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        sys.exit(f"{method} {path} failed: {e.code} {e.read().decode()[:800]}")


def main():
    build_number = sys.argv[1]
    version = sys.argv[2] if len(sys.argv) > 2 else "1.0"

    app = call("GET", "/apps", query={"filter[bundleId]": BUNDLE_ID})["data"][0]
    print(f"app {app['attributes']['name']} ({app['id']})")

    # Wait for the build to show up and finish processing (up to an hour).
    build = None
    for _ in range(120):
        found = call("GET", "/builds", query={
            "filter[app]": app["id"], "filter[version]": build_number,
            "filter[preReleaseVersion.version]": version})["data"]
        state = found[0]["attributes"]["processingState"] if found else "NOT_FOUND"
        print(f"build {version} ({build_number}): {state}")
        if state == "VALID":
            build = found[0]
            break
        if state in ("FAILED", "INVALID"):
            sys.exit("build processing failed")
        time.sleep(30)
    if build is None:
        sys.exit("build did not finish processing in time")

    versions = call("GET", f"/apps/{app['id']}/appStoreVersions", query={
        "filter[versionString]": version, "filter[platform]": "IOS", "include": "build"})
    if not versions["data"]:
        sys.exit(f"no App Store version {version}")
    asv = versions["data"][0]
    state = asv["attributes"].get("appStoreState") or asv["attributes"].get("appVersionState")
    old = next((i["attributes"]["version"] for i in versions.get("included", []) if i["type"] == "builds"), None)
    print(f"App Store version {version}: state {state}, current build {old}")
    if state not in EDITABLE:
        sys.exit(f"version {version} is {state}; not changing its build")
    if old == build_number:
        print("already attached")
        return

    call("PATCH", f"/appStoreVersions/{asv['id']}/relationships/build",
         body={"data": {"type": "builds", "id": build["id"]}})
    check = call("GET", f"/appStoreVersions/{asv['id']}/build")["data"]
    attached = check["attributes"]["version"] if check else None
    print(f"App Store version {version} now has build {attached} (was {old})")
    if attached != build_number:
        sys.exit("attach did not take")


if __name__ == "__main__":
    main()
