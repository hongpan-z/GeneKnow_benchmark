#!/usr/bin/env python3
"""
Combine per-file failure-reason outputs into one summary table.

Scans ``<cases_dir>/case*_*/claims/*_failure_reasons.csv`` and writes
``method,case,paper_answer,failure_reason,count``.

Usage:
    python summarize_failure_reasons.py --cases_dir <discover_cases> \
        --out <discover_cases/failure_reason_summary.csv>
"""

import argparse
import csv
from collections import Counter
from pathlib import Path


def main():
    parser = argparse.ArgumentParser(
        description="Aggregate *_failure_reasons.csv files into a summary table."
    )
    parser.add_argument("--cases_dir", required=True, help="Path to discover_cases/")
    parser.add_argument("--out", required=True, help="Output CSV path")
    args = parser.parse_args()

    cases_dir = Path(args.cases_dir)
    files = sorted(cases_dir.glob("case*_*/claims/*_failure_reasons.csv"))
    if not files:
        print(f"No *_failure_reasons.csv files found under {cases_dir}")
        return

    counts = Counter()
    total = 0

    for path in files:
        method = path.stem.replace("_failure_reasons", "")
        case = path.parent.parent.name

        with open(path, "r", newline="", encoding="utf-8-sig") as handle:
            for row in csv.DictReader(handle):
                paper_answer = (row.get("paper_answer") or "").strip()
                reason = (row.get("failure_reason") or "").strip()
                if not reason:
                    continue
                counts[(method, case, paper_answer, reason)] += 1
                total += 1

    out_path = Path(args.out)
    out_path.parent.mkdir(parents=True, exist_ok=True)

    with open(out_path, "w", newline="", encoding="utf-8") as handle:
        writer = csv.writer(handle)
        writer.writerow(["method", "case", "paper_answer", "failure_reason", "count"])
        for (method, case, paper_answer, reason), count in sorted(counts.items()):
            writer.writerow([method, case, paper_answer, reason, count])

    print(f"Summarized {total} classified claims from {len(files)} files")
    print(f"Wrote: {out_path}")

    per_method = Counter()
    for (method, _case, _answer, _reason), count in counts.items():
        per_method[method] += count
    for method in sorted(per_method):
        print(f"  {method}: {per_method[method]}")


if __name__ == "__main__":
    main()
