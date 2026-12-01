#!/usr/bin/env Rscript

# Per-case visualization of claim verification and reference validation.
#
# Usage:
#   Rscript discover_case_visualization.R [--scales fixed|free_y]
#
# Required environment variables:
#   EVAL  repo root (contains discover_cases/)
#   CASE      case number, e.g. 1
# Optional:
#   --scales  "fixed" (default) shares the y-axis across method facets;
#             "free_y" gives each facet its own y-axis. x is free either way so
#             missing replicates are omitted.
#
# Outputs:
#   discover_cases/case_level/case<X>_summary.csv
#   discover_cases/plot/cases/case<X>_claims.png
#   discover_cases/plot/cases/case<X>_claims_pct.png
#   discover_cases/plot/cases/case<X>_references.png

suppressPackageStartupMessages(library(ggplot2))
suppressPackageStartupMessages(library(scales))

parse_args <- function(args) {
  opts <- list(scales = "fixed")
  i <- 1
  while (i <= length(args)) {
    arg <- args[[i]]
    if (arg == "--scales") {
      if (i == length(args)) stop("--scales requires a value: fixed or free_y")
      opts$scales <- args[[i + 1]]
      i <- i + 2
    } else if (grepl("^--scales=", arg)) {
      opts$scales <- sub("^--scales=", "", arg)
      i <- i + 1
    } else {
      stop("Unknown argument: ", arg)
    }
  }
  opts
}

opts <- parse_args(commandArgs(trailingOnly = TRUE))
scales_mode <- tolower(opts$scales)
if (!scales_mode %in% c("fixed", "free_y", "free")) {
  stop("--scales must be one of: fixed, free_y")
}
facet_scales <- if (scales_mode %in% c("free_y", "free")) "free" else "free_x"

expanded <- Sys.getenv("EVAL")
case_env <- Sys.getenv("CASE")

if (expanded == "") stop("Set EVAL to the repository root.")
if (case_env == "") stop("Set CASE to a case number, e.g. CASE=1.")
case_num <- suppressWarnings(as.integer(case_env))
if (is.na(case_num)) stop("CASE must be an integer, e.g. 1.")

eval_dir <- file.path(expanded, "discover_cases")
plot_dir <- file.path(expanded, "discover_cases", "plot", "cases")
summary_dir <- file.path(expanded, "discover_cases", "case_level")
dir.create(plot_dir, recursive = TRUE, showWarnings = FALSE)
dir.create(summary_dir, recursive = TRUE, showWarnings = FALSE)

run_dirs <- file.path(eval_dir, sprintf("case%d_%d", case_num, 1:3))
run_dirs <- run_dirs[dir.exists(run_dirs)]
if (length(run_dirs) == 0) {
  stop(sprintf("No replicate directories found for case %d under %s", case_num, eval_dir))
}

method_order <- c(
  "GeneKnow", "Codex_with_skill", "Gemini-3.1-pro",
  "GPT-6", "OpenScholar", "Opus-5.5"
)

list_files <- function(run_dir, subdir, suffix) {
  if (!dir.exists(file.path(run_dir, subdir))) return(character(0))
  list.files(
    file.path(run_dir, subdir),
    pattern = paste0(suffix, "$"),
    full.names = TRUE
  )
}

claim_files <- unlist(lapply(run_dirs, list_files, subdir = "claims", suffix = "_claims\\.csv"))
ref_files <- unlist(lapply(run_dirs, list_files, subdir = "references", suffix = "_references\\.csv"))

methods <- unique(c(
  sub("_claims\\.csv$", "", basename(claim_files)),
  sub("_references\\.csv$", "", basename(ref_files))
))
methods <- c(intersect(method_order, methods), setdiff(sort(methods), method_order))
if (length(methods) == 0) stop("No claim or reference CSVs found for case ", case_num)

read_claims <- function(path) {
  df <- tryCatch(
    read.csv(path, check.names = FALSE, stringsAsFactors = FALSE),
    error = function(e) NULL
  )
  if (is.null(df) || !"paper_answer" %in% names(df)) return(NULL)

  pa <- tolower(trimws(ifelse(is.na(df$paper_answer), "", as.character(df$paper_answer))))
  data.frame(
    total_claims = nrow(df),
    supported = sum(pa == "yes"),
    opposed = sum(pa == "no"),
    unsure = sum(pa == "idk"),
    non_verifiable = sum(!pa %in% c("yes", "no", "idk")),
    stringsAsFactors = FALSE
  )
}

read_references <- function(path) {
  df <- tryCatch(
    read.csv(path, check.names = FALSE, stringsAsFactors = FALSE),
    error = function(e) NULL
  )
  if (is.null(df) || !all(c("real_reference", "real_url") %in% names(df))) return(NULL)

  rr <- tolower(trimws(ifelse(is.na(df$real_reference), "", as.character(df$real_reference))))
  ru <- tolower(trimws(ifelse(is.na(df$real_url), "", as.character(df$real_url))))

  data.frame(
    total_references = nrow(df),
    real_paper_url = sum(rr == "true" & ru == "true"),
    fake_paper = sum(rr == "false"),
    fake_url = sum(rr == "true" & ru == "false"),
    url_unchecked = sum(rr == "true" & !ru %in% c("true", "false")),
    unvalidated = sum(!rr %in% c("true", "false")),
    stringsAsFactors = FALSE
  )
}

claims_counts <- list()
refs_counts <- list()

for (run_dir in run_dirs) {
  run <- as.integer(sub(".*_", "", basename(run_dir)))

  for (method in methods) {
    claim_path <- file.path(run_dir, "claims", paste0(method, "_claims.csv"))
    ref_path <- file.path(run_dir, "references", paste0(method, "_references.csv"))

    if (file.exists(claim_path)) {
      counts <- read_claims(claim_path)
      if (!is.null(counts)) {
        claims_counts[[length(claims_counts) + 1]] <- data.frame(
          case = case_num, run = run, method = method, counts,
          stringsAsFactors = FALSE
        )
      }
    }

    if (file.exists(ref_path)) {
      counts <- read_references(ref_path)
      if (!is.null(counts)) {
        refs_counts[[length(refs_counts) + 1]] <- data.frame(
          case = case_num, run = run, method = method, counts,
          stringsAsFactors = FALSE
        )
      }
    }
  }
}

claims_wide <- if (length(claims_counts)) do.call(rbind, claims_counts) else NULL
refs_wide <- if (length(refs_counts)) do.call(rbind, refs_counts) else NULL

summary_df <- merge(
  if (is.null(claims_wide)) data.frame() else claims_wide,
  if (is.null(refs_wide)) data.frame() else refs_wide,
  by = c("case", "run", "method"),
  all = TRUE
)
if (nrow(summary_df) > 0) {
  summary_df <- summary_df[order(summary_df$method, summary_df$run), ]
} else {
  summary_df <- data.frame()
}

summary_path <- file.path(summary_dir, paste0("case", case_num, "_summary.csv"))
write.csv(summary_df, summary_path, row.names = FALSE, na = "")

claim_colors <- c(
  supported = "#b3cde3",
  opposed = "#fbb4ae",
  unsure = "#fed9a6",
  non_verifiable = "#e5d8bd"
)
ref_colors <- c(
  real_paper_url = "#8dd3c7",
  fake_url = "#fdb462",
  url_unchecked = "#bebada",
  fake_paper = "#fb8072",
  unvalidated = "grey70"
)

base_theme <- theme_bw() +
  theme(
    text = element_text(size = 8, family = "Arial"),
    legend.position = "bottom",
    legend.title = element_blank(),
    panel.grid.minor = element_blank(),
    strip.text = element_text(size = 7),
    axis.text.x = element_text(size = 7),
    axis.text.y = element_text(size = 7)
  )

if (!is.null(claims_wide) && nrow(claims_wide) > 0) {
  claim_outcomes <- c("supported", "opposed", "unsure", "non_verifiable")
  claims_long <- do.call(rbind, lapply(claim_outcomes, function(outcome) {
    data.frame(
      run = claims_wide$run,
      method = claims_wide$method,
      outcome = outcome,
      count = claims_wide[[outcome]],
      total_claims = claims_wide$total_claims,
      stringsAsFactors = FALSE
    )
  }))

  claims_long$run <- factor(claims_long$run, levels = sort(unique(claims_long$run)))
  claims_long$method <- factor(claims_long$method, levels = methods)
  claims_long$outcome <- factor(claims_long$outcome, levels = claim_outcomes)

  p_claims <- ggplot(claims_long, aes(x = run, y = count, fill = outcome)) +
    geom_col(width = 0.75) +
    facet_wrap(~method, ncol = 6, scales = facet_scales, drop = TRUE) +
    scale_fill_manual(values = claim_colors, drop = FALSE) +
    labs(
      title = sprintf("Case %d - claim verification", case_num),
      x = "Replicate",
      y = "Number of claims"
    ) +
    base_theme

  ggsave(
    file.path(plot_dir, sprintf("case%d_claims.png", case_num)),
    p_claims,
    width = 14,
    height = 3.5,
    dpi = 600
  )
  cat("Wrote claims plot\n")

  claims_pct <- claims_long[claims_long$total_claims > 0, ]
  claims_pct$share <- claims_pct$count / claims_pct$total_claims
  claims_pct$label <- ifelse(
    claims_pct$share > 0.05,
    percent(claims_pct$share, accuracy = 1),
    ""
  )

  p_claims_pct <- ggplot(claims_pct, aes(x = run, y = share, fill = outcome)) +
    geom_col(width = 0.75, position = "stack") +
    geom_text(
      aes(label = label),
      position = position_stack(vjust = 0.5),
      size = 1.6,
      colour = "grey20"
    ) +
    facet_wrap(~method, ncol = 6, scales = facet_scales, drop = TRUE) +
    scale_fill_manual(values = claim_colors, drop = FALSE) +
    scale_y_continuous(
      labels = percent_format(accuracy = 1),
      limits = c(0, 1),
      expand = c(0, 0)
    ) +
    labs(
      title = sprintf("Case %d - claim verification (proportion)", case_num),
      x = "Replicate",
      y = "Share of claims"
    ) +
    base_theme

  ggsave(
    file.path(plot_dir, sprintf("case%d_claims_pct.png", case_num)),
    p_claims_pct,
    width = 14,
    height = 3.5,
    dpi = 600
  )
  cat("Wrote claims percentage plot\n")
}

if (!is.null(refs_wide) && nrow(refs_wide) > 0) {
  ref_outcomes <- c("real_paper_url", "fake_url", "url_unchecked", "fake_paper")
  if (sum(refs_wide$unvalidated) > 0) ref_outcomes <- c(ref_outcomes, "unvalidated")

  refs_long <- do.call(rbind, lapply(ref_outcomes, function(outcome) {
    data.frame(
      run = refs_wide$run,
      method = refs_wide$method,
      outcome = outcome,
      count = refs_wide[[outcome]],
      stringsAsFactors = FALSE
    )
  }))

  refs_long$run <- factor(refs_long$run, levels = sort(unique(refs_long$run)))
  refs_long$method <- factor(refs_long$method, levels = methods)
  refs_long$outcome <- factor(refs_long$outcome, levels = ref_outcomes)

  p_refs <- ggplot(refs_long, aes(x = run, y = count, fill = outcome)) +
    geom_col(width = 0.75) +
    facet_wrap(~method, ncol = 6, scales = facet_scales, drop = TRUE) +
    scale_fill_manual(values = ref_colors, drop = FALSE) +
    labs(
      title = sprintf("Case %d - reference validation", case_num),
      x = "Replicate",
      y = "Number of references"
    ) +
    base_theme

  ggsave(
    file.path(plot_dir, sprintf("case%d_references.png", case_num)),
    p_refs,
    width = 14,
    height = 3.5,
    dpi = 600
  )
  cat("Wrote references plot\n")
}

cat(sprintf("Case %d: runs=%s methods=%s\n",
            case_num,
            paste(basename(run_dirs), collapse = ", "),
            paste(methods, collapse = ", ")))
cat("Summary:", summary_path, "\n")
