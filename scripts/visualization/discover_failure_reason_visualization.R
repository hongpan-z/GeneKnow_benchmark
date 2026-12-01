#!/usr/bin/env Rscript

# Failure-reason visualization for the discover benchmark.
#
# Two levels:
#   (1) overall composition across cases and replicates
#   (2) case x method visualization
#
# Style: base R data handling + ggplot2 with theme_bw().
#
# Usage:
#   Rscript discover_failure_reason_visualization.R
#
# Environment:
#   EVAL  repo root (optional; inferred from the script location)
#
# Inputs:
#   discover_cases/failure_reason_summary.csv        (from summarize_failure_reasons.py)
#   discover_cases/case_level/case<X>_summary.csv    (from discover_case_visualization.R)
#
# Outputs:
#   discover_cases/failure_reason_aggregated.csv     (one wide master table)
#   discover_cases/plot/failure_reason/overall/*.png
#   discover_cases/plot/failure_reason/case_method/*.png

suppressPackageStartupMessages(library(ggplot2))
suppressPackageStartupMessages(library(scales))
suppressPackageStartupMessages(library(RColorBrewer))

# ---------------------------------------------------------------------------
# Paths
# ---------------------------------------------------------------------------

script_path <- ""
file_arg <- grep("^--file=", commandArgs(trailingOnly = FALSE), value = TRUE)
if (length(file_arg) > 0) {
    script_path <- sub("^--file=", "", file_arg[[1]])
}

expanded <- Sys.getenv("EVAL")
if (expanded == "") {
    if (nzchar(script_path) && file.exists(script_path)) {
        expanded <- dirname(dirname(dirname(normalizePath(script_path, winslash = "/"))))
    } else {
        stop("Set EVAL to the repository root.")
    }
}

discover_dir <- file.path(expanded, "discover_cases")
case_dir <- file.path(discover_dir, "case_level")
fr_path <- file.path(discover_dir, "failure_reason_summary.csv")
overall_dir <- file.path(discover_dir, "plot", "failure_reason", "overall")
cm_dir <- file.path(discover_dir, "plot", "failure_reason", "case_method")
dir.create(overall_dir, recursive = TRUE, showWarnings = FALSE)
dir.create(cm_dir, recursive = TRUE, showWarnings = FALSE)

if (!file.exists(fr_path)) stop("Missing input: ", fr_path)
if (!dir.exists(case_dir)) stop("Missing input directory: ", case_dir)

# ---------------------------------------------------------------------------
# Fixed levels, labels, colours
# ---------------------------------------------------------------------------

method_levels <- c(
    "GeneKnow", "Codex_with_skill", "Gemini-3.1-pro",
    "GPT-6", "OpenScholar", "Opus-5.5"
)
method_labels <- c(
    "GeneKnow" = "GeneKnow Discover",
    "Codex_with_skill" = "Codex with skill",
    "Gemini-3.1-pro" = "Gemini 3.1 Pro",
    "GPT-6" = "GPT-6",
    "OpenScholar" = "OpenScholar",
    "Opus-5.5" = "Opus 5.5"
)

reason_levels <- c(
    "evidence_absent", "overstated", "wrong_fact",
    "ambiguous_or_inconclusive", "unverifiable_text"
)
reason_labels <- c(
    "evidence_absent" = "Evidence absent",
    "overstated" = "Overstated",
    "wrong_fact" = "Wrong fact",
    "ambiguous_or_inconclusive" = "Ambiguous/inconclusive",
    "unverifiable_text" = "Unverifiable text"
)
reason_colors <- c(
    "evidence_absent" = "#fb8072",
    "overstated" = "#fdb462",
    "wrong_fact" = "#bebada",
    "ambiguous_or_inconclusive" = "#80b1d3",
    "unverifiable_text" = "#d9d9d9"
)
reason_cols <- paste0("n_", reason_levels)

mixed_label <- "mixed/low-N"
mixed_color <- "grey70"
dominant_levels <- c(reason_levels, mixed_label)
dominant_labels <- c(reason_labels, "mixed/low-N" = mixed_label)
dominant_colors <- c(reason_colors, "mixed/low-N" = mixed_color)

method_colors <- setNames(brewer.pal(6, "Dark2"), method_levels)

base_family <- "Arial"
base_theme <- theme_bw(base_family = base_family) +
    theme(
        text = element_text(size = 8),
        panel.grid.minor = element_blank()
    )

# ---------------------------------------------------------------------------
# Helpers (base R)
# ---------------------------------------------------------------------------

read_csv_safe <- function(path) {
    read.csv(
        path,
        stringsAsFactors = FALSE,
        check.names = FALSE,
        fileEncoding = "UTF-8-BOM"
    )
}

# Sum values within groups given as a data.frame of grouping columns.
group_sum <- function(values, groups) {
    key <- do.call(paste, c(lapply(groups, as.character), sep = "\r"))
    sums <- tapply(values, key, sum, na.rm = TRUE)
    as.numeric(sums[key])
}

to_long <- function(master) {
    do.call(rbind, lapply(seq_along(reason_levels), function(i) {
        data.frame(
            method = master$method,
            case = master$case,
            run = master$run,
            reason = reason_levels[i],
            count = master[[reason_cols[i]]],
            failed_claims = master$failed_claims,
            verifiable_claims = master$verifiable_claims,
            stringsAsFactors = FALSE
        )
    }))
}

save_png <- function(plot, dir, filename, width, height, dpi = 600) {
    ggsave(
        filename = filename,
        plot = plot,
        device = "png",
        path = dir,
        width = width,
        height = height,
        dpi = dpi
    )
}

# ---------------------------------------------------------------------------
# Build the single aggregated master table
# ---------------------------------------------------------------------------

case_files <- list.files(case_dir, pattern = "^case[0-9]+_summary\\.csv$", full.names = TRUE)
if (length(case_files) == 0) stop("No case-level summaries found in ", case_dir)

case_df <- do.call(rbind, lapply(case_files, read_csv_safe))
case_df$method <- as.character(case_df$method)
case_df <- case_df[case_df$method %in% method_levels, , drop = FALSE]

case_df$case <- as.integer(case_df$case)
case_df$run <- as.integer(case_df$run)
num_cols <- c("total_claims", "supported", "opposed", "unsure", "non_verifiable")
for (col in num_cols) case_df[[col]] <- as.numeric(case_df[[col]])

# Collapse accidental duplicate method x case x run rows.
dup_key <- do.call(paste, c(case_df[c("method", "case", "run")], sep = "\r"))
if (anyDuplicated(dup_key)) {
    sums <- aggregate(case_df[, num_cols], by = case_df[c("method", "case", "run")], FUN = sum)
    case_df <- sums
}

fr <- read_csv_safe(fr_path)
fr$method <- as.character(fr$method)
fr <- fr[fr$method %in% method_levels, , drop = FALSE]
fr_parts <- strsplit(as.character(fr$case), "_", fixed = TRUE)
fr$case <- as.integer(sub("^case", "", vapply(fr_parts, `[`, character(1), 1)))
fr$run <- as.integer(vapply(fr_parts, `[`, character(1), 2))
fr$failure_reason <- as.character(fr$failure_reason)
fr$count <- as.numeric(fr$count)

unknown_reasons <- setdiff(unique(fr$failure_reason), reason_levels)
if (length(unknown_reasons) > 0) {
    stop("Unknown failure_reason values: ", paste(unknown_reasons, collapse = ", "))
}

# Keys are the union of case-level rows and any rows carrying failure reasons.
keys <- unique(rbind(
    case_df[c("method", "case", "run")],
    fr[c("method", "case", "run")]
))

master <- merge(keys, case_df, by = c("method", "case", "run"), all.x = TRUE)

agg_fr <- aggregate(
    fr$count,
    by = fr[c("method", "case", "run", "failure_reason")],
    FUN = sum
)
names(agg_fr)[ncol(agg_fr)] <- "count"

for (i in seq_along(reason_levels)) {
    reason <- reason_levels[i]
    col <- reason_cols[i]
    sub <- agg_fr[agg_fr$failure_reason == reason, c("method", "case", "run", "count")]
    names(sub)[4] <- col
    master <- merge(master, sub, by = c("method", "case", "run"), all.x = TRUE)
    master[[col]][is.na(master[[col]])] <- 0
}

master$verifiable_claims <- master$supported + master$opposed + master$unsure
master$failed_claims <- master$opposed + master$unsure
master$n_classified <- rowSums(master[, reason_cols, drop = FALSE])

# If a cell carries failure reasons but has no case-level row, fall back to the
# classified total as the failure denominator.
missing_failed <- is.na(master$failed_claims)
master$failed_claims[missing_failed] <- master$n_classified[missing_failed]
master$failure_rate <- ifelse(
    !is.na(master$verifiable_claims) & master$verifiable_claims > 0,
    master$failed_claims / master$verifiable_claims,
    NA_real_
)

master$method <- factor(master$method, levels = method_levels)
master <- master[order(master$method, master$case, master$run), , drop = FALSE]
rownames(master) <- NULL

master_out <- master[, c(
    "method", "case", "run",
    "total_claims", "supported", "opposed", "unsure", "non_verifiable",
    "verifiable_claims", "failed_claims", "failure_rate",
    reason_cols, "n_classified"
)]
master_out$method <- as.character(master_out$method)

out_table <- file.path(discover_dir, "failure_reason_aggregated.csv")
write.csv(master_out, out_table, row.names = FALSE, na = "")

# ---------------------------------------------------------------------------
# Validation
# ---------------------------------------------------------------------------

cat("Wrote aggregated table:", out_table, "\n")
cat(sprintf(
    "Rows (method x case x run): %d | methods: %d | cases: %d | runs: %s\n",
    nrow(master),
    length(unique(master$method)),
    length(unique(master$case)),
    paste(sort(unique(master$run)), collapse = ",")
))

mismatch <- which(
    !is.na(master$failed_claims) & master$n_classified != master$failed_claims
)
if (length(mismatch) > 0) {
    warning(sprintf(
        "%d rows have n_classified != failed_claims (see master table).",
        length(mismatch)
    ))
}

cat(sprintf(
    "Pooled failed claims: %d | pooled classified: %d\n",
    sum(master$failed_claims, na.rm = TRUE),
    sum(master$n_classified, na.rm = TRUE)
))
cat(sprintf(
    "Reason totals: %s\n",
    paste(sprintf("%s=%d", reason_levels, colSums(master[, reason_cols, drop = FALSE])),
          collapse = ", ")
))

# ---------------------------------------------------------------------------
# Long-format data used by the plots
# ---------------------------------------------------------------------------

long <- to_long(master)
long$method <- factor(long$method, levels = method_levels)
long$reason <- factor(long$reason, levels = reason_levels)

long$total_in_group <- group_sum(long$count, long[c("method", "case", "run")])
long$share <- ifelse(long$total_in_group > 0, long$count / long$total_in_group, NA_real_)

# ---------------------------------------------------------------------------
# Level 1 - Overall composition
# ---------------------------------------------------------------------------

## P1: composition by method (counts + shares), pooled over cases and runs -----

by_method <- aggregate(long$count, by = long[c("method", "reason")], FUN = sum)
names(by_method)[ncol(by_method)] <- "count"

all_rows <- aggregate(by_method$count, by = by_method["reason"], FUN = sum)
names(all_rows)[ncol(all_rows)] <- "count"
all_rows$method <- "All"
by_method$method <- as.character(by_method$method)
by_method <- rbind(all_rows[, c("method", "reason", "count")],
                   by_method[, c("method", "reason", "count")])

by_method$method <- factor(by_method$method, levels = c("All", method_levels))
by_method$reason <- factor(by_method$reason, levels = reason_levels)
by_method$total <- group_sum(by_method$count, by_method["method"])
by_method$share <- ifelse(by_method$total > 0, by_method$count / by_method$total, NA_real_)
by_method$label <- ifelse(
    !is.na(by_method$share) & by_method$share >= 0.05,
    percent(by_method$share, accuracy = 1),
    ""
)
method_totals <- aggregate(by_method$count, by = by_method["method"], FUN = sum)
names(method_totals)[ncol(method_totals)] <- "total"

method_labels_all <- c(method_labels, "All" = "All methods")

p1a <- ggplot(by_method, aes(x = method, y = count, fill = reason)) +
    geom_col(width = 0.7) +
    geom_text(
        data = method_totals,
        mapping = aes(x = method, y = total, label = total),
        inherit.aes = FALSE, vjust = -0.3, size = 2.4
    ) +
    scale_x_discrete(labels = method_labels_all) +
    scale_fill_manual(values = reason_colors, labels = reason_labels, drop = FALSE) +
    labs(x = NULL, y = "Failed claims", fill = "Failure reason") +
    base_theme +
    theme(
        legend.position = "bottom",
        axis.text.x = element_text(angle = 30, hjust = 1)
    )

p1b <- ggplot(by_method, aes(x = method, y = share, fill = reason)) +
    geom_col(width = 0.7, position = "fill") +
    geom_text(
        aes(label = label),
        position = position_stack(vjust = 0.5),
        size = 1.9, colour = "grey20"
    ) +
    scale_x_discrete(labels = method_labels_all) +
    scale_y_continuous(labels = percent_format(accuracy = 1), expand = c(0, 0)) +
    scale_fill_manual(values = reason_colors, labels = reason_labels, drop = FALSE) +
    labs(x = NULL, y = "Share of failed claims", fill = "Failure reason") +
    base_theme +
    theme(
        legend.position = "bottom",
        axis.text.x = element_text(angle = 30, hjust = 1)
    )

save_png(p1a, overall_dir, "discover_failure_reason_by_method_counts.png", 8.0, 3.6)
save_png(p1b, overall_dir, "discover_failure_reason_by_method_share.png", 8.0, 3.6)
if (requireNamespace("patchwork", quietly = TRUE)) {
    p1a_combined <- p1a + theme(legend.position = "none")
    p1 <- patchwork::wrap_plots(p1a_combined, p1b, ncol = 1) +
        patchwork::plot_annotation(tag_levels = "A")
    save_png(p1, overall_dir, "discover_failure_reason_by_method.png", 8.0, 6.4)
}

## P2: replicate consistency --------------------------------------------------

by_run <- aggregate(long$count, by = long[c("method", "run", "reason")], FUN = sum)
names(by_run)[ncol(by_run)] <- "count"
by_run$reason <- factor(by_run$reason, levels = reason_levels)
by_run$total <- group_sum(by_run$count, by_run[c("method", "run")])
by_run$share <- ifelse(by_run$total > 0, by_run$count / by_run$total, NA_real_)
by_run$run <- factor(by_run$run, levels = sort(unique(by_run$run)))
run_totals <- aggregate(by_run$count, by = by_run[c("method", "run")], FUN = sum)
names(run_totals)[ncol(run_totals)] <- "total"
run_totals <- run_totals[run_totals$total > 0, , drop = FALSE]
by_run <- by_run[!is.na(by_run$share), , drop = FALSE]

p2 <- ggplot(by_run, aes(x = run, y = share, fill = reason)) +
    geom_col(width = 0.75, position = "fill") +
    geom_text(
        data = run_totals,
        mapping = aes(x = run, y = 1.02, label = total),
        inherit.aes = FALSE, vjust = 0, size = 2.1
    ) +
    facet_wrap(~method, ncol = 3, labeller = as_labeller(method_labels)) +
    scale_y_continuous(labels = percent_format(accuracy = 1), expand = c(0, 0)) +
    scale_fill_manual(values = reason_colors, labels = reason_labels, drop = FALSE) +
    labs(x = "Replicate", y = "Share of failed claims", fill = "Failure reason") +
    base_theme +
    theme(
        legend.position = "bottom",
        panel.spacing = unit(0.4, "lines")
    )

save_png(p2, overall_dir, "discover_failure_reason_replicates.png", 8.0, 4.8)

## P3: composition by case (counts + shares), pooled over methods and runs ----

by_case <- aggregate(long$count, by = long[c("case", "reason")], FUN = sum)
names(by_case)[ncol(by_case)] <- "count"
case_totals <- aggregate(by_case$count, by = by_case["case"], FUN = sum)
names(case_totals)[ncol(case_totals)] <- "total"
case_order <- case_totals$case[order(case_totals$total, decreasing = TRUE)]
by_case$case <- factor(by_case$case, levels = case_order)
by_case$total <- group_sum(by_case$count, by_case["case"])
by_case$share <- ifelse(by_case$total > 0, by_case$count / by_case$total, NA_real_)
by_case$label <- ifelse(
    !is.na(by_case$share) & by_case$share >= 0.08,
    percent(by_case$share, accuracy = 1),
    ""
)
case_totals$case <- factor(case_totals$case, levels = case_order)

p3a <- ggplot(by_case, aes(x = case, y = count, fill = reason)) +
    geom_col(width = 0.8) +
    geom_text(
        data = case_totals,
        mapping = aes(x = case, y = total, label = total),
        inherit.aes = FALSE, vjust = -0.3, size = 1.9
    ) +
    scale_fill_manual(values = reason_colors, labels = reason_labels, drop = FALSE) +
    labs(x = "Case (ordered by failure volume)", y = "Failed claims", fill = "Failure reason") +
    base_theme +
    theme(
        legend.position = "bottom",
        axis.text.x = element_text(size = 6)
    )

p3b <- ggplot(by_case, aes(x = case, y = share, fill = reason)) +
    geom_col(width = 0.8, position = "fill") +
    geom_text(
        aes(label = label),
        position = position_stack(vjust = 0.5),
        size = 1.5, colour = "grey20"
    ) +
    scale_y_continuous(labels = percent_format(accuracy = 1), expand = c(0, 0)) +
    scale_fill_manual(values = reason_colors, labels = reason_labels, drop = FALSE) +
    labs(x = "Case (ordered by failure volume)", y = "Share of failed claims", fill = "Failure reason") +
    base_theme +
    theme(
        legend.position = "bottom",
        axis.text.x = element_text(size = 6)
    )

save_png(p3a, overall_dir, "discover_failure_reason_by_case_counts.png", 7.5, 3.2)
save_png(p3b, overall_dir, "discover_failure_reason_by_case_share.png", 7.5, 3.2)
if (requireNamespace("patchwork", quietly = TRUE)) {
    p3a_combined <- p3a + theme(legend.position = "none")
    p3 <- patchwork::wrap_plots(p3a_combined, p3b, ncol = 1) +
        patchwork::plot_annotation(tag_levels = "A")
    save_png(p3, overall_dir, "discover_failure_reason_by_case.png", 7.5, 6.2)
}

## P4: method x reason profile heatmap ----------------------------------------

prof <- by_method[by_method$method != "All", , drop = FALSE]
prof$method <- factor(prof$method, levels = method_levels)
prof$total <- group_sum(prof$count, prof["method"])
prof$share <- ifelse(prof$total > 0, prof$count / prof$total, NA_real_)
prof$label <- sprintf("%d (%.0f%%)", prof$count, 100 * prof$share)

p4 <- ggplot(prof, aes(x = reason, y = method, fill = share)) +
    geom_tile(colour = "white") +
    geom_text(aes(label = label), size = 2.0) +
    scale_x_discrete(labels = reason_labels) +
    scale_y_discrete(labels = method_labels) +
    scale_fill_gradient(
        low = "white", high = "#fb8072",
        labels = percent_format(accuracy = 1),
        name = "Share within method"
    ) +
    labs(x = NULL, y = NULL) +
    base_theme +
    theme(
        panel.grid = element_blank(),
        axis.text.x = element_text(angle = 20, hjust = 1)
    )

save_png(p4, overall_dir, "discover_failure_reason_method_reason_heatmap.png", 6.2, 3.6)

## P5: reason incidence per 100 verifiable claims -----------------------------

method_denom <- aggregate(
    master[, c("verifiable_claims", "failed_claims")],
    by = master["method"],
    FUN = sum,
    na.rm = TRUE
)
method_denom$method <- as.character(method_denom$method)

rate_df <- by_method[by_method$method != "All", c("method", "reason", "count")]
rate_df$method <- as.character(rate_df$method)
rate_df <- merge(rate_df, method_denom, by = "method", all.x = TRUE)
rate_df$rate_per100 <- ifelse(
    rate_df$verifiable_claims > 0,
    100 * rate_df$count / rate_df$verifiable_claims,
    NA_real_
)
rate_df$method <- factor(rate_df$method, levels = method_levels)
rate_df$reason <- factor(rate_df$reason, levels = reason_levels)

p5a <- ggplot(rate_df, aes(x = reason, y = method, fill = rate_per100)) +
    geom_tile(colour = "white") +
    geom_text(aes(label = sprintf("%.1f", rate_per100)), size = 1.9) +
    scale_x_discrete(labels = reason_labels) +
    scale_y_discrete(labels = method_labels) +
    scale_fill_gradient(
        low = "white", high = "#fb8072",
        name = "Per 100\nverifiable claims"
    ) +
    labs(x = NULL, y = NULL) +
    base_theme +
    theme(
        panel.grid = element_blank(),
        axis.text.x = element_text(angle = 20, hjust = 1)
    )

save_png(p5a, overall_dir, "discover_failure_reason_rate_per100_heatmap.png", 6.2, 3.6)

p5b <- ggplot(rate_df, aes(x = reason, y = rate_per100, fill = method)) +
    geom_col(position = position_dodge(width = 0.8), width = 0.75) +
    scale_x_discrete(labels = reason_labels) +
    scale_fill_manual(
        values = method_colors,
        breaks = method_levels,
        labels = method_labels[method_levels],
        name = "Method"
    ) +
    labs(x = NULL, y = "Failures per 100 verifiable claims") +
    base_theme +
    theme(
        legend.position = "bottom",
        axis.text.x = element_text(angle = 20, hjust = 1)
    )

save_png(p5b, overall_dir, "discover_failure_reason_rate_per100_bar.png", 6.6, 3.6)

# ---------------------------------------------------------------------------
# Level 2 - Case x method
# ---------------------------------------------------------------------------

## P6: bubble matrix (size = failures, colour = strict-majority reason) -------

case_method <- aggregate(
    master[, c("n_classified", reason_cols), drop = FALSE],
    by = master[c("method", "case")],
    FUN = sum
)
cell_counts <- as.matrix(case_method[, reason_cols, drop = FALSE])
n_fail <- rowSums(cell_counts)
max_col <- max.col(cell_counts, ties.method = "first")
max_val <- cell_counts[cbind(seq_len(nrow(cell_counts)), max_col)]
n_at_max <- rowSums(cell_counts == max_val)
max_share <- ifelse(n_fail > 0, max_val / n_fail, NA_real_)

dominant <- rep(mixed_label, nrow(case_method))
keep <- n_fail >= 3 & n_at_max == 1 & !is.na(max_share) & max_share >= 0.5
dominant[keep] <- reason_levels[max_col[keep]]

case_method$n_fail <- n_fail
case_method$dominant <- factor(dominant, levels = dominant_levels)
bubble_df <- case_method[case_method$n_fail > 0, , drop = FALSE]
bubble_df$method <- factor(bubble_df$method, levels = method_levels)
bubble_df$color <- as.character(bubble_df$dominant)

p6 <- ggplot(bubble_df, aes(x = case, y = method, size = n_fail, colour = dominant)) +
    geom_point(alpha = 0.9) +
    geom_text(aes(label = n_fail), size = 1.8, colour = "grey15") +
    scale_x_continuous(breaks = 1:20, limits = c(0.5, 20.5), expand = c(0, 0)) +
    scale_y_discrete(labels = method_labels) +
    scale_size_area(max_size = 9, name = "Failed claims") +
    scale_colour_manual(
        values = dominant_colors,
        breaks = dominant_levels,
        labels = dominant_labels[dominant_levels],
        drop = FALSE,
        name = "Dominant reason\n(>=50%, N>=3)"
    ) +
    labs(x = "Case", y = NULL) +
    base_theme +
    theme(panel.grid.minor = element_blank())

save_png(p6, cm_dir, "discover_failure_reason_case_method_bubble.png", 8.0, 3.6)

## P7: case x method total-failure heatmap ------------------------------------

grid <- expand.grid(
    method = method_levels,
    case = 1:20,
    stringsAsFactors = FALSE
)
totals_df <- aggregate(case_method$n_fail, by = case_method[c("method", "case")], FUN = sum)
names(totals_df)[ncol(totals_df)] <- "n_fail"
grid <- merge(grid, totals_df, by = c("method", "case"), all.x = TRUE)
grid$n_fail[is.na(grid$n_fail)] <- 0
grid$method <- factor(grid$method, levels = method_levels)
grid$label <- ifelse(grid$n_fail > 0, grid$n_fail, "")

p7 <- ggplot(grid, aes(x = case, y = method, fill = n_fail)) +
    geom_tile(colour = "white") +
    geom_text(aes(label = label), size = 1.8) +
    scale_x_continuous(breaks = 1:20, limits = c(0.5, 20.5), expand = c(0, 0)) +
    scale_y_discrete(labels = method_labels, expand = c(0, 0)) +
    scale_fill_gradient(
        low = "white", high = "#fb8072",
        trans = "sqrt", name = "Failed claims"
    ) +
    labs(x = "Case", y = NULL) +
    base_theme +
    theme(panel.grid = element_blank())

save_png(p7, cm_dir, "discover_failure_reason_case_method_heatmap.png", 8.0, 3.6)

## P7b: case x method valid-replicate heatmap ---------------------------------

manifest <- read_csv_safe(file.path(discover_dir, "run_status_manifest.csv"))
valid <- manifest[manifest$status == "successful", , drop = FALSE]
valid$method <- as.character(valid$method)
valid$case <- as.integer(valid$case)
valid_runs <- aggregate(
    valid$run,
    by = valid[c("method", "case")],
    FUN = function(x) length(unique(x))
)
names(valid_runs)[ncol(valid_runs)] <- "n_valid"

grid_reps <- expand.grid(method = method_levels, case = 1:20, stringsAsFactors = FALSE)
grid_reps <- merge(grid_reps, valid_runs, by = c("method", "case"), all.x = TRUE)
grid_reps$n_valid[is.na(grid_reps$n_valid)] <- 0
grid_reps$method <- factor(grid_reps$method, levels = method_levels)
grid_reps$label_col <- ifelse(grid_reps$n_valid >= 2, "white", "grey15")

p7b <- ggplot(grid_reps, aes(x = case, y = method, fill = factor(n_valid))) +
    geom_tile(colour = "white") +
    geom_text(aes(label = n_valid, colour = label_col), size = 1.8) +
    scale_colour_identity() +
    scale_x_continuous(breaks = 1:20, limits = c(0.5, 20.5), expand = c(0, 0)) +
    scale_y_discrete(labels = method_labels, expand = c(0, 0)) +
    scale_fill_manual(
        values = c("0" = "#f2f2f2", "1" = "#c6dbef",
                   "2" = "#6baed6", "3" = "#2171b5"),
        drop = FALSE, name = "Valid replicates"
    ) +
    labs(x = "Case", y = NULL) +
    base_theme +
    theme(panel.grid = element_blank())

save_png(
    p7b, cm_dir, "discover_valid_replicates_case_method_heatmap.png", 7.5, 3.375
)

## P8: reason-specific small multiples ---------------------------------------

make_reason_heat <- function(reason) {
    col <- paste0("n_", reason)
    agg <- aggregate(
        master[[col]],
        by = master[c("method", "case")],
        FUN = sum
    )
    names(agg)[ncol(agg)] <- "n"
    g <- expand.grid(method = method_levels, case = 1:20, stringsAsFactors = FALSE)
    g <- merge(g, agg, by = c("method", "case"), all.x = TRUE)
    g$n[is.na(g$n)] <- 0
    g$method <- factor(g$method, levels = method_levels)
    g$label <- ifelse(g$n > 0, g$n, "")

    ggplot(g, aes(x = case, y = method, fill = n)) +
        geom_tile(colour = "white") +
        geom_text(aes(label = label), size = 1.5) +
        scale_x_continuous(breaks = 1:20, limits = c(0.5, 20.5), expand = c(0, 0)) +
        scale_y_discrete(labels = method_labels, expand = c(0, 0)) +
        scale_fill_gradient(
            low = "white", high = reason_colors[reason],
            trans = "sqrt", name = "Claims"
        ) +
        labs(x = "Case", y = NULL, title = reason_labels[reason]) +
        base_theme +
        theme(
            panel.grid = element_blank(),
            axis.text.x = element_text(size = 5),
            plot.title = element_text(size = 8, hjust = 0.5)
        )
}

observed_reasons <- c(
    "evidence_absent", "overstated", "wrong_fact", "ambiguous_or_inconclusive"
)
reason_plots <- lapply(observed_reasons, make_reason_heat)

if (requireNamespace("patchwork", quietly = TRUE)) {
    p8 <- patchwork::wrap_plots(reason_plots, ncol = 2)
    save_png(p8, cm_dir, "discover_failure_reason_case_method_by_reason.png", 7.5, 4.17)
} else {
    for (i in seq_along(observed_reasons)) {
        save_png(
            reason_plots[[i]], cm_dir,
            paste0("discover_failure_reason_case_method_", observed_reasons[i], ".png"),
            6.5, 2.8
        )
    }
}

## P9: faceted 100% stacked case x method (low-N greyed) ---------------------

stacked <- aggregate(long$count, by = long[c("method", "case", "reason")], FUN = sum)
names(stacked)[ncol(stacked)] <- "count"
stacked$total <- group_sum(stacked$count, stacked[c("method", "case")])
stacked$share <- ifelse(stacked$total > 0, stacked$count / stacked$total, NA_real_)
stacked$alpha_grp <- ifelse(stacked$total >= 3, "n>=3", "n<3")
stacked$method <- factor(stacked$method, levels = method_levels)
stacked$reason <- factor(stacked$reason, levels = reason_levels)
stacked <- stacked[!is.na(stacked$share), , drop = FALSE]

p9 <- ggplot(stacked, aes(x = case, y = share, fill = reason, alpha = alpha_grp)) +
    geom_col(width = 1, position = "stack") +
    facet_wrap(~method, ncol = 3, labeller = as_labeller(method_labels)) +
    scale_x_continuous(breaks = c(1, 5, 10, 15, 20), expand = c(0, 0)) +
    scale_y_continuous(labels = percent_format(accuracy = 1), expand = c(0, 0)) +
    scale_fill_manual(values = reason_colors, labels = reason_labels, drop = FALSE) +
    scale_alpha_manual(values = c("n>=3" = 1, "n<3" = 0.35), guide = "none") +
    labs(
        x = "Case", y = "Share of failed claims", fill = "Failure reason",
        caption = "Faded bars: fewer than 3 failed claims in the case x method cell."
    ) +
    base_theme +
    theme(
        legend.position = "bottom",
        panel.spacing = unit(0.3, "lines"),
        plot.caption = element_text(size = 6, colour = "grey40")
    )

save_png(p9, cm_dir, "discover_failure_reason_case_method_stacked.png", 9.0, 5.0)

selected_dir <- file.path(discover_dir, "plot", "selected")
if (dir.exists(selected_dir)) {
    for (f in c("discover_failure_reason_case_method_by_reason.png",
                "discover_valid_replicates_case_method_heatmap.png")) {
        file.copy(file.path(cm_dir, f), file.path(selected_dir, f), overwrite = TRUE)
    }
}

cat("Wrote plots to:\n  ", overall_dir, "\n  ", cm_dir, "\n")
