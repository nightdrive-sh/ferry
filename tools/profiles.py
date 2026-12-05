#!/usr/bin/env python3
"""tools/profiles.py BASE.plist OUT.plist BUNDLE_ID... — App Store profiles for the distribution keychain's certificate,
made and installed with the App Store Connect API key, and the export's options to sign with them (#4406). A copy of
nightdrive-companion's tools/profiles.py, which made the keychain (its tools/signing-setup.sh).

ios/build.sh's export signs manually: Xcode's automatic signing keeps profiles that name only the team's cloud-managed
certificate, which the API key may not use ("Cloud signing permission error"). So each bundle gets a profile of its
own, "<bundle id> App Store (API)", naming the certificate in the team's distribution keychain. One that is missing,
invalid (a capability changed), near its end or without that certificate is deleted and made again; the profile is
written where Xcode looks. OUT.plist is BASE.plist with signingStyle manual, the certificate and the profiles.
Runs on the Mac with ASC_KEY_ID and ASC_ISSUER_ID in the environment (tools/signing-check.sh's checks first).
"""
from __future__ import annotations

import base64
import os
import plistlib
import subprocess
import sys
import time
import urllib.parse

from asc import APIError, call

KEYCHAIN = os.path.expanduser("~/Library/Keychains/team-distribution.keychain-db")
PROFILE_DIRS = [os.path.expanduser("~/Library/Developer/Xcode/UserData/Provisioning Profiles"),
                os.path.expanduser("~/Library/MobileDevice/Provisioning Profiles")]
MIN_DAYS_LEFT = 14


def keychain_certificate() -> str:
    """The keychain's Apple Distribution certificate, base64 DER as App Store Connect gives it."""
    pem = subprocess.run(["security", "find-certificate", "-c", "Apple Distribution", "-p", KEYCHAIN],
                         capture_output=True, text=True, check=True).stdout
    return "".join(line for line in pem.splitlines() if not line.startswith("-----"))


def certificate_id(content: str) -> str:
    answer = call("GET", "/v1/certificates?limit=200&filter[certificateType]=DISTRIBUTION"
                         "&fields[certificates]=certificateContent")
    for cert in answer["data"]:
        if cert["attributes"]["certificateContent"] == content:
            return cert["id"]
    sys.exit("ERROR: the distribution keychain's certificate isn't the team's any more (revoked?): "
             f"remove {KEYCHAIN} and run nightdrive-companion's tools/signing-setup.sh")


def bundle_id(identifier: str) -> str:
    answer = call("GET", "/v1/bundleIds?limit=200&filter[identifier]=" + urllib.parse.quote(identifier))
    for bundle in answer["data"]:
        if bundle["attributes"]["identifier"] == identifier:     # the filter also matches longer ones
            return bundle["id"]
    sys.exit(f"ERROR: no App ID {identifier} in the team: register it at developer.apple.com")


def usable(profile: dict, cert: str) -> bool:
    attrs = profile["attributes"]
    if attrs["profileState"] != "ACTIVE":
        return False
    expires = time.mktime(time.strptime(attrs["expirationDate"][:19], "%Y-%m-%dT%H:%M:%S"))
    if expires - time.time() < MIN_DAYS_LEFT * 86400:
        return False
    certs = call("GET", f"/v1/profiles/{profile['id']}/certificates?fields[certificates]=certificateType")
    return any(c["id"] == cert for c in certs["data"])


def profile_for(identifier: str, cert: str) -> tuple[str, bytes]:
    """(name, content) of a usable profile, made again when the one there won't do."""
    name = f"{identifier} App Store (API)"
    answer = call("GET", "/v1/profiles?limit=20&filter[name]=" + urllib.parse.quote(name)
                         + "&fields[profiles]=name,profileState,expirationDate,profileContent")
    for profile in answer["data"]:
        if profile["attributes"]["name"] != name:
            continue
        if usable(profile, cert):
            return name, base64.b64decode(profile["attributes"]["profileContent"])
        print(f"    {name}: no longer usable, made again")
        call("DELETE", f"/v1/profiles/{profile['id']}")
    made = call("POST", "/v1/profiles", {"data": {
        "type": "profiles",
        "attributes": {"name": name, "profileType": "IOS_APP_STORE"},
        "relationships": {
            "bundleId": {"data": {"type": "bundleIds", "id": bundle_id(identifier)}},
            "certificates": {"data": [{"type": "certificates", "id": cert}]}}}})
    return name, base64.b64decode(made["data"]["attributes"]["profileContent"])


def install(content: bytes) -> None:
    """Under its UUID, where Xcode finds profiles (Xcode 16 and later: UserData; before: MobileDevice)."""
    xml = subprocess.run(["security", "cms", "-D"], input=content, capture_output=True, check=True).stdout
    uuid = plistlib.loads(xml)["UUID"]
    for folder in PROFILE_DIRS:
        os.makedirs(folder, exist_ok=True)
        with open(os.path.join(folder, uuid + ".mobileprovision"), "wb") as f:
            f.write(content)


def main() -> int:
    if len(sys.argv) < 4:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    base, out, identifiers = sys.argv[1], sys.argv[2], sys.argv[3:]
    try:
        cert = certificate_id(keychain_certificate())
        profiles = {}
        for identifier in identifiers:
            name, content = profile_for(identifier, cert)
            install(content)
            profiles[identifier] = name
            print(f"    {identifier}: {name}")
    except APIError as e:
        print(f"ERROR: App Store Connect: {e}", file=sys.stderr)
        return 1
    with open(base, "rb") as f:
        options = plistlib.load(f)
    options.update(signingStyle="manual", signingCertificate="Apple Distribution", provisioningProfiles=profiles)
    with open(out, "wb") as f:
        plistlib.dump(options, f)
    return 0


if __name__ == "__main__":
    sys.exit(main())
