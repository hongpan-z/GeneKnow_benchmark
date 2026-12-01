#!/usr/bin/env python3
"""
Classify why claims were marked opposed (No) or unsure (Idk) during verification.

This is an additive post-processing step: it reads a claims CSV produced by
verify_claims.py, selects rows with paper_answer in {No, Idk}, and asks an LLM to
assign one of five reason categories. The claims CSV is not modified.

Output:
    <claims_dir>/<method>_failure_reasons.csv
        id, claim, citation, paper_answer, failure_reason, failure_reason_note

Usage:
    python classify_claim_failures.py <claims_csv> <references_dir> \
        [--model gpt-6-luna] [--out_dir <dir>]
"""

import argparse
import csv
import json
import os
import sys
from pathlib import Path

import pandas as pd
from jsonschema import validate, ValidationError
from openai import OpenAI

CATEGORIES = [
    "overstated",
    "evidence_absent",
    "wrong_fact",
    "ambiguous_or_inconclusive",
    "unverifiable_text",
]

RESULT_SCHEMA = {
    "type": "array",
    "items": {
        "type": "object",
        "required": ["id", "failure_reason", "failure_reason_note"],
        "additionalProperties": False,
        "properties": {
            "id": {"type": "string"},
            "failure_reason": {"type": "string", "enum": CATEGORIES},
            "failure_reason_note": {"type": "string"},
        },
    },
}

DEVELOPER_PROMPT = """
You classify why a scientific claim was marked opposed ("No") or unsure ("Idk")
when checked against its cited paper.

Choose exactly one category per claim:

- overstated: the paper supports a weaker, narrower, or different-condition version
  of the claim; the claim overgeneralizes or adds unsupported strength/scope.
- evidence_absent: the cited paper is unrelated or contains no relevant evidence for
  the claim (includes wrong/citation-mismatch papers).
- wrong_fact: the paper contradicts the claim (opposite direction, wrong entity or
  context, wrong number, or wrong detail).
- ambiguous_or_inconclusive: the paper contains relevant evidence but it is unclear,
  hedged, indirect, or conflicting, so it does not clearly support or refute.
- unverifiable_text: the paper text was missing, paywalled, or could not be parsed
  well enough to assess the claim.

Rules:
- Use only the claim, cited reference, paper_answer, and answer_note provided.
- Do not use outside knowledge.
- Prefer the explanation in answer_note as the primary signal.
- Keep failure_reason_note to 25 words or fewer.
- Return one object for every input id, in the same order.
- Return a JSON array only.

Output format:
[
    {"id": "<same id>", "failure_reason": "<one category>", "failure_reason_note": "<=25 words"},
    {"id": "<same id>", "failure_reason": "<one category>", "failure_reason_note": "<=25 words"}
]

Use exactly the keys "id", "failure_reason", and "failure_reason_note".
"""


def find_references_csv(claims_file: str, references_dir: str) -> Path:
    base = Path(claims_file).stem.replace("_claims", "")
    return Path(references_dir) / f"{base}_references.csv"


def load_reference_map(references_path: Path) -> dict:
    if not references_path.exists():
        return {}
    mapping = {}
    with open(references_path, "r", newline="", encoding="utf-8-sig") as handle:
        for row in csv.DictReader(handle):
            citation = (row.get("in_text_citation") or "").strip()
            if citation:
                mapping[citation] = (row.get("reference") or "").strip()
    return mapping


def reference_for_claim(citation: str, reference_map: dict) -> str:
    for token in str(citation).split(";"):
        token = token.strip()
        if token in reference_map:
            return reference_map[token]
    return ""


def classify_batch(items: list, model: str, client: OpenAI) -> list:
    response = client.responses.create(
        model=model,
        input=[
            {
                "role": "system",
                "content": "You diagnose why scientific claims failed verification.",
            },
            {"role": "developer", "content": DEVELOPER_PROMPT},
            {
                "role": "user",
                "content": "Classify these claims:\n" + json.dumps(items, ensure_ascii=False),
            },
        ],
    )

    results = json.loads(response.output_text)
    validate(instance=results, schema=RESULT_SCHEMA)

    if len(results) != len(items):
        raise ValueError(
            f"Expected {len(items)} classifications, got {len(results)}"
        )

    return results


def main():
    parser = argparse.ArgumentParser(
        description="Classify opposed/unsure claims into failure-reason categories."
    )
    parser.add_argument("claims_file", help="Path to *_claims.csv after verify_claims.py")
    parser.add_argument("references_dir", help="Directory containing *_references.csv")
    parser.add_argument("--model", default="gpt-6-luna", help="OpenAI model")
    parser.add_argument(
        "--out_dir",
        default=None,
        help="Output directory (default: same directory as the claims file)",
    )
    args = parser.parse_args()

    api_key = os.getenv("OPENAI_API_KEY")
    if not api_key:
        print("Error: OPENAI_API_KEY environment variable not set.")
        sys.exit(1)

    client = OpenAI(api_key=api_key)

    claims = pd.read_csv(args.claims_file)
    if "paper_answer" not in claims.columns:
        print("Error: claims file has no 'paper_answer' column; run verify_claims.py first.")
        sys.exit(1)

    answer = claims["paper_answer"].astype(str).str.strip().str.lower()
    selected = claims[answer.isin(["no", "idk"])].copy()

    reference_map = load_reference_map(find_references_csv(args.claims_file, args.references_dir))

    out_dir = Path(args.out_dir) if args.out_dir else Path(args.claims_file).parent
    out_dir.mkdir(parents=True, exist_ok=True)
    out_name = Path(args.claims_file).stem.replace("_claims", "") + "_failure_reasons.csv"
    out_path = out_dir / out_name

    if selected.empty:
        with open(out_path, "w", newline="", encoding="utf-8") as handle:
            writer = csv.writer(handle)
            writer.writerow(["id", "claim", "citation", "paper_answer",
                             "failure_reason", "failure_reason_note"])
        print(f"No No/Idk claims to classify. Wrote empty file: {out_path}")
        return

    payload = []
    for _, row in selected.iterrows():
        payload.append({
            "id": str(row.get("id", "")),
            "claim": str(row.get("claim", "")),
            "citation": str(row.get("citation", "")),
            "paper_answer": str(row.get("paper_answer", "")),
            "answer_note": str(row.get("answer_note", "")),
            "reference": reference_for_claim(row.get("citation", ""), reference_map)[:800],
        })

    print(f"Classifying {len(payload)} opposed/unsure claims ...")
    results = classify_batch(payload, args.model, client)
    by_id = {item["id"]: item for item in results}

    with open(out_path, "w", newline="", encoding="utf-8") as handle:
        writer = csv.writer(handle)
        writer.writerow(["id", "claim", "citation", "paper_answer",
                         "failure_reason", "failure_reason_note"])
        counts = {}
        for item in payload:
            result = by_id.get(item["id"])
            if not result:
                continue
            counts[result["failure_reason"]] = counts.get(result["failure_reason"], 0) + 1
            writer.writerow([
                item["id"],
                item["claim"],
                item["citation"],
                item["paper_answer"],
                result["failure_reason"],
                result["failure_reason_note"],
            ])

    print(f"Wrote: {out_path}")
    for category in CATEGORIES:
        print(f"  {category}: {counts.get(category, 0)}")


if __name__ == "__main__":
    main()
