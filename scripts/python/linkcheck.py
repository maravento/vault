#!/usr/bin/env python3
# maravento.com
# FILE: linkcheck.py
"""
------------
linkcheck.py
------------
Recursively crawls a public website and detects broken links.
Classifies every error by type: HTTP errors (4xx/5xx),
broken redirects, timeouts, SSL failures, DNS failures,
and connection errors.
Only links to pages on the same domain are checked. External links
and files such as images, PDF, CSS or JS are skipped.

Usage: python linkcheck.py [URL]
Replace: BASE_URL
"""

import sys
import requests
from requests.exceptions import (
    Timeout, ConnectionError, SSLError, TooManyRedirects
)
from bs4 import BeautifulSoup
from urllib.parse import urljoin, urlparse
from collections import deque, defaultdict
from datetime import datetime

# ============================================================
#  CONFIGURATION — edit these values before running
# ============================================================
BASE_URL = "https://www.anysite.com"      # Target website URL
# Maximum pages to crawl (set to None for unlimited)
MAX_PAGES = 500
TIMEOUT = 10                             # Seconds to wait for a response
# Seconds between requests (0 = no delay)
REQUEST_DELAY = 0
# ============================================================

HEADERS = {
    "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
                  "AppleWebKit/537.36 (KHTML, like Gecko) "
                  "Chrome/120.0.0.0 Safari/537.36",
    "Accept": "text/html,application/xhtml+xml,application/xml;"
              "q=0.9,*/*;q=0.8",
    "Accept-Language": "en-US,en;q=0.9",
}

SKIP_EXTENSIONS = (
    ".jpg", ".jpeg", ".png", ".gif", ".svg", ".ico",
    ".pdf", ".docx", ".xlsx", ".zip", ".mp4", ".css", ".js",
    ".woff", ".woff2", ".ttf", ".eot", ".otf",
)

ERROR_LABELS = {
    "redirect_broken":    "Broken Redirect (3xx — no valid destination)",
    "too_many_redirects": "Too Many Redirects",
    "400": "400 Bad Request",
    "401": "401 Unauthorized (login required)",
    "403": "403 Forbidden (access denied)",
    "404": "404 Not Found",
    "405": "405 Method Not Allowed",
    "408": "408 Request Timeout",
    "410": "410 Gone (permanently removed)",
    "429": "429 Too Many Requests (rate limited)",
    "4xx": "4xx Client Error (other)",
    "500": "500 Internal Server Error",
    "502": "502 Bad Gateway",
    "503": "503 Service Unavailable",
    "504": "504 Gateway Timeout",
    "5xx": "5xx Server Error (other)",
    "ssl":     "SSL/TLS Error (invalid or expired certificate)",
    "dns":     "DNS Error (domain not resolved)",
    "refused": "Connection Refused",
    "timeout": "Timeout (no response)",
    "conn":    "Connection Error (other)",
}


def normalize_url(url):
    p = urlparse(url)
    return p._replace(fragment="").geturl()


def same_domain(url, base_domain):
    return urlparse(url).netloc == base_domain


def classify_http(status):
    if status < 300:
        return None
    mapping = {
        400: "400", 401: "401", 403: "403", 404: "404",
        405: "405", 408: "408", 410: "410", 429: "429",
        500: "500", 502: "502", 503: "503", 504: "504",
    }
    if status in mapping:
        return mapping[status]
    if 400 <= status < 500:
        return "4xx"
    if 500 <= status < 600:
        return "5xx"
    return None


def check_link(url, session):
    try:
        resp = session.get(url, timeout=TIMEOUT, allow_redirects=False)

        if 300 <= resp.status_code < 400:
            location = resp.headers.get("Location", "").strip()
            if not location:
                return resp.status_code, "redirect_broken", None
            try:
                final = session.get(url, timeout=TIMEOUT, allow_redirects=True)
                error = classify_http(final.status_code)
                return final.status_code, error if error else None, final
            except KeyboardInterrupt:
                raise
            except Timeout:
                return None, "timeout", None
            except SSLError:
                return None, "ssl", None
            except TooManyRedirects:
                return None, "too_many_redirects", None
            except Exception:
                return None, "redirect_broken", None

        error = classify_http(resp.status_code)
        return resp.status_code, error, resp

    except KeyboardInterrupt:
        raise
    except Timeout:
        return None, "timeout", None
    except SSLError:
        return None, "ssl", None
    except ConnectionError as e:
        msg = str(e).lower()
        if any(x in msg for x in ["nodename nor servname",
                                  "name or service not known",
                                  "getaddrinfo", "name resolution"]):
            return None, "dns", None
        if any(x in msg for x in ["connection refused", "actively refused"]):
            return None, "refused", None
        return None, "conn", None
    except Exception:
        return None, "conn", None


def collect_links(resp, domain):
    try:
        resp.raise_for_status()
        resp.encoding = resp.apparent_encoding or resp.encoding
        content_type = resp.headers.get("Content-Type", "")
        parser = ("xml" if any(x in content_type
                               for x in ("xml", "rss", "atom"))
                  else "html.parser")
        soup = BeautifulSoup(resp.text, parser)
        links = set()
        # Relative links resolve against <base href> when the page has one
        base_url = resp.url
        base_tag = soup.find("base", href=True)
        if base_tag and parser == "html.parser":
            try:
                base_url = urljoin(resp.url, base_tag["href"])
            except ValueError:
                pass
        for tag in soup.find_all("a", href=True):
            try:
                href = urljoin(base_url, tag["href"])
                norm = normalize_url(href)
                if norm.startswith("http") and same_domain(norm, domain):
                    path = urlparse(norm).path.lower()
                    if not any(path.endswith(e) for e in SKIP_EXTENSIONS):
                        links.add(norm)
            except ValueError:
                continue
        return links
    except KeyboardInterrupt:
        raise
    except Exception:
        return set()


def scan():
    import time

    url = sys.argv[1] if len(sys.argv) > 1 else BASE_URL

    parsed = urlparse(url)
    if not parsed.scheme or not parsed.netloc:
        print(f"ERROR: '{url}' is not a valid URL -abort")
        sys.exit(1)

    domain = parsed.netloc
    visited = set()
    pending = deque([normalize_url(url)])
    pending_set = {normalize_url(url)}
    broken = []
    by_type = defaultdict(list)

    session = requests.Session()
    session.headers.update(HEADERS)

    limit_label = str(MAX_PAGES) if MAX_PAGES is not None else "unlimited"
    print(f"\n🔍 Scanning for broken links")
    print(f"   Site     : {url}")
    print(f"   Max pages: {limit_label}\n")

    count = 0
    while pending and (MAX_PAGES is None or count < MAX_PAGES):
        current_url = pending.popleft()
        if current_url in visited:
            continue

        visited.add(current_url)
        count += 1
        print(f"[{count:>4}] {current_url}")

        status, error_key, resp = check_link(current_url, session)

        if error_key:
            label = ERROR_LABELS.get(error_key, "Unknown Error")
            broken.append((current_url, status, label))
            by_type[error_key].append((current_url, status))
            print(f"        ❌ {label}")
        else:
            # The start page may redirect: its final domain is the one to crawl
            if count == 1:
                domain = urlparse(resp.url).netloc
            new_links = collect_links(resp, domain)
            for link in new_links:
                if link not in visited and link not in pending_set:
                    pending.append(link)
                    pending_set.add(link)

        if REQUEST_DELAY > 0:
            time.sleep(REQUEST_DELAY)

    print("\n" + "="*65)
    print(f"📊 SUMMARY")
    print(f"   Pages scanned      : {count}")
    print(f"   Broken links found : {len(broken)}")

    if by_type:
        print(f"\n   Breakdown by error type:")
        for key, urls in sorted(by_type.items()):
            label = ERROR_LABELS.get(key, key)
            print(f"   {len(urls):>4}x  {label}")
    print("="*65)

    if broken:
        print(f"\n❌ Broken links grouped by error type:\n")
        for key, urls in sorted(by_type.items()):
            label = ERROR_LABELS.get(key, key)
            print(f"  ── {label} ({len(urls)}) ──")
            for u, status in urls:
                code = str(status) if status else "—"
                print(f"     [{code}] {u}")
            print()

        filename = ("broken_links_"
                    f"{datetime.now().strftime('%Y%m%d_%H%M%S')}.txt")
        try:
            with open(filename, "w", encoding="utf-8") as f:
                f.write("Broken Link Report\n")
                f.write("==================\n")
                f.write(f"Site scanned : {url}\n")
                f.write("Date         : "
                        f"{datetime.now().strftime('%Y-%m-%d %H:%M:%S')}\n")
                f.write(f"Pages scanned: {count}\n")
                f.write(f"Broken links : {len(broken)}\n\n")

                f.write("Breakdown by error type:\n")
                for key, urls in sorted(by_type.items()):
                    label = ERROR_LABELS.get(key, key)
                    f.write(f"  {len(urls):>3}x  {label}\n")
                f.write("\n")

                f.write("Broken links grouped by error type:\n")
                f.write("-"*60 + "\n\n")
                for key, urls in sorted(by_type.items()):
                    label = ERROR_LABELS.get(key, key)
                    f.write(f"── {label} ({len(urls)}) ──\n")
                    for u, status in urls:
                        code = str(status) if status else "—"
                        f.write(f"   [{code}] {u}\n")
                    f.write("\n")

            print(f"💾 Results saved to: {filename}")
        except OSError as e:
            print(f"⚠️  Could not save results to file: {e}")
    else:
        print("\n✅ No broken links found.")


if __name__ == "__main__":
    scan()
