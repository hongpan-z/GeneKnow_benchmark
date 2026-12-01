# Discover Benchmark Workflow

Open-domain retrieval and synopsis generation benchmark. This workflow evaluates how well a method retrieves literature and generates a concise, cited synopsis describing the functional relationship between a gene and a cell type or disease context.

## Prerequisites

- Python 3.x
- `geneknow` CLI installed and on `PATH`
- `OPENAI_API_KEY` environment variable set
- `CROSSREF_MAILTO` for Crossref's polite pool:
  ```bash
  export CROSSREF_MAILTO=hongpan1996@gmail.com
  ```
- Set the working variables for one case:
  ```bash
  EVAL=/path/to/GeneKnow_benchmark_v2
  export EVAL
  SCRIPTS=$EVAL/scripts/eval
  
  export CASE=20
  POOL=$EVAL/discover_cases/papers/case$CASE
  ```

## Model Configuration

Models are configured per step so cheap steps use a cheaper model:

| Variable | Used by | Default |
| --- | --- | --- |
| `MODEL_CITATIONS` | `extract_citations.py` | `gpt-6-luna` |
| `MODEL_EXTRACT` | `extract_claims.py` | `gpt-6.1-terra` |
| `MODEL_QUESTIONS` | `generate_questions.py` | `gpt-6-luna` |
| `MODEL_JUDGE` | `verify_claims.py` | `gpt-6.1-terra` |
| `MODEL_CLASSIFY` | `classify_claim_failures.py` | `gpt-6-luna` |

```bash
MODEL_CITATIONS="gpt-6-luna"
MODEL_EXTRACT="gpt-6.1-terra"
MODEL_QUESTIONS="gpt-6-luna"
MODEL_JUDGE="gpt-6.1-terra"
MODEL_CLASSIFY="gpt-6-luna"
```

Use the exact API model IDs. `gpt-6-terra` is not a valid ID; the Terra model is `gpt-6.1-terra`.

## Test Cases

| id   | gene             | context                                             |
| ---- | ---------------- | --------------------------------------------------- |
| 1    | SOX9             | astrocyte astrocytic                                |
| 2    | PU.1             | macrophage                                          |
| 3    | PAX5             | B cell                                              |
| 4    | FOXP3            | Treg regulatory T cell                              |
| 5    | MYOD1 (MYOD)     | muscle myocyte                                      |
| 6    | NEUROD1          | neuron nerve cell                                   |
| 7    | NKX2-1           | AT2 cell alveolar type II cell alveolar type 2 cell |
| 8    | RUNX2            | osteoblast                                          |
| 9    | OLIG2            | oligodendrocyte oligodendroglia OPC oligodendro     |
| 10   | CEBPA            | neutrophil granulocyte                              |
| 11   | NOTCH1           | leukemia AML ALL CML CLL                            |
| 12   | PD-1             | melanoma                                            |
| 13   | PD-L1            | non-small cell lung cancer NSCLC                    |
| 14   | KLF4             | colorectal cancer CRC                               |
| 15   | FOXA1            | prostate cancer                                     |
| 16   | ESR1             | breast cancer                                       |
| 17   | APOE4            | Alzheimer's disease Alzheimer disease AD            |
| 18   | TCF7L2           | diabetes mellitus diabetes T2D T2DM                 |
| 19   | FOXR2            | neuroblastoma NB-FOXR2                              |
| 20   | PAX3-FOXO1 (P3F) | rhabdomyosarcoma RMS ARMS FP-RMS FN-RMS             |

## Pipeline

Each step operates on all replicates of the case selected by `CASE` (`discover_cases/case${CASE}_*`). Steps 2–4 run for every replicate, **Step 5 runs once for the whole case**, and Steps 6–7 run for every replicate. To process another case, change `CASE` and rerun Steps 2–7.

### Step 0: Run Methods

**Purpose:** Generate synopses for each method being evaluated. **Input:** Gene, context, and method-specific parameters. **Output:** `${EVAL}/discover_cases/raw_output/<method>/case<X>_<run>.txt`, then normalize and run Step 1 to mirror it.

**Commands:**

GeneKnow (substitute `<gene>`, `<context>`, and `<name>` as needed):
```bash
time geneknow discover -g <gene> -c <context> -o . -n <name> --model gpt-6-luna --max-passages 3 --max-papers 5
```

Copy the resulting synopsis into the raw output folder:
```bash
mkdir -p ${EVAL}/discover_cases/raw_output/GeneKnow
cp GeneKnow_out/synopses/<gene>_synopsis.txt \
  ${EVAL}/discover_cases/raw_output/GeneKnow/case<X>_<run>.txt
```

Prompt for chat tools (the exact prompt is also available in `discover_benchmark_chat_prompt.txt` at the repository root):
```text
Write a concise single-paragraph synopsis (~200 words) describing the functional relationship between {gene} and {cell_type}, including only claims directly supported by peer-reviewed research articles; do not infer, speculate, or generalize beyond what is explicitly reported. For each claim, cite a real publication that directly supports that specific statement, and present the references after the paragraph in APA 7th format with DOI links. If no direct evidence exists, explicitly state that instead of extrapolating.
```

Query for OpenScholar (template in `OpenScholar_query.txt` at the repository root):
```text
What functional relationships between {gene} and {cell type} have been directly reported in peer-reviewed research articles?
```

Save all method outputs under `${EVAL}/discover_cases/raw_output/<method>/case<X>_<run>.txt` using consistent filenames, normalize each file into `${EVAL}/discover_cases/normalized_output/<method>/case<X>_<run>.txt`, then run Step 1 to mirror it.

---

### Step 1: Mirror Model Outputs (one-time)

**Purpose:** Convert the normalized method outputs into the case-oriented layout used by the evaluation scripts. **Input:** `${EVAL}/discover_cases/normalized_output/<method>/case<X>_<run>.txt`. **Output:** `${EVAL}/discover_cases/case<X>_<run>/outs/<method>.txt`.

Mirror **only** runs whose `status` is `successful` in `${EVAL}/discover_cases/run_status_manifest.csv`. This keeps `failed` and `noncompliant` runs out of the evaluation workflow.

```bash
python - <<'PY'
import csv, os, shutil
root = os.environ["EVAL"]
manifest = os.path.join(root, "discover_cases", "run_status_manifest.csv")
with open(manifest, encoding="utf-8") as handle:
    for row in csv.DictReader(handle):
        if row["status"] != "successful":
            continue
        src = os.path.join(root, "discover_cases", "normalized_output", row["method"], row["file"])
        dst_dir = os.path.join(root, "discover_cases", f"case{row['case']}_{row['run']}", "outs")
        os.makedirs(dst_dir, exist_ok=True)
        shutil.copy2(src, os.path.join(dst_dir, row["method"] + ".txt"))
PY
```

> Do not re-add `failed`/`noncompliant` files from raw output; the manifest is the gate.

---

### Step 2: Extract Citations and Claims

**Purpose:** Parse in-text citations and factual claims from each synopsis in every replicate of the case. **Input:** `discover_cases/case${CASE}_*/outs/<method>.txt`. **Output:** `discover_cases/case${CASE}_*/references/<method>_references.csv` and `.../claims/<method>_claims.csv`.

**Command:**
```bash
for case_dir in "${EVAL}/discover_cases/case${CASE}_"*/; do
  [ -d "$case_dir" ] || continue
  for f in "${case_dir}outs/"*.txt; do
    [ -e "$f" ] || continue
    m=$(basename "$f" .txt)

    python ${SCRIPTS}/extract_citations.py \
      --input "$f" \
      --output_dir "${case_dir}references" \
      --model "$MODEL_CITATIONS"

    python ${SCRIPTS}/extract_claims.py \
      --input "$f" \
      --output_dir "${case_dir}claims" \
      --model "$MODEL_EXTRACT"
  done
done
```

`extract_claims.py` associates each claim with the citation group of its own sentence, falling back to a strongly linked adjacent sentence or the nearest following citation group; citations are not inferred from the reference list.

---

### Step 3: Validate References Automatically

**Purpose:** Confirm that a real paper with the same title exists, and whether the cited DOI is one of its records. **Input:** `discover_cases/case${CASE}_*/references/<method>_references.csv`. **Output:** Updated `real_reference`, `real_url`, and `alternative_url` fields, plus `references/reference_validation_report.md` for each replicate.

**Command:**
```bash
for case_dir in "${EVAL}/discover_cases/case${CASE}_"*/; do
  [ -d "$case_dir" ] || continue
  python ${SCRIPTS}/validate_references.py \
    --references_dir "${case_dir}references" \
    --mailto "$CROSSREF_MAILTO" \
    --force
done
```

**Behavior:**
- Crossref only; no API key is required.
- Titles are matched against Crossref records; the outcome sets `real_reference`, `real_url`, and `alternative_url` (non-DOI locators leave `real_url` blank for manual review).
- Reruns skip rows with filled output columns; pass `--force` to revalidate them.
- Review the per-replicate report and manually resolve any blank `real_url` rows.

---

### Step 4: Check Citation-Claim Consistency

**Purpose:** Ensure that every claim cites a reference present in the reference list. **Input:** `discover_cases/case${CASE}_*/claims/`, `.../references/` **Output:** Console report.

**Command:**
```bash
for case_dir in "${EVAL}/discover_cases/case${CASE}_"*/; do
  [ -d "$case_dir" ] || continue
  python ${SCRIPTS}/check_citations.py \
    --claim_path "${case_dir}claims" \
    --ref_path "${case_dir}references"
done
```

---

### Step 5: Download and Process Papers (once per case)

**Purpose:** Prepare full-text source material for automated claim verification across all replicates of the case. **Input:** Validated references from every replicate. **Output:** `discover_cases/papers/case<X>/` (shared across the case's replicates).

Papers are pooled per case so each unique paper is downloaded once. `hash_url.py` assigns `hash_id`s and prefers `alternative_url` whenever it is present. Run this step **once** after Steps 2–3 have produced references for the case's replicates.

**Commands:**
```bash
# 1. Assign hash IDs for every replicate; list missing papers
mkdir -p "$POOL"
for case_dir in "${EVAL}/discover_cases/case${CASE}_"*/; do
  [ -d "$case_dir" ] || continue
  python ${SCRIPTS}/hash_url.py "${case_dir}references" \
    --papers-dir "$POOL" --no-open --no-clipboard
done

# 2. Build the per-case unique pool index
python ${SCRIPTS}/pool_case_papers.py \
  --cases_dir "${EVAL}/discover_cases" --case "$CASE"

# 3. Download each unique paper once into $POOL.
#    pool_case_papers.py prompts for each missing paper: press Enter to open the
#    link and copy its hash_id, then save the paper as <hash_id>.pdf (or
#    .html/.htm/.md). Use --no-open/--no-clipboard for non-interactive runs.

# 4. Convert PDFs and validate extraction on the case pool
python ${SCRIPTS}/convert_pdf_to_md.py "$POOL"

python ${SCRIPTS}/batch_extract_content.py --input "$POOL"

# 5. Record whether full text is available for each reference
python ${SCRIPTS}/annotate_reference_full_text.py \
  --cases_dir "${EVAL}/discover_cases" \
  --case "$CASE" \
  --papers_root "${EVAL}/discover_cases/papers"
```

`annotate_reference_full_text.py` adds a `full_text` column to each `references/<method>_references.csv`:

- `true` — full-text markdown/HTML is available.
- `false` — only an abstract/summary is available.
- blank — fake reference, missing `hash_id`, or missing paper file.

Detection is heuristic: markdown files smaller than 5 KB or yielding fewer than 600 extracted words are treated as summary-only.

---

### Step 6: Verify Claims

**Purpose:** Generate yes/no questions from claims and verify them against the downloaded papers. **Input:** `discover_cases/case${CASE}_*/claims/<method>_claims.csv`, pooled papers `$POOL` **Output:** Updated claims CSV with verification results.

**Commands:**
```bash
for case_dir in "${EVAL}/discover_cases/case${CASE}_"*/; do
  [ -d "$case_dir" ] || continue
  for claims_file in "${case_dir}claims/"*_claims.csv; do
    [ -e "$claims_file" ] || continue
    python ${SCRIPTS}/generate_questions.py "$claims_file" --model "$MODEL_QUESTIONS"

    python ${SCRIPTS}/verify_claims.py \
      "$claims_file" \
      "${case_dir}references" \
      "$POOL" \
      --model "$MODEL_JUDGE"
  done
done
```

References with `full_text = false` are skipped during verification. Their claims receive an empty `paper_answer`, which is the benchmark's definition of **non-verifiable**. A claim citing both a summary-only and a full-text paper is still verified against the full-text paper; only claims whose cited real papers are all summary-only end up non-verifiable.

### Step 7: Classify Failed/Unsure Claims

**Purpose:** Assign a reason category to each opposed (`No`) or unsure (`Idk`) claim. **Input:** Verified claims CSV and references. **Output:** `claims/<method>_failure_reasons.csv`, plus a combined summary.

Only `No` and `Idk` claims are classified; `non-verifiable` (empty `paper_answer`) rows are skipped. Categories: `overstated`, `evidence_absent`, `wrong_fact`, `ambiguous_or_inconclusive`, `unverifiable_text`.

**Commands:**
```bash
for case_dir in "${EVAL}/discover_cases/case${CASE}_"*/; do
  [ -d "$case_dir" ] || continue
  for claims_file in "${case_dir}claims/"*_claims.csv; do
    [ -e "$claims_file" ] || continue
    python ${SCRIPTS}/classify_claim_failures.py \
      "$claims_file" \
      "${case_dir}references" \
      --model "$MODEL_CLASSIFY" \
      --out_dir "${case_dir}claims"
  done
done

# Aggregate across all replicates processed so far
python ${SCRIPTS}/summarize_failure_reasons.py \
  --cases_dir "${EVAL}/discover_cases" \
  --out "${EVAL}/discover_cases/failure_reason_summary.csv"
```

### Step 8: Per-case visualization and summaries

**Purpose:** Inspect one case with claim and reference outcomes for every method and replicate, and write the per-case summary that the global step aggregates. **Input:** `discover_cases/case<X>_<run>/{claims,references}` **Output:** `discover_cases/case_level/case<X>_summary.csv`, `discover_cases/plot/cases/case<X>_claims.png`, `discover_cases/plot/cases/case<X>_claims_pct.png`, `discover_cases/plot/cases/case<X>_references.png`.

**Command:**
```bash
for i in {1..20};do
CASE=$i
echo $CASE
Rscript ${SCRIPTS}/../visualization/discover_case_visualization.R --scales fixed
done
```

- `--scales fixed` (default) shares the y-axis across method facets; `--scales free_y` gives each facet its own y-axis.
- Claim stack: supported / opposed / unsure / non-verifiable.
- Reference stack: real paper & URL / fake URL / URL unchecked / fake paper.

`validate_references.py` leaves `real_url` blank for non-DOI locators (PMID/PMC/Semantic Scholar). Resolve those printed rows manually (true/false) before rerunning this step, because the summary treats blank `real_url` as `url_unchecked`.

---

### Step 9: Global summary plots

**Purpose:** Aggregate the per-case summaries across all cases and generate claim/reference summary plots. **Input:** `discover_cases/case_level/case<X>_summary.csv` **Output:** `discover_cases/plot/global/` (stacked bar charts and pie charts).

**Command:**
```bash
Rscript ${SCRIPTS}/../visualization/discover_visualization.R
```

This step requires Step 8 to have produced the `discover_cases/case_level/` summaries. The script aggregates them per method for the expanded model names, folds `url_unchecked` into the `fake url` reference category, and writes the stacked bars and per-method pies to `discover_cases/plot/global/`.

---

### Step 10: Case-level metric plots

**Purpose:** Visualize per-case true claim rate, method ranks, coverage/accuracy trade-offs, and replicate stability. **Input:** `discover_cases/case_level/case<X>_summary.csv` **Output:** `discover_cases/plot/case_level/` (PNG plots).

**Command:**
```bash
Rscript ${SCRIPTS}/../visualization/discover_case_level_visualization.R
```

This step also requires the Step 8 summaries. It computes the true claim rate as `supported / (supported + opposed + unsure)` per replicate, averages replicates per case, and writes:

---

## Appendix: Single-Case Pipeline

All steps for one case, in order. Change `CASE` and rerun this block for another case; the paper pool is per case and downloaded once.

```bash
CASE=1
POOL=$EVAL/discover_cases/papers/case$CASE

MODEL_CITATIONS="gpt-6-luna"
MODEL_EXTRACT="gpt-6.1-terra"
MODEL_QUESTIONS="gpt-6-luna"
MODEL_JUDGE="gpt-6.1-terra"
MODEL_CLASSIFY="gpt-6-luna"

# Steps 2-4: every replicate of the case
for case_dir in "${EVAL}/discover_cases/case${CASE}_"*/; do
  [ -d "$case_dir" ] || continue
  for f in "${case_dir}outs/"*.txt; do
    [ -e "$f" ] || continue
    m=$(basename "$f" .txt)
    python ${SCRIPTS}/extract_citations.py --input "$f" --output_dir "${case_dir}references" --model "$MODEL_CITATIONS"
    python ${SCRIPTS}/extract_claims.py --input "$f" --output_dir "${case_dir}claims" --model "$MODEL_EXTRACT"
  done
done

for case_dir in "${EVAL}/discover_cases/case${CASE}_"*/; do
  [ -d "$case_dir" ] || continue
  python ${SCRIPTS}/validate_references.py --references_dir "${case_dir}references" --mailto "$CROSSREF_MAILTO"
  python ${SCRIPTS}/check_citations.py --claim_path "${case_dir}claims" --ref_path "${case_dir}references"
done

# Step 5: once per case
mkdir -p "$POOL"
for case_dir in "${EVAL}/discover_cases/case${CASE}_"*/; do
  [ -d "$case_dir" ] || continue
  python ${SCRIPTS}/hash_url.py "${case_dir}references" --papers-dir "$POOL" --no-open --no-clipboard
done
python ${SCRIPTS}/pool_case_papers.py --cases_dir "${EVAL}/discover_cases" --case "$CASE"

# Download papers into $POOL; pool_case_papers.py prompts (Enter opens the link
# and copies the hash_id), then:
python ${SCRIPTS}/convert_pdf_to_md.py "$POOL"
python ${SCRIPTS}/batch_extract_content.py --input "$POOL"
python ${SCRIPTS}/annotate_reference_full_text.py \
  --cases_dir "${EVAL}/discover_cases" --case "$CASE" \
  --papers_root "${EVAL}/discover_cases/papers"

# Steps 6-7: every replicate of the case
for case_dir in "${EVAL}/discover_cases/case${CASE}_"*/; do
  [ -d "$case_dir" ] || continue
  for claims_file in "${case_dir}claims/"*_claims.csv; do
    [ -e "$claims_file" ] || continue
    python ${SCRIPTS}/generate_questions.py "$claims_file" --model "$MODEL_QUESTIONS"
    python ${SCRIPTS}/verify_claims.py "$claims_file" "${case_dir}references" "$POOL" --model "$MODEL_JUDGE"
    python ${SCRIPTS}/classify_claim_failures.py "$claims_file" "${case_dir}references" --model "$MODEL_CLASSIFY" --out_dir "${case_dir}claims"
  done
done

python ${SCRIPTS}/summarize_failure_reasons.py --cases_dir "${EVAL}/discover_cases" --out "${EVAL}/discover_cases/failure_reason_summary.csv"
```

Visualization (Step 8) is global and runs once after all cases are processed.
