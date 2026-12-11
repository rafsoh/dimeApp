#!/usr/bin/env python3
"""Release Dime 3.2.1, or arm a phased release after approval, then submit one featuring nomination.

App Store Connect resources, checked against Apple's current docs:

- Version state and releaseType (MANUAL, AFTER_APPROVAL, SCHEDULED):
  PATCH /v1/appStoreVersions/{id} sends releaseType only.
- Phased release (7 days; the only state field is phasedReleaseState:
  INACTIVE, ACTIVE, PAUSED, COMPLETE):
  GET /v1/appStoreVersions/{id}/appStoreVersionPhasedRelease
  POST /v1/appStoreVersionPhasedReleases
  PATCH /v1/appStoreVersionPhasedReleases/{id}
- Release an approved version: POST /v1/appStoreVersionReleaseRequests
- Featuring nomination resource type is "nominations":
  POST /v1/nominations with submitted=true (not a draft).
  type is APP_LAUNCH, APP_ENHANCEMENTS, or NEW_CONTENT.
  deviceFamilies includes IPHONE. relatedApps is required.
  List requires filter[state] of DRAFT, SUBMITTED, or ARCHIVED.

Env: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8, APP_ID, VERSION.
The key, the issuer, and the signed token are never printed.
Requests are sent only to api.appstoreconnect.apple.com and redirects are not followed.
A version is released or edited only after a fresh read shows an allowed state.
"""

import base64
import json
import os
import re
import sys
import time
import urllib.parse

import jwt
import requests

BASE = "https://api.appstoreconnect.apple.com/v1"
APP_ID = os.environ.get("APP_ID", "1635280255")
VERSION = os.environ.get("VERSION", "3.2.1")

# Apple's CSV template limits: name 60, description 1000, helpful details 500.
NAME = "Dime 3.2 — Goals, Debts & New Year budgeting"
DESCRIPTION = """Dime is a personal budget and expense tracker for iPhone. Consider 3.2 and 3.2.1 for New Year budgeting stories, App of the Day, and Finance collections, 1-31 January 2027.

Purpose: help people plan the year ahead, not only log spending. Priority: high.

3.2 adds Goals and Debts on the Plan tab. Money saved toward a goal, or paid toward a debt, is a transfer, so it is not counted as spending or income. Insights adds cards for net worth, spending, and income. The Log can be filtered by date, including a custom range, and transfers can repeat.

3.2.1 adds quarters and a custom period in Insights, net worth on the all-accounts card, tinted Home Screen widget styles, amounts hidden while locked, a Log button that stays visible on medium and large widgets, the chosen total on the Lock Screen Recent Transactions widget, and swipe to edit or delete an account.

Dime is free, with no ads, no subscriptions, and no paywall, and open source under GPLv3: https://github.com/rafsoh/dimeApp"""
NOTES = """Free to use: no ads, no subscriptions, and no paywall. Open source under GPLv3: https://github.com/rafsoh/dimeApp

Auto-Categorise (Settings › General) and Scan Receipts (Settings › Feature Lab) use on-device Apple Intelligence only. Both stay off until turned on. Expense data is not sent to an outside AI service.

Home Screen and Lock Screen widgets, iCloud sync, and many localizations ship in the app. Priority: high, for a New Year budgeting story, App of the Day, or a Finance collection."""
URLS = [
    "https://apps.apple.com/app/id1635280255",
    "https://github.com/rafsoh/dimeApp",
]
# Noon UTC keeps the calendar date on 1 January and 31 January in every offset from UTC-12 to UTC+12.
PUBLISH_START = "2027-01-01T12:00:00Z"
PUBLISH_END = "2027-01-31T12:00:00Z"

REVIEW_STATES = {"WAITING_FOR_REVIEW", "IN_REVIEW"}
REJECTED_STATES = {"REJECTED", "METADATA_REJECTED", "DEVELOPER_REJECTED"}

NOMINATION_FIELDS = (
    "name,type,description,state,submittedDate,publishStartDate,publishEndDate,"
    "deviceFamilies,locales,supplementalMaterialsUris,notes"
)

ASC_HOST = "api.appstoreconnect.apple.com"
ALLOWED_METHODS = {"GET", "POST", "PATCH"}
ALLOWED_PHASED_WRITES = {"INACTIVE", "ACTIVE"}
VERSION_WRITE_STATES = REVIEW_STATES | {"PENDING_DEVELOPER_RELEASE"}
UUID_RE = re.compile(r"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$")
PATH_SEGMENT_RE = re.compile(r"[A-Za-z0-9._-]{1,200}")


def redact(text):
    """Strip keys, bearer tokens, and JWTs before anything is written to the log."""
    if not text:
        return ""
    redacted = str(text)
    for name in ("ASC_KEY_P8", "ASC_ISSUER_ID", "ASC_KEY_ID"):
        secret = os.environ.get(name) or ""
        if len(secret) >= 8:
            redacted = redacted.replace(secret, "***")
    redacted = re.sub(
        r"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----.*?-----END [A-Z0-9 ]*PRIVATE KEY-----",
        "***",
        redacted,
        flags=re.DOTALL,
    )
    redacted = re.sub(r"Bearer\s+[A-Za-z0-9._\-]+", "Bearer ***", redacted)
    redacted = re.sub(r"eyJ[A-Za-z0-9_\-]+=*\.[A-Za-z0-9_\-]+=*\.[A-Za-z0-9_\-]+=*", "***", redacted)
    # Response text is printed into the Actions log. A line that starts with :: is a workflow command.
    redacted = re.sub(r"(?m)^(\s*)::", r"\1: :", redacted)
    return redacted


def require_uuid(value, label):
    if not isinstance(value, str) or UUID_RE.fullmatch(value) is None:
        sys.exit(f"::error::refusing {label} because its id is not a UUID")
    return value


def require_path_segment(value, label):
    if not isinstance(value, str) or PATH_SEGMENT_RE.fullmatch(value) is None:
        sys.exit(f"::error::refusing {label} because its id has unexpected characters")
    return value


def resource_path(path):
    raw = str(path).split("?", 1)[0]
    if raw.startswith("https://") or raw.startswith("http://"):
        raw = urllib.parse.urlsplit(raw).path or ""
    if raw.startswith("/v1/"):
        raw = raw[3:]
    elif raw.startswith("/v2/"):
        raw = raw[3:]
    return raw


def asc_url(path):
    if path.startswith("https://") or path.startswith("http://"):
        url = path
    else:
        if not path.startswith("/"):
            sys.exit("::error::refusing a relative App Store Connect path")
        url = BASE + path
    parts = urllib.parse.urlsplit(url)
    if parts.scheme != "https" or parts.hostname != ASC_HOST or parts.username or parts.password:
        sys.exit("::error::refusing a request that is not to api.appstoreconnect.apple.com")
    return url


def request_attributes(body):
    if body is None:
        return {}
    if not isinstance(body, dict):
        sys.exit("::error::refusing a request body that is not an object")
    data = body.get("data")
    if data is None:
        return {}
    if not isinstance(data, dict):
        sys.exit("::error::refusing a request body whose data is not an object")
    attributes = data.get("attributes")
    if attributes is None:
        return {}
    if not isinstance(attributes, dict):
        sys.exit("::error::refusing a request whose attributes are not an object")
    return attributes


def refuse_destructive_body(method, path, body):
    attributes = request_attributes(body)
    if attributes.get("archived") not in (None, False):
        sys.exit("::error::refusing to archive a nomination")
    if "phasedReleaseState" in attributes and attributes.get("phasedReleaseState") not in ALLOWED_PHASED_WRITES:
        sys.exit("::error::refusing to set phasedReleaseState=" + str(attributes.get("phasedReleaseState")))
    relative = resource_path(path)
    if method == "PATCH" and "/appStoreVersions/" in relative:
        if set(attributes) - {"releaseType"}:
            sys.exit("::error::refusing to change version fields other than releaseType")
        if attributes.get("releaseType") != "AFTER_APPROVAL":
            sys.exit("::error::refusing to set releaseType to anything but AFTER_APPROVAL")


class ApiError(Exception):
    def __init__(self, method, path, status, detail):
        self.method = method
        self.path = resource_path(path)
        self.status = status
        self.detail = redact(detail)
        super().__init__(f"{self.method} {self.path} -> {self.status}\n{self.detail}")


def require_env():
    missing = [name for name in ("ASC_KEY_ID", "ASC_ISSUER_ID", "ASC_KEY_P8") if not os.environ.get(name)]
    if missing:
        sys.exit("::error::missing " + ", ".join(missing))


def token():
    try:
        now = int(time.time())
        signed = jwt.encode(
            {"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 1000, "aud": "appstoreconnect-v1"},
            os.environ["ASC_KEY_P8"],
            algorithm="ES256",
            headers={"kid": os.environ["ASC_KEY_ID"]},
        )
    except Exception as error:
        sys.exit(f"::error::could not sign the App Store Connect token ({type(error).__name__}). The key was not printed.")
    if isinstance(signed, bytes):
        signed = signed.decode("ascii")
    return signed


S = requests.Session()


def call(method, path, *, ok=(200, 201), params=None, body=None):
    if method not in ALLOWED_METHODS:
        sys.exit(f"::error::refusing HTTP method {method}")
    refuse_destructive_body(method, path, body)
    url = asc_url(path)
    response = S.request(
        method,
        url,
        headers={"Authorization": "Bearer " + token(), "Content-Type": "application/json"},
        params=params,
        json=body,
        timeout=60,
        allow_redirects=False,
    )
    shown = resource_path(path)
    if 300 <= response.status_code < 400:
        raise ApiError(method, shown, response.status_code, "redirects are not followed")
    if response.status_code not in ok:
        raise ApiError(method, shown, response.status_code, response.text[:2000])
    if not response.text:
        return {}
    return response.json()


def pages(path, params):
    url = path if path.startswith("http") else BASE + path
    rows = []
    query = params
    while url:
        payload = call("GET", url, params=query)
        rows.extend(payload.get("data") or [])
        url = (payload.get("links") or {}).get("next")
        query = None
    return rows


def version_summary(version):
    attributes = version.get("attributes") or {}
    return (
        f"id={version.get('id')} version={attributes.get('versionString')} "
        f"platform={attributes.get('platform')} appStoreState={attributes.get('appStoreState')} "
        f"releaseType={attributes.get('releaseType')} createdDate={attributes.get('createdDate')}"
    )


def find_version():
    rows = pages(
        f"/apps/{APP_ID}/appStoreVersions",
        {"filter[versionString]": VERSION, "filter[platform]": "IOS", "limit": 20},
    )
    rows = [
        row
        for row in rows
        if (row.get("attributes") or {}).get("versionString") == VERSION
        and (row.get("attributes") or {}).get("platform") == "IOS"
    ]
    if not rows:
        sys.exit(f"::error::iOS version {VERSION} not found. Nothing was changed.")
    print(f"Found {len(rows)} iOS version(s) named {VERSION}")
    for row in rows:
        print("  " + version_summary(row))
    active = [row for row in rows if (row.get("attributes") or {}).get("appStoreState") != "REPLACED"]
    if len(active) != 1:
        sys.exit(f"::error::expected one current {VERSION}; found {len(active)}. Nothing was changed.")
    require_uuid(active[0].get("id"), "version")
    return active[0]


def require_version_state(version_id, allowed, action):
    """Re-read the version and refuse the write unless it is still this iOS version in an allowed state."""
    require_uuid(version_id, "version")
    payload = call("GET", f"/appStoreVersions/{version_id}")
    version = payload.get("data") or {}
    attributes = version.get("attributes") or {}
    state = attributes.get("appStoreState")
    version_string = attributes.get("versionString")
    platform = attributes.get("platform")
    if version.get("id") != version_id or version_string != VERSION or platform != "IOS" or state not in allowed:
        sys.exit(
            "::error::refusing to "
            f"{action}: version={version_string} platform={platform} appStoreState={state}"
        )
    return version


def phased_release(version_id):
    try:
        payload = call("GET", f"/appStoreVersions/{version_id}/appStoreVersionPhasedRelease", ok=(200, 404))
    except ApiError:
        raise
    if not payload or "data" not in payload or payload.get("data") is None:
        return None
    return payload["data"]


def phased_state(record):
    if not record:
        return None
    return (record.get("attributes") or {}).get("phasedReleaseState")


def log_phased(record, label):
    if not record:
        print(f"{label} phasedRelease=none")
        return
    attributes = record.get("attributes") or {}
    print(
        f"{label} phasedRelease id={record.get('id')} state={attributes.get('phasedReleaseState')} "
        f"startDate={attributes.get('startDate')} currentDayNumber={attributes.get('currentDayNumber')} "
        f"totalPauseDuration={attributes.get('totalPauseDuration')}"
    )


def create_phased(version_id, state):
    if state not in ALLOWED_PHASED_WRITES:
        sys.exit(f"::error::refusing to set phasedReleaseState={state}")
    require_version_state(version_id, VERSION_WRITE_STATES, "change the phased release")
    print(f"SET appStoreVersionPhasedReleases phasedReleaseState={state}")
    payload = call(
        "POST",
        "/appStoreVersionPhasedReleases",
        body={
            "data": {
                "type": "appStoreVersionPhasedReleases",
                "attributes": {"phasedReleaseState": state},
                "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": version_id}}},
            }
        },
    )
    return payload.get("data")


def patch_phased(record, state, version_id):
    if state not in ALLOWED_PHASED_WRITES:
        sys.exit(f"::error::refusing to set phasedReleaseState={state}")
    require_version_state(version_id, VERSION_WRITE_STATES, "change the phased release")
    phased_id = require_uuid(record.get("id"), "phased release")
    print(f"SET appStoreVersionPhasedReleases id={phased_id} phasedReleaseState={state}")
    payload = call(
        "PATCH",
        f"/appStoreVersionPhasedReleases/{phased_id}",
        body={
            "data": {
                "type": "appStoreVersionPhasedReleases",
                "id": phased_id,
                "attributes": {"phasedReleaseState": state},
            }
        },
    )
    return payload.get("data") or record


def ensure_phased(version_id, state):
    """Create the 7-day phased release, or move an existing one to `state`. Never sets COMPLETE."""
    if state == "COMPLETE":
        sys.exit("::error::refusing to set phasedReleaseState=COMPLETE")
    existing = phased_release(version_id)
    log_phased(existing, "before")
    if existing is None:
        print("Apple rolls a phased release out over 7 days. The API has no duration field.")
        return create_phased(version_id, state)
    if phased_state(existing) == state:
        print(f"phased release already {state}")
        return existing
    if phased_state(existing) == "COMPLETE":
        print("phased release is already COMPLETE; left unchanged")
        return existing
    return patch_phased(existing, state, version_id)


def set_release_type(version_id, release_type):
    if release_type != "AFTER_APPROVAL":
        sys.exit("::error::refusing to set releaseType to anything but AFTER_APPROVAL")
    require_version_state(version_id, REVIEW_STATES, "set releaseType")
    print(f"SET appStoreVersions releaseType={release_type}")
    payload = call(
        "PATCH",
        f"/appStoreVersions/{version_id}",
        body={
            "data": {
                "type": "appStoreVersions",
                "id": version_id,
                "attributes": {"releaseType": release_type},
            }
        },
    )
    return payload.get("data")


def release_version(version_id):
    require_version_state(version_id, {"PENDING_DEVELOPER_RELEASE"}, "release the version")
    print("SET appStoreVersionReleaseRequests (release this approved version)")
    return call(
        "POST",
        "/appStoreVersionReleaseRequests",
        body={
            "data": {
                "type": "appStoreVersionReleaseRequests",
                "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": version_id}}},
            }
        },
    )


def reread_version(version_id):
    payload = call("GET", f"/appStoreVersions/{version_id}")
    version = payload["data"]
    print("after " + version_summary(version))
    log_phased(phased_release(version_id), "after")
    return version


def handle_version(version):
    """Return the version after the release step. Metadata, builds, and other versions are not written."""
    version_id = require_uuid(version.get("id"), "version")
    attributes = version.get("attributes") or {}
    state = attributes.get("appStoreState")
    release_type = attributes.get("releaseType")
    print(f"BEFORE appStoreState={state} releaseType={release_type}")
    log_phased(phased_release(version_id), "before")

    if state == "PENDING_DEVELOPER_RELEASE":
        try:
            ensure_phased(version_id, "ACTIVE")
        except ApiError as error:
            print(f"::warning::ACTIVE phased release was not accepted: {error}")
            existing = phased_release(version_id)
            if existing is None:
                print("Creating the phased release as INACTIVE (Apple: not started), then releasing.")
                ensure_phased(version_id, "INACTIVE")
            else:
                print(f"phased release remains {phased_state(existing)}; not changing it before release")
        try:
            release_version(version_id)
        except ApiError as error:
            if error.status != 409:
                raise
            print(f"release request returned 409; reading the version again\n{error.detail}")
        time.sleep(5)
        return reread_version(version_id)

    if state in REVIEW_STATES:
        print("Version is still in review. Not releasing it and not editing metadata.")
        existing = phased_release(version_id)
        if existing is None:
            # INACTIVE means the 7-day rollout is enabled and has not started.
            # Apple moves it to ACTIVE when the version is released.
            create_phased(version_id, "INACTIVE")
        else:
            print(f"phased release already exists in {phased_state(existing)}; left unchanged")
        if release_type != "AFTER_APPROVAL":
            set_release_type(version_id, "AFTER_APPROVAL")
        else:
            print("releaseType already AFTER_APPROVAL")
        time.sleep(2)
        return reread_version(version_id)

    print(f"No release change. appStoreState={state} is outside PENDING_DEVELOPER_RELEASE, WAITING_FOR_REVIEW, and IN_REVIEW.")
    log_review_context(state)
    return version


def log_review_context(state):
    if state not in REJECTED_STATES:
        print("Reviewer notes were not requested for this state.")
        return
    print("Reading review submissions. The version resource has no reviewer-message field.")
    try:
        rows = pages(
            "/reviewSubmissions",
            {"filter[app]": APP_ID, "filter[platform]": "IOS", "limit": 20},
        )
    except ApiError as error:
        print(f"reviewSubmissions unreadable: {error.status} {error.detail[:800]}")
        return
    if not rows:
        print("reviewSubmissions: none returned")
        return
    for row in rows:
        attributes = row.get("attributes") or {}
        print(f"reviewSubmission id={row.get('id')} state={attributes.get('state')} submittedDate={attributes.get('submittedDate')}")
        try:
            items = pages(f"/reviewSubmissions/{row['id']}/items", {"limit": 20})
        except ApiError as error:
            print(f"  items unreadable: {error.status} {error.detail[:400]}")
            continue
        for item in items:
            item_attributes = item.get("attributes") or {}
            print(f"  item id={item.get('id')} state={item_attributes.get('state')}")


def nomination_attributes():
    return {
        "name": NAME,
        "type": "APP_ENHANCEMENTS",
        "description": DESCRIPTION,
        "submitted": True,
        "publishStartDate": PUBLISH_START,
        "publishEndDate": PUBLISH_END,
        "deviceFamilies": ["IPHONE"],
        "notes": NOTES,
        "supplementalMaterialsUris": URLS,
    }


def load_default_locales(version_id):
    rows = pages(
        f"/appStoreVersions/{version_id}/appStoreVersionLocalizations",
        {"limit": 200, "fields[appStoreVersionLocalizations]": "locale"},
    )
    locales = []
    for row in rows:
        locale = (row.get("attributes") or {}).get("locale")
        if locale and locale not in locales:
            locales.append(locale)
    return locales


def territory_code(value):
    """Availability ids are base64 JSON {\"s\": app, \"t\": \"USA\"}. Nomination territories use the code."""
    if not value or not value.startswith("eyJ"):
        return value
    try:
        padded = value + "=" * (-len(value) % 4)
        parsed = json.loads(base64.urlsafe_b64decode(padded))
    except (ValueError, json.JSONDecodeError):
        return value
    if isinstance(parsed, dict) and parsed.get("t"):
        return parsed["t"]
    return value


def load_default_territories():
    """Territory ids where the app is available. availableTerritories was removed; use appAvailabilityV2."""
    availability = call("GET", f"/apps/{APP_ID}/appAvailabilityV2").get("data") or {}
    if isinstance(availability, list):
        availability = availability[0] if availability else {}
    availability_id = availability.get("id")
    print(f"appAvailability id={availability_id}")
    if not availability_id:
        return []
    availability_id = require_path_segment(availability_id, "app availability")
    url = f"https://api.appstoreconnect.apple.com/v2/appAvailabilities/{availability_id}/territoryAvailabilities"
    params = {"limit": 200, "include": "territory"}
    territory_ids = []
    row_count = 0
    logged_sample = False
    while url:
        payload = call("GET", url, params=params)
        params = None
        rows = payload.get("data") or []
        row_count += len(rows)
        included_ids = [
            item.get("id")
            for item in (payload.get("included") or [])
            if item.get("type") == "territories" and item.get("id")
        ]
        if rows and not logged_sample:
            sample = rows[0]
            attributes = sample.get("attributes") or {}
            relationships = sample.get("relationships") or {}
            print(
                f"territoryAvailability sample id={sample.get('id')} available={attributes.get('available')} "
                f"attributeKeys={sorted(attributes.keys())} relationshipKeys={sorted(relationships.keys())}"
            )
            logged_sample = True
        linked_on_page = []
        for row in rows:
            if (row.get("attributes") or {}).get("available") is False:
                continue
            territory = ((row.get("relationships") or {}).get("territory") or {}).get("data") or {}
            if territory.get("id"):
                linked_on_page.append(territory["id"])
        chosen = linked_on_page or included_ids
        for territory_id in chosen:
            code = territory_code(territory_id)
            if code and code not in territory_ids:
                territory_ids.append(code)
        url = (payload.get("links") or {}).get("next")
    print(f"territoryAvailabilities rows={row_count} territoryIds={len(territory_ids)} sample={territory_ids[:5]}")
    return territory_ids


def list_nominations(state):
    # Keep the app filter. Dropping it would let a same-named nomination on another app be updated.
    return pages(
        "/nominations",
        {
            "filter[state]": state,
            "filter[relatedApps]": APP_ID,
            "limit": 200,
            "fields[nominations]": NOMINATION_FIELDS,
        },
    )


def find_existing():
    found = []
    for state in ("SUBMITTED", "DRAFT"):
        for row in list_nominations(state):
            if (row.get("attributes") or {}).get("name") == NAME:
                found.append(row)
    return found


def print_nomination(record, label):
    attributes = (record or {}).get("attributes") or {}
    print(f"{label} nomination id={record.get('id')} state={attributes.get('state')} submittedDate={attributes.get('submittedDate')}")
    print(f"{label} type={attributes.get('type')} deviceFamilies={attributes.get('deviceFamilies')}")
    print(f"{label} publishStartDate={attributes.get('publishStartDate')} publishEndDate={attributes.get('publishEndDate')}")
    locales = attributes.get("locales")
    print(f"{label} localeCount={0 if not locales else len(locales)} locales={locales}")
    print(f"{label} supplementalMaterialsUris={attributes.get('supplementalMaterialsUris')}")
    print(f"NOMINATION_TEXT_BEGIN {label}")
    print(f"name: {attributes.get('name')}")
    print("description:")
    print(attributes.get("description"))
    print("notes:")
    print(attributes.get("notes"))
    print(f"NOMINATION_TEXT_END {label}")


def read_nomination(nomination_id):
    nomination_id = require_uuid(nomination_id, "nomination")
    payload = call(
        "GET",
        f"/nominations/{nomination_id}",
        params={"include": "supportedTerritories", "limit[supportedTerritories]": 200},
    )
    record = payload.get("data") or {}
    territories = [
        item.get("id")
        for item in (payload.get("included") or [])
        if item.get("type") == "territories"
    ]
    relationship = (record.get("relationships") or {}).get("supportedTerritories") or {}
    if not territories:
        territories = [item.get("id") for item in (relationship.get("data") or []) if item.get("id")]
    related = (relationship.get("links") or {}).get("related")
    if not territories and related:
        linked = pages(related, {"limit": 200})
        territories = [item.get("id") for item in linked if item.get("type") == "territories" and item.get("id")]
        if not territories:
            territories = [item.get("id") for item in linked if item.get("id")]
    print(f"supportedTerritories count={len(territories)}")
    print_nomination(record, "stored")
    record["_territoryIds"] = territories
    return record


def submit_nomination(version_id):
    for record in find_existing():
        state = (record.get("attributes") or {}).get("state")
        if state == "SUBMITTED":
            print(f"Nomination name already SUBMITTED id={record.get('id')}. Not creating another.")
            return ensure_default_territories(read_nomination(record["id"]))
        print(f"Found DRAFT id={record.get('id')} with this name. Submitting that draft.")
        return update_and_submit(record["id"], version_id)

    attributes = nomination_attributes()
    relationships = {"relatedApps": {"data": [{"type": "apps", "id": APP_ID}]}}
    try:
        locales = load_default_locales(version_id)
        if locales:
            attributes["locales"] = locales
            print(f"Keeping all {len(locales)} version localizations")
    except ApiError as error:
        print(f"Could not read version localizations ({error.status}); omitting locales so Apple keeps its default")
    try:
        territories = load_default_territories()
        if territories:
            relationships["supportedTerritories"] = {
                "data": [{"type": "territories", "id": territory_id} for territory_id in territories]
            }
            print(f"Keeping all {len(territories)} territories where the app is available")
    except ApiError as error:
        print(f"Could not read available territories ({error.status}); omitting territories so Apple keeps its default")

    print("SET nominations submitted=true type=APP_ENHANCEMENTS deviceFamilies=[IPHONE]")
    payload = call(
        "POST",
        "/nominations",
        ok=(201,),
        body={"data": {"type": "nominations", "attributes": attributes, "relationships": relationships}},
    )
    created = payload.get("data") or {}
    if not created.get("id"):
        sys.exit("::error::nomination create returned no id")
    return ensure_default_territories(read_nomination(created["id"]))


def ensure_default_territories(record):
    """The UI pre-selects every country where the app is sold. Fill that set when the API left it empty."""
    existing = record.get("_territoryIds") or []
    if existing:
        print(f"Nomination already has {len(existing)} territories; leaving countries unchanged")
        return record
    territories = load_default_territories()
    if not territories:
        print("No available territories were returned; countries were left unset")
        return record
    nomination_id = require_uuid(record.get("id"), "nomination")
    print(f"SET nominations id={nomination_id} supportedTerritories count={len(territories)} (where the app is available)")
    call(
        "PATCH",
        f"/nominations/{nomination_id}",
        body={
            "data": {
                "type": "nominations",
                "id": nomination_id,
                # Apple requires submitted or archived on every nomination update.
                "attributes": {"submitted": True},
                "relationships": {
                    "supportedTerritories": {
                        "data": [{"type": "territories", "id": territory_id} for territory_id in territories]
                    }
                },
            }
        },
    )
    return read_nomination(nomination_id)


def update_and_submit(nomination_id, version_id):
    nomination_id = require_uuid(nomination_id, "nomination")
    attributes = nomination_attributes()
    body = {"data": {"type": "nominations", "id": nomination_id, "attributes": attributes}}
    try:
        locales = load_default_locales(version_id)
        if locales:
            attributes["locales"] = locales
    except ApiError as error:
        print(f"Could not read version localizations ({error.status}); leaving locales unchanged on the draft")
    print(f"SET nominations id={nomination_id} submitted=true")
    call("PATCH", f"/nominations/{nomination_id}", body=body)
    return read_nomination(nomination_id)


def check_limits():
    if len(NAME) > 60 or len(DESCRIPTION) > 1000 or len(NOTES) > 500 or len(URLS) > 5:
        sys.exit(
            f"::error::nomination text exceeds Apple's limits "
            f"name={len(NAME)} description={len(DESCRIPTION)} notes={len(NOTES)} urls={len(URLS)}"
        )
    if "Android" in DESCRIPTION or "Android" in NOTES or "founder" in DESCRIPTION.lower():
        sys.exit("::error::nomination text includes a disallowed topic")


def main():
    if APP_ID != "1635280255" or VERSION != "3.2.1":
        sys.exit("::error::this script only acts on Dime 1635280255 version 3.2.1")
    require_env()
    check_limits()
    version = find_version()
    after = handle_version(version)
    after_state = (after.get("attributes") or {}).get("appStoreState")
    after_release = (after.get("attributes") or {}).get("releaseType")
    phased = phased_state(phased_release(version["id"]))
    nomination = submit_nomination(version["id"])
    nomination_attributes_now = (nomination or {}).get("attributes") or {}
    print(
        "FINAL "
        f"appStoreState={after_state} releaseType={after_release} phasedReleaseState={phased} "
        f"nominationId={nomination.get('id')} nominationState={nomination_attributes_now.get('state')}"
    )
    if nomination_attributes_now.get("state") != "SUBMITTED":
        sys.exit("::error::nomination was not left in SUBMITTED")
    before_state = (version.get("attributes") or {}).get("appStoreState")
    if before_state == "PENDING_DEVELOPER_RELEASE" and after_state == "PENDING_DEVELOPER_RELEASE":
        sys.exit("::error::version is still PENDING_DEVELOPER_RELEASE after the release request")


if __name__ == "__main__":
    try:
        main()
    except ApiError as error:
        print(f"::error::{error}")
        sys.exit(1)
    except Exception as error:
        print("::error::" + redact(f"{type(error).__name__}: {error}"))
        sys.exit(1)
