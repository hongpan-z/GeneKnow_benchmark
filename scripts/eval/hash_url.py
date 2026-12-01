#!/usr/bin/env python3
"""
Assign deterministic hash IDs to reference URLs and help fetch the papers.

For every *_references.csv in a directory this script:
  1. Chooses the URL to hash (alternative_url when real_url is false or blank,
     otherwise url).
  2. Writes a ``hash_id`` column into the CSV.
  3. Writes ``url_id.csv`` (url -> hash_id) into the same directory.
  4. Reports paper files missing from the papers directory and, unless disabled,
     opens each URL in the default browser and copies its hash_id to the clipboard.

Usage:
    python hash_url.py <reference_path> [--papers-dir PATH]
                                        [--no-open] [--no-clipboard]
"""

import argparse
import base64
import csv
import hashlib
import os
import platform
import subprocess
import sys
import webbrowser
from pathlib import Path


def url_to_id(url: str, n_bytes: int = 12) -> str:
    """
    Map a URL to a short, URL-safe ID.
    n_bytes controls length: 12 bytes -> 16 chars (base64url without padding).
    """
    h = hashlib.blake2b(url.encode("utf-8"), digest_size=n_bytes).digest()
    return base64.urlsafe_b64encode(h).decode("ascii").rstrip("=")


def open_url(url: str) -> bool:
    """Open a URL in the platform's default browser."""
    try:
        if platform.system() == "Windows":
            os.startfile(url)  # type: ignore[attr-defined]
        else:
            webbrowser.open(url)
        return True
    except Exception as error:
        print(f"  Error opening URL: {error}")
        return False


def copy_to_clipboard(text: str) -> bool:
    """Copy text to the clipboard using the best available tool for the platform."""
    system = platform.system()
    if system == "Windows":
        candidates = [["clip"]]
    elif system == "Darwin":
        candidates = [["pbcopy"]]
    else:  # Linux / WSL
        candidates = [
            ["clip.exe"],
            ["xclip", "-selection", "clipboard"],
            ["wl-copy"],
        ]

    for command in candidates:
        try:
            subprocess.run(command, input=text, text=True, check=True)
            return True
        except Exception:
            continue

    print(f"  Could not copy to clipboard. hash_id: {text}")
    return False


def choose_url(row: dict) -> str:
    """Pick the URL to hash: prefer alternative_url whenever it is present."""
    real_reference = (row.get("real_reference") or "").strip().lower()
    if real_reference == "false":
        return ""

    alternative = (row.get("alternative_url") or "").strip()
    if alternative:
        return alternative

    return (row.get("url") or "").strip()


def process_references(reference_path: str, papers_dir: str = None,
                       open_urls: bool = True, use_clipboard: bool = True):
    """
    Process all *_references.csv files in the given path.

    Args:
        reference_path: Path to directory containing *_references.csv files
        papers_dir: Optional papers directory (defaults to <reference_path>/papers)
        open_urls: Open missing paper URLs in the default browser
        use_clipboard: Copy hash IDs to the clipboard
    """
    ref_dir = Path(reference_path)

    if not ref_dir.exists():
        print(f"Error: Path '{reference_path}' does not exist.")
        sys.exit(1)

    if not ref_dir.is_dir():
        print(f"Error: Path '{reference_path}' is not a directory.")
        sys.exit(1)

    # Find all *_references.csv files
    csv_files = list(ref_dir.glob("*_references.csv"))

    if not csv_files:
        print(f"No *_references.csv files found in '{reference_path}'.")
        return

    # Set to track unique (url, hash_id) pairs
    url_hash_pairs = set()

    for csv_file in csv_files:
        print(f"Processing: {csv_file.name}")

        rows = []
        fieldnames = None

        # Read the CSV file
        with open(csv_file, 'r', newline='', encoding='utf-8-sig') as f:
            reader = csv.DictReader(f)
            fieldnames = reader.fieldnames or []

            # Add hash_id column if not present
            if 'hash_id' not in fieldnames:
                fieldnames = list(fieldnames) + ['hash_id']

            for row in reader:
                url_to_hash = choose_url(row)

                # Generate hash_id
                hash_id = url_to_id(url_to_hash) if url_to_hash else ""

                row['hash_id'] = hash_id
                rows.append(row)

                # Track unique pairs (using the URL that was hashed)
                if url_to_hash and hash_id:
                    url_hash_pairs.add((url_to_hash, hash_id))

        # Write updated CSV back
        with open(csv_file, 'w', newline='', encoding='utf-8') as f:
            writer = csv.DictWriter(f, fieldnames=fieldnames)
            writer.writeheader()
            writer.writerows(rows)

        print(f"  Updated: {csv_file.name}")

    # Generate url_id.csv
    url_id_file = ref_dir / "url_id.csv"

    with open(url_id_file, 'w', newline='', encoding='utf-8') as f:
        writer = csv.writer(f)
        writer.writerow(['url', 'hash_id'])

        # Sort for consistent output
        for url, hash_id in sorted(url_hash_pairs):
            writer.writerow([url, hash_id])

    print(f"\nGenerated: {url_id_file}")
    print(f"Total unique URL-hash pairs: {len(url_hash_pairs)}")

    # Check for missing paper files
    papers_path = Path(papers_dir) if papers_dir else ref_dir / "papers"
    if not papers_path.exists():
        papers_path.mkdir(parents=True, exist_ok=True)
        print(f"\nCreated papers directory: {papers_path}")

    missing_files = []
    for url, hash_id in sorted(url_hash_pairs):
        htm_path = papers_path / f"{hash_id}.htm"
        html_path = papers_path / f"{hash_id}.html"
        md_path = papers_path / f"{hash_id}.md"
        pdf_path = papers_path / f"{hash_id}.pdf"

        if not (htm_path.exists() or html_path.exists() or md_path.exists() or pdf_path.exists()):
            missing_files.append((hash_id, url))

    if not missing_files:
        print(f"\nAll {len(url_hash_pairs)} hash_ids have corresponding files in {papers_path}")
        return

    print(f"\n=== Missing paper files ({len(missing_files)} hash_ids) ===")
    print(f"Papers directory: {papers_path}")

    if not open_urls:
        for hash_id, url in missing_files:
            print(f"  {hash_id}  {url}")
        return

    print("\nPress Enter to open each missing file (or 'q' + Enter to quit)...")

    processed_count = 0
    for i, (hash_id, url) in enumerate(missing_files, 1):
        user_input = input(f"\n[{i}/{len(missing_files)}] Press Enter to open: {url}")

        if user_input.lower() == 'q':
            print("Quitting...")
            break

        processed_count = i

        open_url(url)

        if use_clipboard:
            copy_to_clipboard(hash_id)

        print(f"  Save the paper as: {papers_path / (hash_id + '.pdf')}")

    print(f"\nProcessed {processed_count} of {len(missing_files)} missing files.")


def main():
    parser = argparse.ArgumentParser(
        description="Assign hash IDs to reference URLs and help fetch papers."
    )
    parser.add_argument("reference_path", help="Directory containing *_references.csv files")
    parser.add_argument(
        "--papers-dir",
        default=None,
        help="Papers directory (default: <reference_path>/papers)",
    )
    parser.add_argument(
        "--no-open",
        action="store_true",
        help="Do not open URLs in a browser; only list missing papers.",
    )
    parser.add_argument(
        "--no-clipboard",
        action="store_true",
        help="Do not copy hash IDs to the clipboard.",
    )
    args = parser.parse_args()

    process_references(
        args.reference_path,
        papers_dir=args.papers_dir,
        open_urls=not args.no_open,
        use_clipboard=not args.no_clipboard,
    )


if __name__ == "__main__":
    main()
