"""Sign Moodroll on a GitHub runner and take it through App Store Connect to TestFlight.

Steps (each is `python3 Tools/apple-release.py <step>`):
  prepare  write the API key, import the distribution .p12 into a temporary keychain
  profile  register the App ID if needed, then reuse or create its App Store profile and install it
  number   find the app record and choose an unused build number
  verify   check the signed archive's identifier, versions and signature
  wait     poll Apple until the uploaded build is processed
  cleanup  remove every credential from the runner (runs even after failures)

Nothing secret is printed. Inspired by the Dotlings pipeline, simplified for one target with no iCloud.
"""
import base64
import datetime as dt
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

SECRETS = ("APP_STORE_CONNECT_KEY_ID", "APP_STORE_CONNECT_ISSUER_ID", "APP_STORE_CONNECT_PRIVATE_KEY",
           "BUILD_CERTIFICATE_BASE64", "P12_PASSWORD")
BUNDLE = "com.jasonmiller.Moodroll"
APP_NAME = "Moodroll"
PROFILE_NAME = "Moodroll App Store"
API = "https://api.appstoreconnect.apple.com"


class SetupNeeded(RuntimeError):
    """Something only the account owner can do in a browser."""


def run(*args, **kwargs):
    result = subprocess.run(args, capture_output=True, **kwargs)
    if result.returncode:
        # Never echo arguments or output: they can contain credential paths or values.
        raise RuntimeError(f"{args[0]} failed while preparing or verifying signing")
    return result.stdout


def signing_dir():
    return Path(os.environ["RUNNER_TEMP"]) / "moodroll-signing"


def private_file(path, data):
    path.write_bytes(data)
    path.chmod(0o600)


def env_out(name, value):
    with open(os.environ["GITHUB_ENV"], "a") as handle:
        handle.write(f"{name}={value}\n")


# ---------------------------------------------------------------- pure helpers (unit-tested)

def validate_profile(profile, bundle, team, now=None):
    """An App Store distribution profile for exactly this App ID and team, not expired."""
    now = now or dt.datetime.now(dt.timezone.utc).replace(tzinfo=None)
    entitlements = profile.get("Entitlements", {})
    if team not in profile.get("TeamIdentifier", []):
        raise ValueError(f"{bundle}: provisioning profile belongs to a different Apple team")
    if entitlements.get("application-identifier") != f"{team}.{bundle}":
        raise ValueError(f"{bundle}: provisioning profile has the wrong App ID")
    if not re.fullmatch(r"[A-Fa-f0-9-]{36}", profile.get("UUID", "")):
        raise ValueError(f"{bundle}: provisioning profile has no valid UUID")
    if profile.get("ExpirationDate", dt.datetime.min) <= now:
        raise ValueError(f"{bundle}: provisioning profile has expired")
    if (profile.get("ProvisionedDevices") is not None or profile.get("ProvisionsAllDevices")
            or entitlements.get("get-task-allow") or not entitlements.get("beta-reports-active")):
        raise ValueError(f"{bundle}: use an App Store distribution profile, not development or ad hoc")


def jose_signature(der):
    """OpenSSL gives an ASN.1 DER ECDSA signature; ES256 JWTs need fixed-width r || s."""
    if len(der) < 8 or der[0] != 0x30 or der[1] != len(der) - 2:
        raise ValueError("Invalid ES256 signature")
    values, offset = [], 2
    for _ in range(2):
        if der[offset] != 0x02:
            raise ValueError("Invalid ES256 integer")
        length = der[offset + 1]
        value = der[offset + 2:offset + 2 + length]
        if len(value) != length:
            raise ValueError("Truncated ES256 integer")
        values.append(int.from_bytes(value, "big").to_bytes(32, "big"))
        offset += 2 + length
    if offset != len(der):
        raise ValueError("Unexpected ES256 signature bytes")
    return b"".join(values)


def next_build(versions):
    """One more than the largest leading number among existing builds."""
    components = []
    for version in versions:
        head = version.split(".")[0]
        if head.isdigit():
            components.append(int(head))
    number = max(components, default=0) + 1
    if number > 9999:
        raise ValueError("Existing build numbers exceed the automatic range; choose a build-number strategy")
    return str(number)


def exact_bundle(rows, identifier):
    """App Store Connect's identifier filter matches prefixes; keep the exact one."""
    return next((row for row in rows if row["attributes"]["identifier"] == identifier), None)


def matching_certificate(rows, der_digest):
    """The App Store Connect certificate whose content is the .p12's certificate."""
    for row in rows:
        content = row["attributes"].get("certificateContent")
        if content and hashlib.sha256(base64.b64decode(content)).digest() == der_digest:
            return row
    return None


def usable_profile(rows, bundle_row_id, certificate_id, now=None):
    """An active App Store profile for this App ID that already contains this certificate and lasts a week more."""
    now = now or dt.datetime.now(dt.timezone.utc)
    for row in rows:
        attributes = row["attributes"]
        if attributes.get("profileType") != "IOS_APP_STORE" or attributes.get("profileState") != "ACTIVE":
            continue
        relationships = row.get("relationships", {})
        bundle = (relationships.get("bundleId", {}).get("data") or {}).get("id")
        certificates = {c["id"] for c in relationships.get("certificates", {}).get("data") or []}
        expires = dt.datetime.fromisoformat(attributes["expirationDate"].replace("Z", "+00:00"))
        if bundle == bundle_row_id and certificate_id in certificates and expires > now + dt.timedelta(days=7):
            return row
    return None


# ---------------------------------------------------------------- App Store Connect API

def token():
    def encode(value):
        return base64.urlsafe_b64encode(value).rstrip(b"=")
    now = int(time.time())
    header = {"alg": "ES256", "kid": os.environ["APP_STORE_CONNECT_KEY_ID"].strip(), "typ": "JWT"}
    payload = {"iss": os.environ["APP_STORE_CONNECT_ISSUER_ID"].strip(), "iat": now - 20, "exp": now + 600,
               "aud": "appstoreconnect-v1"}
    message = encode(json.dumps(header).encode()) + b"." + encode(json.dumps(payload).encode())
    key = signing_dir() / f'AuthKey_{header["kid"]}.p8'
    signature = run("openssl", "dgst", "-sha256", "-sign", str(key), input=message)
    return (message + b"." + encode(jose_signature(signature))).decode()


def call(method, path, body=None):
    if path.startswith("/") and not path.startswith("//"):
        url = API + path
    elif path.startswith(API + "/"):
        url = path
    else:
        raise ValueError("Unexpected App Store Connect URL")
    data = json.dumps(body).encode() if body is not None else None
    request = urllib.request.Request(url, data=data, method=method,
                                     headers={"Authorization": "Bearer " + token(), "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            return json.load(response)
    except urllib.error.HTTPError as error:
        detail = ""
        try:
            errors = json.load(error).get("errors", [])
            detail = "; ".join(e.get("detail") or e.get("title", "") for e in errors)[:300]
        except Exception:
            pass
        if error.code in (401, 403):
            raise SetupNeeded(f"Apple refused the API key ({error.code}). For Moodroll the key needs the Admin or "
                              f"App Manager role so it can register the App ID and profile. {detail}") from None
        raise RuntimeError(f"Apple API {method} {path.split('?')[0]} returned HTTP {error.code}. {detail}") from None


def pages(path):
    included = []
    while path:
        page = call("GET", path)
        included.extend(page.get("included", []))
        yield page["data"], included
        path = page.get("links", {}).get("next")


def all_rows(path):
    rows, included = [], []
    for data, inc in pages(path):
        rows.extend(data)
        included = inc
    return rows, included


# ---------------------------------------------------------------- steps

def prepare():
    missing = [name for name in SECRETS if not os.environ.get(name)]
    if missing:
        raise SetupNeeded("Add these GitHub Actions secrets to jxmils/Moodroll before uploading: " + ", ".join(missing))
    key_id = os.environ["APP_STORE_CONNECT_KEY_ID"].strip()
    if not re.fullmatch(r"[A-Za-z0-9]+", key_id):
        raise ValueError("Invalid App Store Connect key ID")
    if not re.fullmatch(r"[0-9a-fA-F-]{36}", os.environ["APP_STORE_CONNECT_ISSUER_ID"].strip()):
        raise ValueError("APP_STORE_CONNECT_ISSUER_ID should be the Issuer ID (a UUID) shown above the keys list")
    folder = signing_dir()
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    private_file(folder / f"AuthKey_{key_id}.p8", os.environ["APP_STORE_CONNECT_PRIVATE_KEY"].replace("\\n", "\n").encode())
    run("openssl", "pkey", "-in", str(folder / f"AuthKey_{key_id}.p8"), "-noout")
    p12 = base64.b64decode("".join(os.environ["BUILD_CERTIFICATE_BASE64"].split()), validate=True)
    private_file(folder / "distribution.p12", p12)
    password = base64.b64encode(os.urandom(32)).decode()
    keychain = str(folder / "distribution.keychain-db")
    run("security", "create-keychain", "-p", password, keychain)
    run("security", "set-keychain-settings", "-lut", "21600", keychain)
    run("security", "unlock-keychain", "-p", password, keychain)
    run("security", "import", str(folder / "distribution.p12"), "-P", os.environ["P12_PASSWORD"],
        "-A", "-t", "cert", "-f", "pkcs12", "-k", keychain)
    run("security", "set-key-partition-list", "-S", "apple-tool:,apple:,codesign:", "-s", "-k", password, keychain)
    original = re.findall(r'"([^"]+)"', run("security", "list-keychains", "-d", "user").decode())
    run("security", "list-keychains", "-d", "user", "-s", keychain, *original)
    if b"0 valid identities found" in run("security", "find-identity", "-v", "-p", "codesigning", keychain):
        raise ValueError("The .p12 must hold a valid Apple Distribution certificate and its private key")
    pem = run("security", "find-certificate", "-a", "-c", "Apple Distribution", "-p", keychain).decode()
    bodies = re.findall(r"-----BEGIN CERTIFICATE-----\s*(.*?)\s*-----END CERTIFICATE-----", pem, re.S)
    if not bodies:
        raise ValueError("The .p12 does not contain an Apple Distribution certificate")
    digests = [hashlib.sha256(base64.b64decode(body)).hexdigest() for body in bodies]
    private_file(folder / "certificates.json", json.dumps(digests).encode())
    print("Installed the App Store Connect key and the distribution certificate")


def install_profile(raw, team):
    folder = signing_dir()
    path = folder / "app.mobileprovision"
    private_file(path, raw)
    profile = plistlib.loads(run("security", "cms", "-D", "-i", str(path)))
    validate_profile(profile, BUNDLE, team)
    certificates = {hashlib.sha256(cert).hexdigest() for cert in profile["DeveloperCertificates"]}
    if not certificates & set(json.loads((folder / "certificates.json").read_text())):
        raise ValueError("The provisioning profile was not made with the distribution certificate in the .p12")
    for relative in ["Developer/Xcode/UserData/Provisioning Profiles", "MobileDevice/Provisioning Profiles"]:
        destination = Path.home() / "Library" / relative
        destination.mkdir(parents=True, exist_ok=True)
        private_file(destination / f'{profile["UUID"]}.mobileprovision', raw)
    private_file(folder / "profile-uuid", profile["UUID"].encode())
    options = {"method": "app-store-connect", "destination": "export", "teamID": team,
               "signingStyle": "manual", "signingCertificate": "Apple Distribution",
               "provisioningProfiles": {BUNDLE: profile["UUID"]},
               "manageAppVersionAndBuildNumber": False, "uploadSymbols": True, "stripSwiftSymbols": True}
    private_file(folder / "ExportOptions.plist", plistlib.dumps(options))
    env_out("APPLE_PROFILE_UUID", profile["UUID"])


def profile():
    team = os.environ["APPLE_TEAM_ID"]
    override = os.environ.get("APP_PROVISION_PROFILE_BASE64")
    if override:
        install_profile(base64.b64decode("".join(override.split()), validate=True), team)
        print("Using the provisioning profile from the APP_PROVISION_PROFILE_BASE64 secret")
        return
    query = urllib.parse.urlencode({"filter[identifier]": BUNDLE, "filter[platform]": "IOS", "limit": 200})
    rows, _ = all_rows("/v1/bundleIds?" + query)
    bundle = exact_bundle(rows, BUNDLE)
    if bundle is None:
        bundle = call("POST", "/v1/bundleIds", {"data": {"type": "bundleIds", "attributes": {
            "identifier": BUNDLE, "name": APP_NAME, "platform": "IOS"}}})["data"]
        print(f"Registered the App ID {BUNDLE}")
    digests = {bytes.fromhex(d) for d in json.loads((signing_dir() / "certificates.json").read_text())}
    query = urllib.parse.urlencode({"filter[certificateType]": "DISTRIBUTION,IOS_DISTRIBUTION", "limit": 200})
    certificates, _ = all_rows("/v1/certificates?" + query)
    certificate = None
    for digest in digests:
        certificate = certificate or matching_certificate(certificates, digest)
    if certificate is None:
        raise SetupNeeded("The distribution certificate in BUILD_CERTIFICATE_BASE64 is not one of this team's "
                          "certificates in App Store Connect (revoked or from another team)")
    query = urllib.parse.urlencode({"filter[name]": PROFILE_NAME, "filter[profileType]": "IOS_APP_STORE",
                                    "include": "bundleId,certificates", "fields[certificates]": "serialNumber",
                                    "limit": 200})
    profiles, _ = all_rows("/v1/profiles?" + query)
    chosen = usable_profile(profiles, bundle["id"], certificate["id"])
    if chosen is None:
        stamp = dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%d")
        chosen = call("POST", "/v1/profiles", {"data": {
            "type": "profiles",
            "attributes": {"name": f"{PROFILE_NAME} {stamp}", "profileType": "IOS_APP_STORE"},
            "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": bundle["id"]}},
                              "certificates": {"data": [{"type": "certificates", "id": certificate["id"]}]}}}})["data"]
        print("Created a new App Store provisioning profile for Moodroll")
    else:
        print("Reusing the existing App Store provisioning profile for Moodroll")
    install_profile(base64.b64decode(chosen["attributes"]["profileContent"]), team)


def number():
    query = urllib.parse.urlencode({"filter[bundleId]": BUNDLE, "limit": 10})
    apps = [row for row in call("GET", "/v1/apps?" + query)["data"] if row["attributes"]["bundleId"] == BUNDLE]
    if not apps:
        raise SetupNeeded(f"No App Store Connect app uses {BUNDLE} yet. Create it once: App Store Connect > Apps > "
                          f"+ > New App, iOS, name Moodroll, bundle ID {BUNDLE}, SKU moodroll. Then run the workflow again.")
    app_id = apps[0]["id"]
    rows, _ = all_rows("/v1/builds?" + urllib.parse.urlencode({"filter[app]": app_id, "limit": 200}))
    value = next_build([row["attributes"]["version"] for row in rows])
    env_out("APPLE_APP_ID", app_id)
    env_out("APPLE_BUILD_NUMBER", value)
    print(f"Building Moodroll {os.environ['APPLE_APP_VERSION']} ({value}) for app {app_id}")


def verify():
    app = Path("build/Moodroll.xcarchive/Products/Applications/Moodroll.app")
    info = plistlib.loads((app / "Info.plist").read_bytes())
    for key, expected in [("CFBundleIdentifier", BUNDLE), ("CFBundleVersion", os.environ["APPLE_BUILD_NUMBER"]),
                          ("CFBundleShortVersionString", os.environ["APPLE_APP_VERSION"])]:
        if info.get(key) != expected:
            raise ValueError(f"Signed app has an unexpected {key}")
    entitlements = plistlib.loads(run("codesign", "-d", "--entitlements", ":-", str(app)))
    if entitlements.get("get-task-allow"):
        raise ValueError("Signed app is a development build")
    if entitlements.get("application-identifier") != f'{os.environ["APPLE_TEAM_ID"]}.{BUNDLE}':
        raise ValueError("Signed app has the wrong application identifier")
    run("codesign", "--verify", "--strict", str(app))
    print("Verified the signed app's identifier, versions and signature")


def wait():
    deadline = time.monotonic() + 1200
    value = os.environ["APPLE_BUILD_NUMBER"]
    receipt = {"app_id": os.environ["APPLE_APP_ID"], "version": os.environ["APPLE_APP_VERSION"],
               "build_number": value, "commit": os.environ.get("GITHUB_SHA", ""), "upload_accepted": True,
               "processing_state": "PENDING"}
    path = Path("build/apple-upload-receipt.json")
    path.write_text(json.dumps(receipt, indent=2) + "\n")
    query = "/v1/builds?" + urllib.parse.urlencode({"filter[app]": receipt["app_id"], "filter[version]": value, "limit": 10})
    while time.monotonic() < deadline:
        matches = call("GET", query)["data"]
        if matches:
            build = matches[0]
            state = build["attributes"]["processingState"]
            receipt.update(build_id=build["id"], processing_state=state)
            path.write_text(json.dumps(receipt, indent=2) + "\n")
            if state == "VALID":
                print(f"Apple processed Moodroll {receipt['version']} ({value}); it is in TestFlight")
                summary = os.environ.get("GITHUB_STEP_SUMMARY")
                if summary:
                    with open(summary, "a") as handle:
                        handle.write(f"## Moodroll uploaded\n\nVersion {receipt['version']}, build {value}. Apple processing: VALID.\n\n"
                                     f"[Open TestFlight](https://appstoreconnect.apple.com/apps/{receipt['app_id']}/testflight/ios)\n")
                return
            if state in ("FAILED", "INVALID"):
                raise RuntimeError(f"Apple accepted the upload but processing ended as {state}; see App Store Connect")
        time.sleep(30)
    raise RuntimeError("Apple accepted the upload; processing is still pending. Check TestFlight before uploading again")


def cleanup():
    folder = signing_dir()
    uuid_file = folder / "profile-uuid"
    if uuid_file.exists():
        uuid = uuid_file.read_text().strip()
        if re.fullmatch(r"[A-Fa-f0-9-]{36}", uuid):
            for relative in ["Developer/Xcode/UserData/Provisioning Profiles", "MobileDevice/Provisioning Profiles"]:
                (Path.home() / "Library" / relative / f"{uuid}.mobileprovision").unlink(missing_ok=True)
    keychain = folder / "distribution.keychain-db"
    try:
        if keychain.exists():
            run("security", "delete-keychain", str(keychain))
    finally:
        shutil.rmtree(folder, ignore_errors=True)


if __name__ == "__main__":
    steps = {"prepare": prepare, "profile": profile, "number": number, "verify": verify, "wait": wait, "cleanup": cleanup}
    try:
        steps[sys.argv[1]]()
    except SetupNeeded as error:
        print(f"::error title=Setup needed::{error}", file=sys.stderr)
        sys.exit(1)
    except (RuntimeError, ValueError, KeyError) as error:
        print(f"::error::{error}", file=sys.stderr)
        sys.exit(1)
