#!/usr/bin/env python3
"""Detect whether a benchmark paper has full text or only an abstract/summary.

Detection is hybrid:
1. An explicit manifest (``summary_only_papers.csv``) is authoritative.
2. Otherwise, a markdown file smaller than 5 KB or yielding fewer than 600
   extracted words is treated as summary-only.

The manifest may live beside the paper files or at ``papers/summary_only_papers.csv``.
"""

from __future__ import annotations

import csv
from pathlib import Path
from typing import Dict, Optional, Tuple

from markdown_processing import extract_full_text_from_markdown

MANIFEST_FILENAME = "summary_only_papers.csv"
SUMMARY_ONLY_MD_BYTES = 5 * 1024
SUMMARY_ONLY_EXTRACTED_WORDS = 600

STATUS_FULL_TEXT = "full_text"
STATUS_SUMMARY_ONLY = "summary_only"
STATUS_MISSING = "missing"
STATUS_NO_HASH = "no_hash"


def resolve_manifest_path(
    papers_path: str | Path,
    manifest_path: Optional[str | Path] = None,
) -> Path:
    """Return the manifest path, preferring an explicit path."""
    if manifest_path:
        return Path(manifest_path)
    papers = Path(papers_path)
    for candidate in (
        papers / MANIFEST_FILENAME,
        papers.parent / MANIFEST_FILENAME,
    ):
        if candidate.exists():
            return candidate
    return papers.parent / MANIFEST_FILENAME


def load_summary_only_manifest(
    manifest_path: Optional[str | Path],
) -> Dict[str, dict]:
    """Load the summary-only manifest keyed by hash_id."""
    if not manifest_path:
        return {}
    path = Path(manifest_path)
    if not path.exists():
        return {}
    rows: Dict[str, dict] = {}
    with open(path, "r", newline="", encoding="utf-8-sig") as handle:
        for row in csv.DictReader(handle):
            hash_id = (row.get("hash_id") or "").strip()
            if hash_id:
                rows[hash_id] = row
    return rows


def assess_paper_availability(
    hash_id: object,
    papers_path: str | Path,
    manifest: Optional[Dict[str, dict]] = None,
) -> Tuple[str, str]:
    """Return ``(status, source)`` for a paper.

    status is one of:
    - ``full_text``: a non-summary-only markdown or HTML file is available
    - ``summary_only``: only an abstract/summary is available
    - ``missing``: no paper file was found
    - ``no_hash``: the reference has no hash_id
    """
    hash_id_str = str(hash_id).strip() if hash_id is not None else ""
    if not hash_id_str or hash_id_str.lower() == "nan":
        return STATUS_NO_HASH, "empty hash_id"

    manifest = manifest or {}
    if hash_id_str in manifest:
        return STATUS_SUMMARY_ONLY, "manifest"

    papers = Path(papers_path)
    md_path = papers / f"{hash_id_str}.md"
    if not md_path.exists():
        for extension in (".html", ".htm"):
            if (papers / f"{hash_id_str}{extension}").exists():
                return STATUS_FULL_TEXT, extension.lstrip(".")
        return STATUS_MISSING, "no paper file"

    try:
        size = md_path.stat().st_size
    except OSError:
        return STATUS_MISSING, "unreadable markdown"

    if size < SUMMARY_ONLY_MD_BYTES:
        return STATUS_SUMMARY_ONLY, "md_size"

    try:
        text = extract_full_text_from_markdown(
            md_path.read_text(encoding="utf-8")
        )
        word_count = len(text.split())
    except (OSError, UnicodeError):
        return STATUS_FULL_TEXT, "md_unparsed"

    if word_count < SUMMARY_ONLY_EXTRACTED_WORDS:
        return STATUS_SUMMARY_ONLY, "extracted_words"

    return STATUS_FULL_TEXT, "markdown"


def is_summary_only(
    hash_id: object,
    papers_path: str | Path,
    manifest: Optional[Dict[str, dict]] = None,
) -> bool:
    """Return True when the paper has only an abstract/summary."""
    status, _ = assess_paper_availability(hash_id, papers_path, manifest)
    return status == STATUS_SUMMARY_ONLY


def value_is_false(value: object) -> bool:
    """Interpret a CSV ``full_text`` cell as False."""
    if isinstance(value, bool):
        return value is False
    return str(value).strip().lower() == "false"
