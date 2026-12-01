#!/usr/bin/env python3
"""Add a ``full_text`` column to reference CSVs.

Values:
- ``true``  : a non-summary-only markdown/HTML paper is available
- ``false`` : only an abstract/summary is available
- blank     : not applicable (fake reference, missing hash_id, or missing paper)

Usage:
    python annotate_reference_full_text.py --cases_dir discover_cases
    python annotate_reference_full_text.py --cases_dir discover_cases --case 2 --dry-run
"""

from __future__ import annotations

import argparse
import csv
import sys
from collections import Counter
from pathlib import Path

from paper_availability import (
    STATUS_FULL_TEXT,
    STATUS_MISSING,
    STATUS_NO_HASH,
    STATUS_SUMMARY_ONLY,
    assess_paper_availability,
    load_summary_only_manifest,
    resolve_manifest_path,
)

COLUMN = "full_text"


def reference_files(cases_dir: Path, case_filter: str) -> list[Path]:
    if case_filter.lower() == "all":
        return sorted(cases_dir.glob("case*_*/references/*_references.csv"))
    return sorted(cases_dir.glob(f"case{case_filter}_*/references/*_references.csv"))


def papers_dir_for(reference_file: Path, papers_root: Path) -> Path:
    run_name = reference_file.parent.parent.name
    case_name = run_name.split("_", 1)[0]
    return papers_root / case_name


def annotate_file(
    reference_file: Path,
    papers_dir: Path,
    manifest: dict,
    force: bool = False,
    dry_run: bool = False,
) -> tuple[Counter, set[str], set[str], bool]:
    with open(reference_file, "r", newline="", encoding="utf-8-sig") as handle:
        reader = csv.DictReader(handle)
        fieldnames = list(reader.fieldnames or [])
        rows = list(reader)

    if COLUMN not in fieldnames:
        fieldnames.append(COLUMN)

    counts: Counter = Counter()
    heuristic_hits: set[str] = set()
    missing: set[str] = set()
    changed = False

    for row in rows:
        existing = (row.get(COLUMN) or "").strip().lower()
        if not force and existing in {"true", "false"}:
            counts[existing] += 1
            continue

        real_reference = (row.get("real_reference") or "").strip().lower()
        hash_id = (row.get("hash_id") or "").strip()

        if real_reference == "false" or not hash_id:
            value = ""
            counts["blank"] += 1
        else:
            status, source = assess_paper_availability(
                hash_id, papers_dir, manifest
            )
            if status == STATUS_FULL_TEXT:
                value = "true"
                counts["true"] += 1
            elif status == STATUS_SUMMARY_ONLY:
                value = "false"
                counts["false"] += 1
                if source != "manifest":
                    heuristic_hits.add(f"{hash_id} ({source})")
            elif status in {STATUS_MISSING, STATUS_NO_HASH}:
                value = ""
                counts["blank"] += 1
                missing.add(f"{hash_id} ({source})")
            else:
                value = ""
                counts["blank"] += 1
                missing.add(f"{hash_id} ({status})")

        if row.get(COLUMN) != value:
            changed = True
            row[COLUMN] = value

    if changed and not dry_run:
        with open(reference_file, "w", newline="", encoding="utf-8") as handle:
            writer = csv.DictWriter(handle, fieldnames=fieldnames)
            writer.writeheader()
            writer.writerows(rows)

    return counts, heuristic_hits, missing, changed


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Annotate reference CSVs with a full_text column."
    )
    parser.add_argument(
        "--cases_dir",
        required=True,
        help="Path to discover_cases/ (contains case<X>_<run> directories)",
    )
    parser.add_argument(
        "--case",
        default="all",
        help="Case number (e.g. 2) or 'all' (default: all)",
    )
    parser.add_argument(
        "--papers_root",
        default=None,
        help="Root for paper pools (default: <cases_dir>/papers)",
    )
    parser.add_argument(
        "--manifest",
        default=None,
        help="Summary-only manifest (default: <papers_root>/summary_only_papers.csv)",
    )
    parser.add_argument(
        "--force",
        action="store_true",
        help="Recompute rows that already have a true/false full_text value",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Report changes without writing any CSV",
    )
    args = parser.parse_args()

    cases_dir = Path(args.cases_dir)
    if not cases_dir.is_dir():
        raise SystemExit(f"Not a directory: {cases_dir}")

    papers_root = Path(args.papers_root) if args.papers_root else cases_dir / "papers"
    manifest_path = resolve_manifest_path(papers_root, args.manifest)
    manifest = load_summary_only_manifest(manifest_path)

    files = reference_files(cases_dir, args.case)
    if not files:
        print(f"No reference CSVs found under {cases_dir}")
        return

    totals: Counter = Counter()
    all_heuristic: set[str] = set()
    all_missing: set[str] = set()
    changed_files = 0

    for reference_file in files:
        papers_dir = papers_dir_for(reference_file, papers_root)
        counts, heuristic_hits, missing, changed = annotate_file(
            reference_file,
            papers_dir,
            manifest,
            force=args.force,
            dry_run=args.dry_run,
        )
        totals.update(counts)
        all_heuristic.update(heuristic_hits)
        all_missing.update(missing)
        changed_files += int(changed)

    action = "Would update" if args.dry_run else "Updated"
    print(f"Manifest: {manifest_path} ({len(manifest)} entries)")
    print(f"Reference files: {len(files)}")
    print(f"{action}: {changed_files} file(s)")
    print(
        "Rows: "
        f"true={totals['true']} false={totals['false']} blank={totals['blank']}"
    )

    if all_heuristic:
        print("\nHeuristic summary-only papers (not in manifest):")
        for item in sorted(all_heuristic):
            print(f"  {item}")
        print("Consider adding these to summary_only_papers.csv.")

    if all_missing:
        print("\nPaper files not available (full_text left blank):")
        for item in sorted(all_missing):
            print(f"  {item}")


if __name__ == "__main__":
    main()
