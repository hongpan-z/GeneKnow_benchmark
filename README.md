# GeneKnow Benchmark Evaluation

Supporting material for the GeneKnow benchmark. This benchmark was conducted in November 2026 and compares GeneKnow, powered by GPT-6-luna, with Codex with skill, Gemini 3.1 Pro, GPT-6, OpenScholar, and Opus 5.5. For the earlier benchmark conducted in February 2026, see the v1 release of this repository. This repository contains workflows, scripts, test cases, and evaluation results for benchmarking GeneKnow against other methods on biomedical literature retrieval and claim verification tasks.

## Repository Structure

| Directory         | Description                                                            |
|-------------------|------------------------------------------------------------------------|
| `workflow/`       | Step-by-step evaluation protocols                                      |
| `scripts/`        | Python/R scripts for automated extraction, verification, and evaluation |
| `discover_cases/` | Discover provenance, normalized outputs, case inputs, and results: `raw_output/`, `normalized_output/`, `run_status_manifest.csv`, `case<X>_<run>/`, `papers/`, `case_level/` |
| `inspect_cases/`  | Inspect benchmark inputs and results: `case<N>/` with method outputs, nuggets, alignment, and coverage evaluations |

## Data Availability

- Raw expanded discover outputs are stored in `discover_cases/raw_output/<model>/case<X>_<run>.txt`.
- Normalized evaluation inputs are stored in `discover_cases/normalized_output/<model>/case<X>_<run>.txt`.
- Inspect benchmark material lives in `inspect_cases/`.
- Full-text reference papers are **not** included for copyright and licensing reasons; reviewers should obtain them independently via the provided DOIs/PMIDs.

## Workflows

- [Discover Benchmark Workflow](workflow/discover_evaluation.md) — Open-domain retrieval and synopsis generation.
- [Inspect Benchmark Workflow](workflow/inspect_evaluation.md) — Targeted paper inspection and alignment evaluation.

## Quick Start

1. Set the `OPENAI_API_KEY` environment variable.
2. Set `EVAL` to the absolute path of this repository and `SCRIPTS` to `$EVAL/scripts/eval`.
3. Optionally set `CROSSREF_MAILTO` for Crossref's polite pool. `validate_references.py` uses Crossref and requires no API key.
4. Follow the instructions in `workflow/discover_evaluation.md`; Step 1 mirrors `discover_cases/normalized_output/` into the `discover_cases/case<X>_<run>/outs/` layout.

## Dependencies

- Python 3.x
- Install required packages: `pip install -r requirements.txt`
- The ablation baseline scripts (`naive_inspect_1.py`, `naive_inspect_2.py`) require the `geneknow` Python package.
