#!/usr/bin/env python3
"""
Build a canonical full-text evidence CSV from a saved GeneKnow inspect XML.

The alignment evaluation expects evidence as a CSV with a 'text' column. This
helper extracts the main text from:
    <case_dir>/GeneKnow_inspect/fulltext/<PMCID>.xml

and writes:
    <case_dir>/fulltext_evidence.csv

Usage:
    python build_fulltext_evidence.py --case_dir ../inspect_cases/case1
    python build_fulltext_evidence.py --case_dir ../inspect_cases/case1 \
        --output_file /tmp/case1_fulltext_evidence.csv
"""

import argparse
import sys
from pathlib import Path

import pandas as pd

from geneknow.processing.text import extract_paragraphs_from_xml


def find_fulltext_xml(case_dir: Path) -> Path:
    """Return the single saved XML under GeneKnow_inspect/fulltext/."""
    fulltext_dir = case_dir / "GeneKnow_inspect" / "fulltext"
    if not fulltext_dir.exists():
        raise FileNotFoundError(f"Fulltext directory not found: {fulltext_dir}")

    xml_files = sorted(fulltext_dir.glob("*.xml"))
    if len(xml_files) == 0:
        raise FileNotFoundError(f"No XML file found in: {fulltext_dir}")
    if len(xml_files) > 1:
        names = ", ".join(path.name for path in xml_files)
        raise ValueError(f"Expected exactly one XML file in {fulltext_dir}; found: {names}")

    return xml_files[0]


def build_fulltext_evidence(case_dir: Path, output_file: Path) -> dict:
    """Extract full text from the saved XML and write a one-row evidence CSV."""
    xml_file = find_fulltext_xml(case_dir)
    xml_text = xml_file.read_text(encoding="utf-8", errors="replace")

    paragraphs = [p.strip() for p in extract_paragraphs_from_xml(xml_text) if p and p.strip()]
    if len(paragraphs) == 0:
        raise ValueError(f"No extractable paragraphs found in: {xml_file}")

    full_text = "\n\n".join(paragraphs)
    if not full_text.strip():
        raise ValueError(f"Extracted full text is empty: {xml_file}")

    output_file.parent.mkdir(parents=True, exist_ok=True)
    pd.DataFrame({"text": [full_text]}).to_csv(output_file, index=False, encoding="utf-8")

    return {
        "xml_file": xml_file,
        "output_file": output_file,
        "paragraphs": len(paragraphs),
        "characters": len(full_text),
    }


def main():
    parser = argparse.ArgumentParser(
        description="Build full-text evidence CSV from a saved GeneKnow inspect XML."
    )
    parser.add_argument(
        "--case_dir",
        required=True,
        type=Path,
        help="Case directory containing GeneKnow_inspect/fulltext/*.xml",
    )
    parser.add_argument(
        "--output_file",
        type=Path,
        default=None,
        help="Output CSV path (default: <case_dir>/fulltext_evidence.csv)",
    )
    args = parser.parse_args()

    case_dir = args.case_dir.resolve()
    output_file = args.output_file.resolve() if args.output_file else case_dir / "fulltext_evidence.csv"

    try:
        result = build_fulltext_evidence(case_dir, output_file)
    except Exception as exc:
        print(f"Error: {exc}", file=sys.stderr)
        sys.exit(1)

    print(f"XML:        {result['xml_file']}")
    print(f"Paragraphs: {result['paragraphs']}")
    print(f"Characters: {result['characters']}")
    print(f"Output:     {result['output_file']}")


if __name__ == "__main__":
    main()
