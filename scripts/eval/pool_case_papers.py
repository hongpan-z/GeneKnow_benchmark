#!/usr/bin/env python3
"""
Build a per-case shared paper pool across the replicates of one case.

For a given case (e.g. case1) this script reads every
``discover_cases/case<X>_<run>/references/*_references.csv`` file, collects the
unique (url, hash_id) pairs, and writes
``discover_cases/papers/case<X>/url_id.csv``.

Because ``hash_url.py`` derives the hash ID from the URL, the same paper cited in
several replicates maps to the same hash_id, so each paper only needs to be
downloaded once into ``discover_cases/papers/case<X>/``.

By default, the script prompts for each missing paper: pressing Enter opens the
link and copies its hash_id to the clipboard, so the downloaded file can be saved
as ``<hash_id>.pdf`` (or .html/.htm/.md).

Usage:
    python pool_case_papers.py --cases_dir <discover_cases> --case 1
    python pool_case_papers.py --cases_dir <discover_cases> --case all
    python pool_case_papers.py --cases_dir <discover_cases> --case 1 --no-open --no-clipboard
"""

import argparse
import csv
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from hash_url import open_url, copy_to_clipboard


def choose_url(row):
    """Mirror the URL choice used by hash_url.py (prefer alternative_url)."""
    real_reference = (row.get("real_reference") or "").strip().lower()
    if real_reference == "false":
        return ""

    alternative = (row.get("alternative_url") or "").strip()
    if alternative:
        return alternative

    return (row.get("url") or "").strip()


def case_reference_files(cases_dir, case_number):
    pattern = f"case{case_number}_*/references/*_references.csv"
    return sorted(cases_dir.glob(pattern))


def collect_pool(reference_files):
    """Return (unique hash_id -> url, total rows, per-run unique count)."""
    pairs = {}
    total_rows = 0
    per_run = {}
    missing_hash = 0

    for path in reference_files:
        run_name = path.parent.parent.name
        run_ids = set()

        with open(path, "r", newline="", encoding="utf-8-sig") as handle:
            for row in csv.DictReader(handle):
                total_rows += 1
                if (row.get("real_reference") or "").strip().lower() == "false":
                    continue

                hash_id = (row.get("hash_id") or "").strip()
                if not hash_id:
                    missing_hash += 1
                    continue

                url = choose_url(row)
                if not url:
                    continue

                pairs.setdefault(hash_id, url)
                run_ids.add(hash_id)

        per_run[run_name] = run_ids

    return pairs, total_rows, per_run, missing_hash


def missing_papers(pairs, papers_dir):
    extensions = (".md", ".html", ".htm", ".pdf")
    missing = []
    for hash_id, url in sorted(pairs.items()):
        if not any((papers_dir / f"{hash_id}{ext}").exists() for ext in extensions):
            missing.append((hash_id, url))
    return missing


def prompt_for_missing(missing, papers_dir, open_links=True, use_clipboard=True):
    """Interactively open missing papers and copy their hash IDs."""
    if not missing:
        return

    print(f"\n=== Missing paper files ({len(missing)}) ===")
    print(f"Papers directory: {papers_dir}")

    if not open_links:
        for hash_id, url in missing:
            print(f"  {hash_id}  {url}")
        return

    print("\nPress Enter to open each link (or 'q' + Enter to quit)...")
    for i, (hash_id, url) in enumerate(missing, 1):
        user_input = input(f"[{i}/{len(missing)}] Press Enter to open: {url}")
        if user_input.lower().strip() == "q":
            print("Quitting...")
            break

        open_url(url)
        if use_clipboard:
            copy_to_clipboard(hash_id)

        print(f"  hash_id: {hash_id}")
        print(f"  save as: {papers_dir / (hash_id + '.pdf')}  (or .html/.htm/.md)")


def process_case(cases_dir, case_number, papers_root, open_links=True, use_clipboard=True):
    reference_files = case_reference_files(cases_dir, case_number)

    if not reference_files:
        print(f"case{case_number}: no *_references.csv files found; run extraction/validation first.")
        return

    pairs, total_rows, per_run, missing_hash = collect_pool(reference_files)

    papers_dir = papers_root / f"case{case_number}"
    papers_dir.mkdir(parents=True, exist_ok=True)
    url_id_file = papers_dir / "url_id.csv"

    with open(url_id_file, "w", newline="", encoding="utf-8") as handle:
        writer = csv.writer(handle)
        writer.writerow(["url", "hash_id"])
        for hash_id, url in sorted(pairs.items(), key=lambda item: item[1]):
            writer.writerow([url, hash_id])

    print(f"\ncase{case_number}")
    print(f"  reference files: {len(reference_files)}")
    print(f"  citation rows:   {total_rows}")
    print(f"  unique papers:   {len(pairs)}")
    for run_name in sorted(per_run):
        print(f"    {run_name}: {len(per_run[run_name])} unique")
    if missing_hash:
        print(f"  WARNING: {missing_hash} non-false rows had no hash_id (run hash_url.py first)")

    missing = missing_papers(pairs, papers_dir)
    print(f"  papers dir:      {papers_dir}")
    print(f"  already present: {len(pairs) - len(missing)}")
    print(f"  missing:         {len(missing)}")
    if missing:
        preview = ", ".join(hash_id for hash_id, _ in missing[:5])
        suffix = " ..." if len(missing) > 5 else ""
        print(f"  missing ids:     {preview}{suffix}")

    print(f"  wrote:           {url_id_file}")

    prompt_for_missing(missing, papers_dir, open_links, use_clipboard)


def main():
    parser = argparse.ArgumentParser(
        description="Build a per-case shared paper pool across replicates."
    )
    parser.add_argument(
        "--cases_dir",
        required=True,
        help="Path to discover_cases/ (contains case<X>_<run> directories)",
    )
    parser.add_argument(
        "--case",
        required=True,
        help="Case number (e.g. 1) or 'all'",
    )
    parser.add_argument(
        "--papers_root",
        default=None,
        help="Root for paper pools (default: <cases_dir>/papers)",
    )
    parser.add_argument(
        "--no-open",
        action="store_true",
        help="Do not open missing paper URLs; only list them.",
    )
    parser.add_argument(
        "--no-clipboard",
        action="store_true",
        help="Do not copy hash IDs to the clipboard.",
    )
    args = parser.parse_args()

    cases_dir = Path(args.cases_dir)
    if not cases_dir.is_dir():
        raise SystemExit(f"Not a directory: {cases_dir}")

    papers_root = Path(args.papers_root) if args.papers_root else cases_dir / "papers"

    if args.case.lower() == "all":
        case_numbers = sorted({
            int(path.parent.parent.name.split("_")[0].replace("case", ""))
            for path in cases_dir.glob("case*_*/references/*_references.csv")
        })
        if not case_numbers:
            print("No reference files found under", cases_dir)
            return
    else:
        case_numbers = [int(args.case)]

    for case_number in case_numbers:
        process_case(
            cases_dir,
            case_number,
            papers_root,
            open_links=not args.no_open,
            use_clipboard=not args.no_clipboard,
        )


if __name__ == "__main__":
    main()
