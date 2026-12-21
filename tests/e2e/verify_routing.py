"""Check the shared proxy's public routes: TraceLens, CareerOS, the root redirect and 404s.

Usage:  python tests/e2e/verify_routing.py https://16.178.65.23
Standard library only. Works against production and the local rehearsal (scripts/verify_routing.sh).
Certificates are always validated; if this Python has no root certificates (python.org builds on macOS),
set SSL_CERT_FILE to certifi's bundle, as verify_public.sh does.
"""

import json
import re
import sys
import urllib.error
import urllib.request
from urllib.parse import urljoin, urlsplit


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *_args):
        return None


OPENER = urllib.request.build_opener(NoRedirect)
failures = 0


def get(url):
    try:
        with OPENER.open(url, timeout=30) as resp:
            return resp.status, resp.headers, resp.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as err:
        return err.code, err.headers, err.read().decode("utf-8", "replace")


def check(name, ok, detail=""):
    global failures
    failures += not ok
    print(f"{'PASS' if ok else 'FAIL'}  {name}" + (f"  ({detail})" if detail else ""), flush=True)


def check_redirect(origin, path, code, target):
    status, headers, _ = get(origin + path)
    location = headers.get("Location", "")
    check(f"{path} redirects to {target} with {code}", status == code and location == target, f"{status} {location}")


def main():
    origin = sys.argv[1].rstrip("/")

    check_redirect(origin, "/", 302, "/tracelens/")
    check_redirect(origin, "/tracelens", 308, "/tracelens/")
    check_redirect(origin, "/careeros", 308, "/careeros/")

    status, headers, body = get(origin + "/tracelens/")
    csp = headers.get("Content-Security-Policy", "")
    check("/tracelens/ serves TraceLens", status == 200 and "<title>TraceLens" in body, str(status))
    check("/tracelens/ has TraceLens's security headers",
          "sha256-" in csp and headers.get("X-Frame-Options") == "DENY" and headers.get("Server") is None)
    refs = re.findall(r'(?:src|href)="([^"#]+)"', body)
    check("page references JS, CSS and an icon", len(refs) >= 3, ", ".join(refs))
    for ref in refs:
        url = urljoin(origin + "/tracelens/", ref)
        status, headers, _ = get(url)
        path = urlsplit(url).path
        check(f"asset {path}", path.startswith("/tracelens/") and status == 200
              and "text/html" not in headers.get("Content-Type", ""), str(status))

    for path in ("/tracelens/api/ready", "/api/ready"):  # the second is the temporary pre-migration URL
        status, _, body = get(origin + path)
        check(f"{path} reports ready", status == 200 and json.loads(body).get("ready") is True, str(status))
    status, headers, _ = get(origin + "/tracelens/api/health/")
    check("app-generated redirect keeps the prefix",
          status == 307 and urlsplit(headers.get("Location", "")).path == "/tracelens/api/health", headers.get("Location", ""))
    status, _, body = get(origin + "/tracelens/openapi.json")
    check("OpenAPI lists the prefixed server", status == 200 and json.loads(body).get("servers") == [{"url": "/tracelens"}])
    check("prefix is not accepted twice", get(origin + "/tracelens/tracelens/api/ready")[0] == 404)

    status, headers, body = get(origin + "/careeros/")
    csp = headers.get("Content-Security-Policy", "")
    check("/careeros/ serves CareerOS, not TraceLens", status == 200 and "TraceLens" not in body, str(status))
    check("/careeros/ keeps its own security headers",
          "'unsafe-inline'" in csp and "sha256-" not in csp and "microphone=(self)" in headers.get("Permissions-Policy", ""))
    status, _, _ = get(origin + "/careeros/api/ready")
    check("/careeros/api/ready", status == 200, str(status))

    for path in ("/guardianswarm/", "/assets/", "/tracelensx", "/does-not-exist"):
        status, _, _ = get(origin + path)
        check(f"{path} is 404 (no catch-all)", status == 404, str(status))

    print(f"\n{'ALL PASSED' if not failures else f'{failures} FAILED'}")
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
