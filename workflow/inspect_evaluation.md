# Inspect Benchmark Workflow

Targeted paper inspection and alignment evaluation. This workflow evaluates how well a method inspects a single target paper (identified by PMID) and extracts claims aligned with a gene and context.

## Methods

- **GeneKnow_inspect** — The GeneKnow inspection pipeline.
- **naive_1** (*Full-paper LLM*) — Feeds the entire full-text of the target paper directly to an LLM to generate a gene-context summary, without passage retrieval or verification.
- **naive_2** (*Hierarchical LLM*) — Retrieves relevant evidence passages from the paper, summarizes each passage individually, and then synthesizes a final article summary from those passage summaries; skips verification.

## Prerequisites

- Python 3.x
- `geneknow` CLI installed and on `PATH`
- `OPENAI_API_KEY` environment variable set
- Set working variables for the repository root, evaluation scripts, and GeneKnow scripts:
  ```bash
  EVAL=/path/to/GeneKnow_benchmark_v2
  SCRIPTS=$EVAL/scripts/eval
  ABLATION=$EVAL/scripts/ablation
  ```

## Test Cases

| id   | gene           | context                                             | PMID     |
| ---- | -------------- | --------------------------------------------------- | -------- |
| 1    | SOX9           | astrocyte astrocytic                                | 41271638 |
| 2    | PU.1           | macrophage                                          | 40673490 |
| 3    | PAX5           | B cell                                              | 39424985 |
| 4    | FOXP3          | Treg regulatory T cell                              | 36569832 |
| 5    | MYOD1 MYOD     | muscle cell muscle fiber myocyte                    | 36739949 |
| 6    | NEUROD1        | neuron nerve cell                                   | 39105169 |
| 7    | NKX2-1         | AT2 cell alveolar type II cell alveolar type 2 cell | 39284798 |
| 8    | RUNX2          | osteoblast                                          | 39337587 |
| 9    | OLIG2          | oligodendrocyte oligodendroglia OPC oligodendro     | 34172044 |
| 10   | CEBPA          | neutrophil granulocyte                              | 24584857 |
| 11   | NOTCH1         | leukemia AML ALL CML CLL                            | 40009499 |
| 12   | PD-1           | melanoma                                            | 30089911 |
| 13   | PD-L1          | non-small cell lung cancer NSCLC                    | 40050048 |
| 14   | KLF4           | colorectal cancer CRC                               | 37031197 |
| 15   | FOXA1          | prostate cancer                                     | 32946061 |
| 16   | ESR1           | breast cancer                                       | 37982575 |
| 17   | APOE4          | Alzheimer's disease Alzheimer disease AD            | 29861287 |
| 18   | TCF7L2         | diabetes mellitus diabetes T2D T2DM                 | 22782288 |
| 19   | FOXR2          | neuroblastoma NB-FOXR2                              | 26919435 |
| 20   | PAX3-FOXO1 P3F | rhabdomyosarcoma RMS ARMS FP-RMS FN-RMS             | 38102136 |

## Pipeline

### Step 1: Run Inspect Modes

**Purpose:** Generate inspection reports for each method against the target paper. **Input:** Gene, context, and target PMID. **Output:** Method-specific output directories and log files.

**Command:**
```bash
GENE="FOXA1"
CONTEXTS=("prostate cancer")
PMID=32946061
MODEL="gpt-6.1-terra"

# For cases with aliases, pass the gene as GENE:ALIAS (e.g. MYOD1:MYOD, PAX3-FOXO1:P3F).
{ time geneknow inspect -g $GENE -c "${CONTEXTS[@]}" -o . -n GeneKnow_inspect --model $MODEL --max-passages 5 --pmid $PMID --save-xml; } &> geneknow_inspect.log

{ time python ${ABLATION}/naive_inspect_1.py -g $GENE -c "${CONTEXTS[@]}" -o . -n naive_inspect_1 --pmid $PMID; } &> naive_inspect_1.log

{ time python ${ABLATION}/naive_inspect_2.py -g $GENE -c "${CONTEXTS[@]}" -o . -n naive_inspect_2 --max-passages 5 --pmid $PMID; } &> naive_inspect_2.log
```

---

### Step 2: Evaluate Alignment

**Purpose:** Assess how well each method's extracted claims align with the gene and context. **Input:** Method output directories and shared full-text evidence. **Output:** `alignment_fulltext_eval/`

**Prepare shared full-text evidence (once per case):**
```bash
python ${SCRIPTS}/build_fulltext_evidence.py --case_dir . --output_file fulltext_evidence.csv
```

**Command:**
```bash
methods=("GeneKnow_inspect" "naive_inspect_1" "naive_inspect_2")

for m in "${methods[@]}"; do
  python ${SCRIPTS}/inspect_alignment_eval.py --input_dir ${m} --output_dir alignment_fulltext_eval --gene $GENE --constraints "${CONTEXTS[@]}" --model "gpt-6.1-terra" --evidence_file fulltext_evidence.csv
done
```

For cases with aliases, append `--gene_aliases <alias>` (e.g. `--gene_aliases MYOD`, `--gene_aliases P3F`).

---

### Step 3: Draft Nugget Questions

**Purpose:** Define the curated set of yes/no questions that probe the gene's key roles and functions. **Input:** Manual curation of the gene's key roles and functions. **Output:** `nuggets/nugget_questions.csv`

---

### Step 4: Evaluate Coverage

**Purpose:** Measure coverage of the nugget questions. **Input:** Method output directories and nugget questions. **Output:** `coverage_eval/`

**Command:**
```bash
# inspect_coverage_eval.py reads nugget_questions.csv from the current directory.
for m in "${methods[@]}"; do
  ( cd nuggets && python ${SCRIPTS}/inspect_coverage_eval.py --input_dir ../${m} --output_dir ../coverage_eval --model "gpt-6.1-terra" )
done
```

### Step 5: Visualization

**Purpose:** Aggregate alignment, coverage, and F1 scores across all cases and generate summary plots. **Input:** `inspect_cases/case*/alignment_fulltext_eval/` and `inspect_cases/case*/coverage_eval/` **Output:** PNG plots (box plots and stacked bar chart).

**Command:**
```bash
Rscript ${SCRIPTS}/../visualization/inspect_visualization.R
```

**Note:** `inspect_visualization.R` reads `alignment_fulltext_eval/` and `coverage_eval/` and currently hardcodes `/mnt/c/...` paths for the repository root and fonts. On Windows, update those paths (or parameterize them with `EVAL`/`RAG_ROOT`) before running.

**What it plots:**
- Per-case alignment, coverage, and F1 scores (box plots).
- Claim type breakdown per method (stacked bar chart).

---

## Appendix: Single-Method Pipeline

If you prefer to evaluate one method at a time:

```bash
m="GeneKnow_inspect"

python ${SCRIPTS}/inspect_alignment_eval.py --input_dir ${m} --output_dir alignment_fulltext_eval --gene $GENE --constraints "${CONTEXTS[@]}" --model "gpt-6.1-terra" --evidence_file fulltext_evidence.csv

# Nuggets are manually drafted into nuggets/nugget_questions.csv; if they change,
# all subsequent coverage steps for every method must be re-run.

( cd nuggets && python ${SCRIPTS}/inspect_coverage_eval.py --input_dir ../${m} --output_dir ../coverage_eval --model "gpt-6.1-terra" )
```
