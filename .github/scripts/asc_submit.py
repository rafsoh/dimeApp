#!/usr/bin/env python3
"""Attach a build to an App Store version, set What's New, and submit for review.
Env: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8, APP_ID, VERSION, BUILD, WHATS_NEW_FILE. Secrets are never printed."""
import os, sys, time, json
import jwt, requests

BASE = "https://api.appstoreconnect.apple.com/v1"
APP_ID = os.environ.get("APP_ID", "1635280255")
VERSION = os.environ.get("VERSION", "3.2.1")
BUILD = os.environ.get("BUILD", "46")
WHATS_NEW = open(os.environ["WHATS_NEW_FILE"], encoding="utf-8").read().strip()

def token():
    now = int(time.time())
    return jwt.encode({"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 1000, "aud": "appstoreconnect-v1"},
                      os.environ["ASC_KEY_P8"], algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"]})

S = requests.Session()
def call(method, path, **kw):
    S.headers["Authorization"] = f"Bearer {token()}"
    url = path if path.startswith("http") else BASE + path
    r = S.request(method, url, timeout=60, **kw)
    if r.status_code >= 400:
        print(f"::error::{method} {path} -> {r.status_code}\n{r.text[:3000]}")
        sys.exit(1)
    return r.json() if r.text else {}

# 1. version
vs = call("GET", f"/apps/{APP_ID}/appStoreVersions", params={"filter[versionString]": VERSION, "filter[platform]": "IOS"})["data"]
if not vs: sys.exit(f"::error::version {VERSION} not found")
ver = vs[0]; vid = ver["id"]
print(f"Version {VERSION} id={vid} state={ver['attributes'].get('appStoreState')}")

# 2. build
bs = call("GET", "/builds", params={"filter[app]": APP_ID, "filter[version]": BUILD, "filter[preReleaseVersion.version]": VERSION, "limit": 5})["data"]
if not bs: sys.exit(f"::error::build {BUILD} for {VERSION} not found")
b = bs[0]; bid = b["id"]; ba = b["attributes"]
print(f"Build {BUILD} id={bid} processingState={ba.get('processingState')} expired={ba.get('expired')} usesNonExemptEncryption={ba.get('usesNonExemptEncryption')}")
if ba.get("processingState") != "VALID" or ba.get("expired"):
    sys.exit("::error::build is not VALID")
if ba.get("usesNonExemptEncryption") is None:
    print("Setting usesNonExemptEncryption=false")
    call("PATCH", f"/builds/{bid}", json={"data": {"type": "builds", "id": bid, "attributes": {"usesNonExemptEncryption": False}}})

# 3. attach build
call("PATCH", f"/appStoreVersions/{vid}/relationships/build", json={"data": {"type": "builds", "id": bid}})
print(f"Attached build {BUILD}")

# 4. What's New on every localization
locs = call("GET", f"/appStoreVersions/{vid}/appStoreVersionLocalizations", params={"limit": 200})["data"]
for l in locs:
    call("PATCH", f"/appStoreVersionLocalizations/{l['id']}", json={"data": {"type": "appStoreVersionLocalizations", "id": l["id"], "attributes": {"whatsNew": WHATS_NEW}}})
    print(f"whatsNew set for {l['attributes']['locale']}")

# 5. review submission (reuse open one)
subs = call("GET", "/reviewSubmissions", params={"filter[app]": APP_ID, "filter[platform]": "IOS", "filter[state]": "READY_FOR_REVIEW,WAITING_FOR_REVIEW,IN_REVIEW,UNRESOLVED_ISSUES"})["data"]
sub = next((s for s in subs if s["attributes"]["state"] == "READY_FOR_REVIEW"), None)
if not sub and subs:
    print("Existing submissions:", [(s["id"], s["attributes"]["state"]) for s in subs])
if not sub:
    sub = call("POST", "/reviewSubmissions", json={"data": {"type": "reviewSubmissions", "attributes": {"platform": "IOS"},
               "relationships": {"app": {"data": {"type": "apps", "id": APP_ID}}}}})["data"]
sid = sub["id"]; print(f"reviewSubmission {sid}")
items = call("GET", f"/reviewSubmissions/{sid}/items", params={"include": "appStoreVersion"})["data"]
if not any(i.get("relationships", {}).get("appStoreVersion", {}).get("data", {}).get("id") == vid for i in items):
    call("POST", "/reviewSubmissionItems", json={"data": {"type": "reviewSubmissionItems", "relationships": {
        "reviewSubmission": {"data": {"type": "reviewSubmissions", "id": sid}},
        "appStoreVersion": {"data": {"type": "appStoreVersions", "id": vid}}}}})
    print("Added version to submission")
r = call("PATCH", f"/reviewSubmissions/{sid}", json={"data": {"type": "reviewSubmissions", "id": sid, "attributes": {"submitted": True}}})
print("Submission state:", r["data"]["attributes"]["state"])

# 6. verify
time.sleep(5)
st = call("GET", f"/reviewSubmissions/{sid}")["data"]["attributes"]["state"]
v = call("GET", f"/appStoreVersions/{vid}")["data"]["attributes"]["appStoreState"]
print(f"FINAL reviewSubmission={st} appStoreState={v}")
if st not in ("WAITING_FOR_REVIEW", "IN_REVIEW"): sys.exit(1)
