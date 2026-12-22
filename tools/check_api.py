"""Check the public endpoints used to diagnose CalBalance startup failures.

Run python tools/check_api.py https://your-service.onrender.com
or python tools/check_api.py http://127.0.0.1:8000 for local development.
Does not log in, modify data or print the response body.
"""

import argparse
import json
import sys
from time import monotonic
from urllib.error import HTTPError, URLError
from urllib.parse import urlsplit
from urllib.request import urlopen


def check(base, path):
    started = monotonic()
    try:
        response = urlopen(base + path, timeout=90)
    except HTTPError as error:
        # Inspect error headers before attempting to decode HTML as JSON.
        response = error
    except (URLError, OSError) as error:
        print(f"{path}: connection failed ({error})", file=sys.stderr)
        return False

    with response:
        headers = response.headers
        print(f"{path}: HTTP {response.status}, {monotonic() - started:.2f}s")
        if headers.get("cf-mitigated") == "challenge":
            print("Cloudflare challenge. Check service access before retrying.")
            print("Ray ID:", headers.get("cf-ray", "unavailable"))
            return False
        if response.status == 429:
            print("Rate limited. Retry-After:", headers.get("Retry-After", "not specified"))
            return False
        if response.status != 200:
            print("Check the service status and deployment logs.")
            return False
        if headers.get_content_type() != "application/json":
            print("Expected JSON, received", headers.get_content_type())
            return False
        try:
            data = json.load(response)
        except (ValueError, OSError) as error:
            print("Cannot read JSON:", error)
            return False

    if path == "/health":
        valid = isinstance(data, dict) and data.get("ok") is True
    else:
        valid = isinstance(data, list) and bool(data) and all(
            isinstance(item, dict) and item.get("title") for item in data
        )
    if not valid:
        print(f"Unexpected {path} response structure.")
    return valid


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("base", help="API origin without a path or credentials")
    args = parser.parse_args()
    origin = urlsplit(args.base)
    if (origin.scheme not in {"http", "https"} or not origin.hostname
            or origin.username is not None or origin.path.strip("/")
            or origin.query or origin.fragment):
        parser.error("Provide an HTTP(S) origin only.")
    for path in ("/health", "/formulas"):
        if not check(args.base.rstrip("/"), path):
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
