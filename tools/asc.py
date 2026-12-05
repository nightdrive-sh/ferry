#!/usr/bin/env python3
"""tools/asc.py METHOD PATH [JSON] — one App Store Connect API call with the team's API key, its answer on stdout.

Runs on the Mac (the key is there, ~/.appstoreconnect/private_keys/AuthKey_<ASC_KEY_ID>.p8) with its system Python:
stdlib only, the ES256 token signed with openssl, as the Mac has no `cryptography`. ASC_KEY_ID and ASC_ISSUER_ID
come from the environment (ios/build.sh reads them from ios/.env). A copy of nightdrive-companion's tools/asc.py.
  tools/asc.py GET '/v1/certificates?limit=50'
"""
from __future__ import annotations

import base64
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.request


def b64(data: bytes) -> bytes:
    return base64.urlsafe_b64encode(data).rstrip(b"=")


def der_integer(der: bytes, i: int) -> tuple[bytes, int]:
    n = der[i + 1]
    return der[i + 2:i + 2 + n].lstrip(b"\0").rjust(32, b"\0"), i + 2 + n


def token(key_id: str, issuer: str) -> str:
    key = os.path.expanduser(f"~/.appstoreconnect/private_keys/AuthKey_{key_id}.p8")
    head = b64(json.dumps({"alg": "ES256", "kid": key_id, "typ": "JWT"}).encode())
    now = int(time.time())
    claims = b64(json.dumps({"iss": issuer, "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"}).encode())
    signing_input = head + b"." + claims
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", key], input=signing_input,
                         capture_output=True, check=True).stdout
    # openssl gives DER, SEQUENCE { INTEGER r, INTEGER s }; a JWT wants r || s, 32 bytes each
    i = 2 if der[1] < 0x80 else 3
    r, i = der_integer(der, i)
    s, _ = der_integer(der, i)
    return (signing_input + b"." + b64(r + s)).decode()


class APIError(Exception):
    pass


def call(method: str, path: str, body: dict | None = None) -> dict:
    """The answer's JSON ({} for an empty one); APIError with Apple's message for an HTTP error."""
    req = urllib.request.Request(
        "https://api.appstoreconnect.apple.com" + path, method=method,
        data=json.dumps(body).encode() if body is not None else None,
        headers={"Authorization": "Bearer " + token(os.environ["ASC_KEY_ID"], os.environ["ASC_ISSUER_ID"]),
                 "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=60) as answer:
            text = answer.read().decode()
    except urllib.error.HTTPError as e:
        raise APIError(f"{method} {path}: {e.code} {e.read().decode()}") from None
    return json.loads(text) if text.strip() else {}


def main() -> int:
    if len(sys.argv) < 3:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    try:
        answer = call(sys.argv[1], sys.argv[2], json.loads(sys.argv[3]) if len(sys.argv) > 3 else None)
    except APIError as e:
        print(f"asc.py: {e}", file=sys.stderr)
        return 1
    json.dump(answer, sys.stdout, indent=2)
    return 0


if __name__ == "__main__":
    sys.exit(main())
