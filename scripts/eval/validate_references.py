#!/usr/bin/env python3
"""
Validate references against Crossref.

For every *_references.csv in a directory, fill:
  real_reference  - a Crossref record with a matching title exists
  real_url        - the cited DOI is one of those matching records
  alternative_url - the first matching DOI when the cited DOI is wrong/missing

Rows with no matching Crossref record are marked false. The full report is written
to reference_validation_report.md in the references directory; only a summary is
printed to the terminal.
"""

import argparse
import csv
from datetime import datetime, timezone
import html
import json
import os
import re
import sys
import time
import unicodedata
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.parse import quote, unquote, urlencode
from urllib.request import Request, urlopen

COLUMNS = ["real_reference", "real_url", "alternative_url"]
SUMMARY_COLUMNS = ["File", "Verified", "DOI corrected", "Non-DOI -> blank",
                   "Unresolved", "Skipped"]
MISSING_REFERENCES = {"", "NOT_FOUND", "NOT FOUND", "N/A", "NA", "NONE"}
CROSSREF_WORK = "https://api.crossref.org/works/"
CROSSREF_SEARCH = "https://api.crossref.org/works"
DOI_RE = re.compile(r"10\.\d{4,9}/[^\s\"'<>]+", re.IGNORECASE)
REQUEST_DELAY = 1.0


def strip_markup(text):
    """Remove HTML tags, entities, and markdown emphasis."""
    text = html.unescape(str(text or ""))
    text = re.sub(r"<[^>]+>", " ", text)
    return text.replace("*", " ")


def normalize_text(text):
    """Normalize text for title matching, ignoring apostrophes and dash style."""
    text = strip_markup(text)
    for apostrophe in ("'", "\u2019", "\u2018", "\u02bc", "`", "\u00b4"):
        text = text.replace(apostrophe, "")
    for dash in ("\u2010", "\u2011", "\u2013", "\u2014", "\u2212"):
        text = text.replace(dash, "-")
    text = unicodedata.normalize("NFKD", text).encode("ascii", "ignore").decode()
    text = re.sub(r"[^a-z0-9]+", " ", text.lower())
    return " ".join(text.split())


def clean_reference_text(reference):
    """Remove URLs, markdown links, and citation noise before searching/tokenizing."""
    text = strip_markup(reference)
    text = re.sub(r"^\s*[-*–—]\s*", "", text)
    text = re.sub(r"^\s*\[\d+\]\s*", "", text)
    text = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", text)
    text = re.sub(r"https?://\S+", " ", text)
    text = re.sub(r"(?i)\b(?:cited by|citations?)\s*:?\s*\d+", " ", text)
    text = re.sub(r"(?i)\bn\.?\s*d\.?\b", " ", text)
    text = re.sub(r"(?i)\b(?:pmid|pmcid|doi)\s*:?\s*[A-Za-z0-9./()-]+", " ", text)
    text = re.sub(r"(?i)\bfull text\b", " ", text)
    text = re.sub(r"[.;:]+", " ", text)
    return " ".join(text.split())


def is_missing_reference(reference):
    """True for empty references or extractor placeholders like NOT_FOUND."""
    normalized = re.sub(r"[\s_]+", " ", str(reference or "")).strip().upper()
    return normalized in MISSING_REFERENCES


def extract_doi(value):
    """Return a normalized DOI from a URL or reference string."""
    value = html.unescape(str(value or ""))
    value = value.split("?", 1)[0].split("#", 1)[0]
    match = DOI_RE.search(value)
    if not match:
        return ""
    return unquote(match.group(0).rstrip(".,;:)]}")).lower()


def extract_title(reference):
    """Extract the APA title: text after '(Year).' and before the next sentence end."""
    reference = strip_markup(reference)
    reference = re.sub(r"^\s*\[\d+\]\s*", "", reference)
    match = re.search(r"\(\d{4}[a-z]?\)\.\s*(.+?)(?:[.?!](?:\s|$))", reference)
    return match.group(1).strip() if match else ""


def item_title(item):
    title = item.get("title") or [""]
    return title[0] if title else ""


def _tokens(text):
    return normalize_text(text).split()


def reference_tokens(reference):
    """Normalize a reference string into tokens, dropping common noise."""
    return normalize_text(clean_reference_text(reference)).split()


def _max_title_edits(title_tokens):
    """Allow one edit only for titles longer than five tokens."""
    return 0 if len(title_tokens) <= 5 else 1


def title_match_distance(title_tokens, reference_tokens):
    """Minimum edit distance between the title and a contiguous reference window."""
    m, n = len(title_tokens), len(reference_tokens)
    if m == 0:
        return 0
    if n == 0:
        return m

    previous = [0] * (n + 1)
    for i in range(1, m + 1):
        current = [0] * (n + 1)
        current[0] = i
        for j in range(1, n + 1):
            substitution = 0 if title_tokens[i - 1] == reference_tokens[j - 1] else 1
            current[j] = min(
                previous[j] + 1,
                current[j - 1] + 1,
                previous[j - 1] + substitution,
            )
        previous = current
    return min(previous)


def title_matches(reference, item):
    """True if the title appears contiguously with at most the allowed edits."""
    title_tokens = _tokens(item_title(item))
    if not title_tokens:
        return False
    reference = reference_tokens(reference)
    distance = title_match_distance(title_tokens, reference)
    return distance <= _max_title_edits(title_tokens)


def crossref_request(url, mailto):
    """Fetch JSON from Crossref, retrying rate limits and reporting other errors."""
    user_agent = "geneknow-expanded-eval/1.0"
    if mailto:
        user_agent += f" (mailto:{mailto})"
    headers = {"User-Agent": user_agent, "Accept": "application/json"}

    for attempt in range(5):
        time.sleep(REQUEST_DELAY)
        try:
            with urlopen(Request(url, headers=headers), timeout=30) as response:
                return json.loads(response.read().decode("utf-8"))
        except HTTPError as error:
            if error.code == 429 and attempt < 4:
                retry_after = int(error.headers.get("Retry-After", "5"))
                print(f"Crossref rate limit; retrying in {retry_after}s ...", file=sys.stderr)
                time.sleep(retry_after)
                continue
            if error.code != 404:
                print(f"Crossref HTTP error {error.code}: {url}", file=sys.stderr)
            return None
        except URLError as error:
            print(f"Crossref connection error: {error.reason}", file=sys.stderr)
            return None
    return None


def crossref_work(doi, mailto):
    data = crossref_request(CROSSREF_WORK + quote(doi, safe="/"), mailto)
    return data.get("message") if data else None


def crossref_search(reference, mailto):
    params = {"query.bibliographic": reference, "rows": 10}
    if mailto:
        params["mailto"] = mailto
    data = crossref_request(CROSSREF_SEARCH + "?" + urlencode(params), mailto)
    return data.get("message", {}).get("items", []) if data else []


def record_deposited(item):
    """Return the most recent Crossref deposit time in epoch milliseconds."""
    for key in ("deposited", "created"):
        stamp = item.get(key) or {}
        timestamp = stamp.get("timestamp")
        if isinstance(timestamp, (int, float)):
            return float(timestamp)
        date_time = stamp.get("date-time")
        if date_time:
            try:
                parsed = datetime.fromisoformat(str(date_time).replace("Z", "+00:00"))
                return parsed.timestamp() * 1000
            except (TypeError, ValueError):
                continue
    return 0.0


def _record_sort_key(item, reference_token_list):
    """Rank title matches by distance, then title specificity, then deposit."""
    title_tokens = _tokens(item_title(item))
    return (
        title_match_distance(title_tokens, reference_token_list),
        -len(title_tokens),
        -record_deposited(item),
        extract_doi(item.get("DOI", "")),
    )


def matching_records(reference, mailto):
    """Return title-matching Crossref records, best title match first."""
    query = clean_reference_text(reference)
    reference_token_list = reference_tokens(reference)
    if len(reference_token_list) < 3:
        return []
    records = []
    seen = set()
    for item in crossref_search(query, mailto):
        doi = extract_doi(item.get("DOI", ""))
        if not doi or doi in seen:
            continue
        title_tokens = _tokens(item_title(item))
        if not title_tokens:
            continue
        distance = title_match_distance(title_tokens, reference_token_list)
        if distance <= _max_title_edits(title_tokens):
            records.append((distance, item))
            seen.add(doi)
    records.sort(key=lambda pair: _record_sort_key(pair[1], reference_token_list))
    return [item for _, item in records]


def clean_url(value):
    """Strip trailing punctuation that commonly wraps URLs in references."""
    return (value or "").strip().rstrip(").,;]}>")


def markdown_link(value):
    """Render a URL as a clickable Markdown link."""
    value = clean_url(value)
    if not value:
        return "(none)"
    if re.match(r"^https?://", value):
        return f"[{value}](<{value}>)"
    return value


def linkify_urls(text):
    """Convert bare URLs in text to Markdown links, skipping existing links."""
    def replace(match):
        url = clean_url(match.group(0))
        return f"[{url}](<{url}>)"

    return re.sub(r"(?<![(<])https?://[^\s<>()]+", replace, str(text or ""))


def format_correction(source, row, records):
    lines = [
        f"- **citation:** {row.get('in_text_citation', '')}",
        f"- **original URL:** {markdown_link(row.get('url', ''))}",
        "- **matched DOIs:**",
    ]
    for item in records:
        doi_url = f"https://doi.org/{item.get('DOI', '')}"
        lines.append(f"  - {markdown_link(doi_url)} - {item_title(item)}")
    lines.append(f"- **selected alternative:** {markdown_link(row.get('alternative_url', ''))}")
    return "\n".join(lines)


def format_unresolved(source, row, reason):
    return "\n".join([
        f"- **citation:** {row.get('in_text_citation', '')}",
        f"- **URL:** {markdown_link(row.get('url', ''))}",
        f"- **reason:** {reason}",
        f"- **reference:** {linkify_urls(row.get('reference', ''))}",
    ])


def format_manual_review(source, row):
    locator = (row.get("url") or "").strip() or "(none)"
    return "\n".join([
        f"- **citation:** {row.get('in_text_citation', '')}",
        f"- **locator:** {markdown_link(locator)}",
        f"- **matched DOI:** {markdown_link(row.get('alternative_url', ''))}",
        f"- **reference:** {linkify_urls(row.get('reference', ''))}",
    ])


def format_missing_reference(source, row):
    return "\n".join([
        f"- **citation:** {row.get('in_text_citation', '')}",
        "- **locator:** (none)",
        "- **reason:** reference missing (NOT_FOUND)",
        f"- **reference:** {linkify_urls(row.get('reference', ''))}",
    ])


def validate_row(row, mailto, source, force=False):
    """Fill the three columns. Return (status, extra) for reporting."""
    if not force and any((row.get(column) or "").strip() for column in COLUMNS):
        return "skipped", None

    reference = row.get("reference", "")
    if is_missing_reference(reference):
        row.update(real_reference="", real_url="", alternative_url="")
        return "manual_review", format_missing_reference(source, row)

    cited_url = (row.get("url") or "").strip()
    cited_doi = extract_doi(cited_url) or extract_doi(reference)

    records = matching_records(reference, mailto)
    matched_dois = [extract_doi(item.get("DOI", "")) for item in records]
    matched_dois = [doi for doi in matched_dois if doi]

    # Make sure the cited DOI participates in the ranking even when Crossref's
    # title search omitted its record.
    if cited_doi and cited_doi not in matched_dois:
        item = crossref_work(cited_doi, mailto)
        if item and title_matches(reference, item):
            records.append(item)
            item_doi = extract_doi(item.get("DOI", ""))
            if item_doi:
                matched_dois.append(item_doi)
            reference_token_list = reference_tokens(reference)
            records.sort(key=lambda record: _record_sort_key(record, reference_token_list))

    if not records:
        row.update(real_reference="false", real_url="false", alternative_url="")
        return "unresolved", format_unresolved(source, row, "no_title_match")

    row["real_reference"] = "true"
    latest_doi = extract_doi(records[0].get("DOI", ""))
    cited_is_real = bool(cited_doi and cited_doi in matched_dois)
    alternative_url = (
        f"https://doi.org/{latest_doi}"
        if latest_doi and latest_doi != cited_doi
        else ""
    )

    if cited_doi and not cited_is_real:
        # A DOI was cited but it is not a title-matching record.
        row.update(real_url="false", alternative_url=alternative_url)
        return "corrected", format_correction(source, row, records)

    if cited_is_real:
        # An older cited DOI is still real; expose the newest deposit separately.
        row.update(real_url="true", alternative_url=alternative_url)
        return "verified", None

    # No DOI in the cited locator (non-DOI link or no link). Leave real_url blank
    # so the row is reviewed manually.
    row.update(real_url="", alternative_url=alternative_url)
    return "manual_review", format_manual_review(source, row)


def process_file(path, mailto, force=False):
    with open(path, "r", newline="", encoding="utf-8-sig") as handle:
        reader = csv.DictReader(handle)
        fieldnames = list(reader.fieldnames or [])
        for column in COLUMNS:
            if column not in fieldnames:
                fieldnames.append(column)
        rows = list(reader)

    counts = {"verified": 0, "corrected": 0, "unresolved": 0,
              "manual_review": 0, "skipped": 0}
    details = {"corrected": [], "unresolved": [], "manual_review": []}

    for row in rows:
        status, message = validate_row(row, mailto, path.name, force=force)
        counts[status] += 1
        if message and status in details:
            details[status].append(message)

    with open(path, "w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=fieldnames)
        writer.writeheader()
        writer.writerows(rows)

    return counts, details


def format_summary_table(rows):
    """Render summary rows as an aligned console table."""
    widths = [
        max(len(header), *(len(str(row[index])) for row in rows))
        for index, header in enumerate(SUMMARY_COLUMNS)
    ]

    def render(values):
        cells = [
            str(value).ljust(width) if index == 0 else str(value).rjust(width)
            for index, (value, width) in enumerate(zip(values, widths))
        ]
        return "  ".join(cells)

    lines = [render(SUMMARY_COLUMNS)]
    lines.append("  ".join("-" * width for width in widths))
    for row in rows:
        lines.append(render(row))
    return "\n".join(lines)


def write_report(report_path, references_dir, per_file, totals):
    """Write the full validation report as Markdown."""
    lines = [
        "# Reference Validation Report",
        "",
        f"Generated: {datetime.now(timezone.utc).strftime('%Y-%m-%d %H:%M:%S UTC')}",
        f"References directory: {references_dir}",
        "",
        "## Summary",
        "",
        f"| {' | '.join(SUMMARY_COLUMNS)} |",
        f"| --- | {' | '.join(['---:'] * (len(SUMMARY_COLUMNS) - 1))} |",
    ]

    for entry in per_file:
        counts = entry["counts"]
        lines.append(
            f"| {entry['file']} | {counts['verified']} | {counts['corrected']} | "
            f"{counts['manual_review']} | {counts['unresolved']} | {counts['skipped']} |"
        )

    lines.append(
        f"| **Total** | {totals['verified']} | {totals['corrected']} | "
        f"{totals['manual_review']} | {totals['unresolved']} | {totals['skipped']} |"
    )

    lines.extend(["", "## Details", ""])

    section_titles = [
        ("corrected", "DOI corrected"),
        ("unresolved", "Unresolved"),
        ("manual_review", "Non-verifiable links - manual review"),
    ]

    wrote_details = False
    for entry in per_file:
        details = entry["details"]
        if not any(details[key] for key, _ in section_titles):
            continue

        wrote_details = True
        lines.append(f"### {entry['file']}")
        lines.append("")

        for key, title in section_titles:
            messages = details[key]
            if not messages:
                continue
            lines.append(f"#### {title} ({len(messages)})")
            lines.append("")
            lines.append("\n\n".join(messages))
            lines.append("")

    if not wrote_details:
        lines.append("No actionable rows.")
        lines.append("")

    report_path = Path(report_path)
    report_path.parent.mkdir(parents=True, exist_ok=True)
    with open(report_path, "w", encoding="utf-8") as handle:
        handle.write("\n".join(lines))


def main():
    parser = argparse.ArgumentParser(description="Validate reference CSVs against Crossref.")
    parser.add_argument("--references_dir", required=True, help="Directory containing *_references.csv")
    parser.add_argument("--mailto", default=os.environ.get("CROSSREF_MAILTO", ""),
                        help="Optional email for Crossref's polite pool")
    parser.add_argument("--report", default=None,
                        help="Path for the Markdown report "
                             "(default: <references_dir>/reference_validation_report.md)")
    parser.add_argument("--force", action="store_true",
                        help="Revalidate rows even if the output columns are already filled")
    args = parser.parse_args()

    files = sorted(Path(args.references_dir).glob("*_references.csv"))
    if not files:
        print(f"No *_references.csv files found in {args.references_dir}", file=sys.stderr)
        sys.exit(1)

    report_path = Path(args.report) if args.report else \
        Path(args.references_dir) / "reference_validation_report.md"

    totals = {"verified": 0, "corrected": 0, "unresolved": 0,
              "manual_review": 0, "skipped": 0}
    per_file = []

    for path in files:
        counts, details = process_file(path, args.mailto, force=args.force)
        per_file.append({"file": path.name, "counts": counts, "details": details})
        for key in totals:
            totals[key] += counts[key]

    write_report(report_path, args.references_dir, per_file, totals)

    rows = [
        [
            entry["file"].removesuffix("_references.csv"),
            entry["counts"]["verified"],
            entry["counts"]["corrected"],
            entry["counts"]["manual_review"],
            entry["counts"]["unresolved"],
            entry["counts"]["skipped"],
        ]
        for entry in per_file
    ]
    rows.append([
        "Total",
        totals["verified"],
        totals["corrected"],
        totals["manual_review"],
        totals["unresolved"],
        totals["skipped"],
    ])
    print(format_summary_table(rows))


if __name__ == "__main__":
    main()
