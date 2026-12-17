"""Download raw beach water quality data from the California Open Data Portal.

Usage (from the repo root):
    python src/download.py            # download anything missing
    python src/download.py --force    # re-download everything
    python src/download.py --only beach_stations.csv

Files land in data/raw/ (gitignored). Each run updates data/raw/manifest.json
with the source URL, download time, size and SHA-256 hash of every file, so
results can always be traced back to an exact version of the data.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

import requests

REPO_ROOT = Path(__file__).resolve().parents[1]
RAW_DIR = REPO_ROOT / "data" / "raw"
MANIFEST_PATH = RAW_DIR / "manifest.json"

CHUNK_SIZE = 1024 * 1024  # 1 MB
TIMEOUT = (15, 300)       # (connect, read) seconds
MAX_RETRIES = 3

# State Water Resources Control Board, "Beach Advisories (Postings and Closures)
# and Beach Water Quality Monitoring" dataset (ID b9c8ce91-...).
# Each file lists URLs to try in order: the portal serves the same resource
# from data.ca.gov and publish.data.ca.gov.
_DATASET = "dataset/b9c8ce91-40ff-4ad3-8164-bc17c46afb44/resource"
_HOSTS = ["https://data.ca.gov", "https://publish.data.ca.gov"]
_GHCN = "https://www.ncei.noaa.gov/data/global-historical-climatology-network-daily/access"


def _urls(path: str) -> list[str]:
    return [f"{host}/{path}" for host in _HOSTS]


SOURCES: dict[str, list[str]] = {
    # ~1.75 GB: one row per bacteria sample result
    "beach_results.csv": _urls(
        f"{_DATASET}/7bd961cf-abe4-433b-8033-378161237ff3/download/beach-monitoring-results.csv"
    ),
    # Station locations (lat/lon), beach name, county, monitoring agency
    "beach_stations.csv": _urls(
        f"{_DATASET}/98e628ff-d012-4982-ad32-b9f9ad8ab524/download/beach-monitoring-stations.csv"
    ),
    # Advisories, postings and closures
    "beach_advisories.csv": _urls(
        f"{_DATASET}/d5cd6a23-829c-426d-a63e-689a55a3db9c/download/beach-advisories.csv"
    ),
    # Beach-level attributes (EPA beach IDs, county, region)
    "beach_info.csv": _urls(
        f"{_DATASET}/fcbc9250-06e3-437d-b0c6-3cc5ddde93fc/download/beach-information-csv.csv"
    ),
    # Documentation
    "beachwatch_data_dictionary.pdf": _urls(
        f"{_DATASET}/4744ce19-b2e6-48cc-9fe5-95f460bee7e0/download/beach-watch-data-dictionary.pdf"
    ),
    # NOAA GHCN-Daily rain gauges. PRCP is daily precipitation in tenths of mm.
    # North gauge: Bolsa Chica, Newport (15S, 9S), Corona del Mar, The Wedge
    "rain_newport_harbor_USC00046175.csv": [
        f"{_GHCN}/USC00046175.csv"
    ],
    # South gauge: Doheny / San Juan Creek (CoCoRaHS volunteer gauge)
    "rain_san_juan_capistrano_US1CAOR0070.csv": [
        f"{_GHCN}/US1CAOR0070.csv"
    ],
}


def download_file(url: str, dest: Path) -> None:
    """Stream url to dest in chunks, writing to a .part file first.

    The .part file is only renamed to dest once the download finishes, so an
    interrupted run never leaves a truncated file that looks complete.
    """
    tmp = dest.with_name(dest.name + ".part")
    with requests.get(url, stream=True, timeout=TIMEOUT) as r:
        r.raise_for_status()
        total = int(r.headers.get("Content-Length", 0))
        done = 0
        next_report = 50 * CHUNK_SIZE
        with open(tmp, "wb") as f:
            for chunk in r.iter_content(chunk_size=CHUNK_SIZE):
                f.write(chunk)
                done += len(chunk)
                if done >= next_report:
                    pct = f" ({done / total:.0%})" if total else ""
                    print(f"    {done / CHUNK_SIZE:,.0f} MB{pct}", flush=True)
                    next_report += 50 * CHUNK_SIZE
    tmp.replace(dest)


def download_with_fallback(urls: list[str], dest: Path) -> str:
    """Try each URL (with retries) until one succeeds; return the URL used."""
    last_error: Exception | None = None
    for url in urls:
        for attempt in range(1, MAX_RETRIES + 1):
            try:
                print(f"  GET {url} (attempt {attempt})")
                download_file(url, dest)
                return url
            except requests.RequestException as e:
                last_error = e
                print(f"    failed: {e}")
                if attempt < MAX_RETRIES:
                    time.sleep(2 ** attempt)
    raise RuntimeError(f"All URLs failed for {dest.name}: {last_error}")


def sha256_of(path: Path) -> str:
    """Hash the file in chunks so large files never load fully into memory."""
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(CHUNK_SIZE), b""):
            h.update(chunk)
    return h.hexdigest()


def load_manifest() -> dict:
    if MANIFEST_PATH.exists():
        return json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
    return {}


def save_manifest(manifest: dict) -> None:
    MANIFEST_PATH.write_text(json.dumps(manifest, indent=2), encoding="utf-8")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--force", action="store_true",
                        help="re-download files that already exist")
    parser.add_argument("--only", nargs="+", choices=sorted(SOURCES),
                        help="download only these files")
    args = parser.parse_args()

    RAW_DIR.mkdir(parents=True, exist_ok=True)
    manifest = load_manifest()
    targets = args.only or list(SOURCES)
    failures = []

    for name in targets:
        dest = RAW_DIR / name
        if dest.exists() and not args.force:
            print(f"[skip] {name} already exists (use --force to re-download)")
            continue

        print(f"[download] {name}")
        try:
            used_url = download_with_fallback(SOURCES[name], dest)
        except RuntimeError as e:
            print(f"[error] {e}")
            failures.append(name)
            continue

        manifest[name] = {
            "url": used_url,
            "downloaded_at_utc": datetime.now(timezone.utc).isoformat(timespec="seconds"),
            "bytes": dest.stat().st_size,
            "sha256": sha256_of(dest),
        }
        save_manifest(manifest)  # save after each file so progress isn't lost
        print(f"[done] {name}: {manifest[name]['bytes'] / CHUNK_SIZE:,.1f} MB")

    if failures:
        print(f"\n{len(failures)} file(s) failed: {', '.join(failures)}")
        return 1
    print(f"\nAll done. Manifest: {MANIFEST_PATH.relative_to(REPO_ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
