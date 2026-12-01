library(ggplot2)
library(scales)
library(RColorBrewer)
library(cowplot)

expanded <- Sys.getenv("EVAL")
if (expanded == "") stop("Set EVAL to the repository root.")
summary_dir <- file.path(expanded, "discover_cases", "case_level")
plot_dir <- file.path(expanded, "discover_cases", "plot", "case_level")
dir.create(plot_dir, recursive = TRUE, showWarnings = FALSE)

method_levels <- c("GeneKnow", "Codex_with_skill", "GPT-6", "Opus-5.5", "Gemini-3.1-pro", "OpenScholar")
method_labels <- c(
    "GeneKnow" = "GeneKnow Discover",
    "Codex_with_skill" = "Codex with skill",
    "Gemini-3.1-pro" = "Gemini 3.1 Pro",
    "GPT-6" = "GPT-6",
    "OpenScholar" = "OpenScholar",
    "Opus-5.5" = "Opus 5.5"
)

summary_files <- list.files(summary_dir, pattern = "^case[0-9]+_summary\\.csv$", full.names = TRUE)
if(length(summary_files) == 0) stop("No case-level summaries found in ", summary_dir)

dat <- do.call(rbind, lapply(summary_files, read.csv, stringsAsFactors = FALSE))
dat <- dat[dat$method %in% method_levels,]

ver <- dat$supported + dat$opposed + dat$unsure
dat$rate <- ifelse(ver > 0, dat$supported / ver, NA)
dat$unsure_rate <- ifelse(ver > 0, dat$unsure / ver, NA)

key <- paste(dat$method, dat$case, sep = "|")
case_rate <- tapply(dat$rate, key, mean, na.rm = TRUE)
case_unsure <- tapply(dat$unsure_rate, key, mean, na.rm = TRUE)
case_ver <- tapply(ver, key, mean, na.rm = TRUE)
case_refs <- tapply(dat$total_references, key, mean, na.rm = TRUE)
case_n <- tapply(dat$rate, key, function(v) sum(!is.na(v)))
case_range <- tapply(dat$rate, key, function(v){
    v <- v[!is.na(v)]
    if(length(v) >= 2) diff(range(v)) else NA_real_
})

parts <- strsplit(names(case_rate), "|", fixed = TRUE)
case_df <- data.frame(
    method = factor(sapply(parts, `[`, 1), levels = method_levels),
    case = as.integer(sapply(parts, `[`, 2)),
    rate = as.numeric(case_rate),
    unsure_rate = as.numeric(case_unsure),
    ver = as.numeric(case_ver),
    refs = as.numeric(case_refs),
    n_runs = as.integer(case_n),
    rep_range = as.numeric(case_range),
    stringsAsFactors = FALSE
)
case_df <- case_df[order(case_df$method, case_df$case),]
rownames(case_df) <- NULL
case_df$rank <- ave(case_df$rate, case_df$case, FUN = function(v) rank(-v, ties.method = "average"))
case_df$rank_label <- ifelse(
    is.na(case_df$rank),
    NA_character_,
    sub("\\.0$", "", formatC(case_df$rank, format = "f", digits = 1))
)
case_df$rank_text_colour <- ifelse(!is.na(case_df$rank) & case_df$rank > 3.5, "white", "black")

cd_mean <- tapply(case_df$rate, case_df$case, mean, na.rm = TRUE)
cd_se <- tapply(case_df$rate, case_df$case, function(v) sd(v) / sqrt(sum(!is.na(v))))
cd <- data.frame(
    case = as.integer(names(cd_mean)),
    mean = as.numeric(cd_mean),
    se = as.numeric(cd_se)
)
cd$case <- factor(cd$case, levels = cd$case[order(cd$mean)])

method_median <- tapply(case_df$rate, case_df$method, median, na.rm = TRUE)
median_df <- data.frame(
    method = factor(names(method_median), levels = method_levels),
    label = percent(as.numeric(method_median), accuracy = 0.1),
    stringsAsFactors = FALSE
)

# 1. True claim rate box plot
p1 <- ggplot(case_df, aes(x = method, y = rate)) +
    geom_boxplot(width = 0.55, outlier.shape = NA) +
    geom_jitter(
        width = 0.1, height = 0, shape = 21, fill = "lightgrey",
        colour = "grey50", stroke = 0.3, size = 1.1, alpha = 0.9
    ) +
    geom_text(
        data = median_df,
        aes(x = method, y = 1.03, label = label),
        inherit.aes = FALSE, size = 2, vjust = 0
    ) +
    scale_x_discrete(labels = method_labels) +
    scale_y_continuous(
        labels = percent_format(accuracy = 1),
        breaks = seq(0, 1, 0.25),
        limits = c(0, 1.12),
        expand = expansion(mult = c(0, 0))
    ) +
    labs(x = NULL, y = "True claim rate") +
    theme_bw() +
    theme(
        text = element_text(size = 8),
        panel.grid = element_blank(),
        axis.text = element_text(colour = "black"),
        axis.text.x = element_text(angle = 30, hjust = 1)
    )

ggsave(
    filename = "discover_true_claim_rate_box.png",
    plot = p1,
    device = "png",
    path = plot_dir,
    width = 3.0,
    height = 3.2,
    dpi = 600
)

# 2. True rate dot matrix
p2 <- ggplot(case_df, aes(x = case, y = method, size = ver, colour = rate)) +
    geom_point() +
    scale_x_continuous(breaks = 1:20, limits = c(0.5, 20.5)) +
    scale_y_discrete(labels = method_labels) +
    scale_size_area(max_size = 5, name = "Mean verifiable claims") +
    scale_colour_viridis_c(limits = c(0, 1), name = "True claim rate") +
    labs(x = "Case", y = NULL) +
    theme_bw()

ggsave(
    filename = "discover_method_case_true_rate_dot.png",
    plot = p2,
    device = "png",
    path = plot_dir,
    width = 7,
    height = 3.4,
    dpi = 600
)

# 3. Unsure rate companion dot matrix
p3 <- ggplot(case_df, aes(x = case, y = method, size = ver, colour = unsure_rate)) +
    geom_point() +
    scale_x_continuous(breaks = 1:20, limits = c(0.5, 20.5)) +
    scale_y_discrete(labels = method_labels) +
    scale_size_area(max_size = 5, name = "Mean verifiable claims") +
    scale_colour_viridis_c(limits = c(0, 0.6), name = "Unsure rate") +
    labs(x = "Case", y = NULL) +
    theme_bw()

ggsave(
    filename = "discover_method_case_unsure_rate_dot.png",
    plot = p3,
    device = "png",
    path = plot_dir,
    width = 7,
    height = 3.4,
    dpi = 600
)

# 4. Method rank heatmap per case
p4 <- ggplot(case_df, aes(x = case, y = method, fill = rank)) +
    geom_tile(colour = "white") +
    geom_text(
        data = case_df[!is.na(case_df$rank),],
        mapping = aes(x = case, y = method, label = rank_label),
        colour = case_df$rank_text_colour[!is.na(case_df$rank)],
        size = 2.3,
        inherit.aes = FALSE
    ) +
    scale_x_continuous(breaks = 1:20, limits = c(0.5, 20.5), expand = c(0, 0)) +
    scale_y_discrete(labels = method_labels, limits = rev(method_levels), expand = c(0, 0)) +
    scale_fill_viridis_c(
        limits = c(1, 6), breaks = 1:6, direction = -1,
        na.value = "grey85", name = "Rank (1 = best)"
    ) +
    labs(x = "Case", y = NULL) +
    theme_bw() +
    theme(
        text = element_text(size = 8),
        axis.text = element_text(colour = "black"),
        panel.grid = element_blank(),
        legend.position = "bottom",
        legend.direction = "horizontal",
        legend.key.width = unit(0.4, "in")
    )

ggsave(
    filename = "discover_method_case_rank_heatmap.png",
    plot = p4,
    device = "png",
    path = plot_dir,
    width = 7,
    height = 2.8,
    dpi = 600
)

# 4b. Combined rank heatmap (left) and true claim rate boxplot (right)
p4_combined <- p4 + theme(
    plot.margin = margin(t = 0.03, r = 0.1, b = 0.05, l = 0.1, unit = "in")
)
p1_combined <- p1 + theme(
    plot.margin = margin(t = 0.03, r = 0.1, b = 0.05, l = 0.1, unit = "in")
)

p_combined <- plot_grid(
    p4_combined, p1_combined,
    nrow = 1,
    align = "h",
    axis = "tb",
    rel_widths = c(2.5, 1)
)

ggsave(
    filename = "discover_method_rank_and_true_rate.png",
    plot = p_combined,
    device = "png",
    path = plot_dir,
    width = 7.5,
    height = 2.5,
    dpi = 600
)

# 5. Coverage vs accuracy
p5 <- ggplot(case_df, aes(x = ver, y = rate, colour = method, size = refs)) +
    geom_point(alpha = 0.85) +
    scale_x_log10() +
    scale_y_continuous(labels = percent_format(accuracy = 1), limits = c(0, 1)) +
    scale_colour_brewer(palette = "Dark2", name = "Method", labels = method_labels) +
    scale_size_area(max_size = 6, name = "Mean references") +
    labs(x = "Mean verifiable claims per case (log scale)", y = "True claim rate") +
    theme_bw()

ggsave(
    filename = "discover_coverage_vs_accuracy.png",
    plot = p5,
    device = "png",
    path = plot_dir,
    width = 5.5,
    height = 4,
    dpi = 600
)

# 6. Case difficulty
p6 <- ggplot(cd, aes(x = case, y = mean)) +
    geom_point(size = 1.8) +
    geom_errorbar(aes(ymin = mean - se, ymax = mean + se), width = 0.3) +
    scale_y_continuous(labels = percent_format(accuracy = 1), limits = c(0, 1)) +
    labs(x = "Case", y = "Mean true claim rate across methods") +
    theme_bw()

ggsave(
    filename = "discover_case_difficulty.png",
    plot = p6,
    device = "png",
    path = plot_dir,
    width = 6,
    height = 3,
    dpi = 600
)

# 7. Replicate stability dot matrix
stab <- case_df[!is.na(case_df$rep_range),]
singles <- case_df[is.na(case_df$rep_range),]

p7 <- ggplot(stab, aes(x = case, y = method, size = ver, colour = rep_range)) +
    geom_point() +
    geom_point(
        data = singles,
        mapping = aes(x = case, y = method),
        inherit.aes = FALSE,
        shape = 4,
        colour = "grey70",
        size = 1.5
    ) +
    scale_x_continuous(breaks = 1:20, limits = c(0.5, 20.5)) +
    scale_y_discrete(labels = method_labels) +
    scale_size_area(max_size = 5, name = "Mean verifiable claims") +
    scale_colour_viridis_c(limits = c(0, 0.45), name = "Replicate range") +
    labs(x = "Case", y = NULL) +
    theme_bw()

ggsave(
    filename = "discover_method_case_stability_dot.png",
    plot = p7,
    device = "png",
    path = plot_dir,
    width = 7,
    height = 3.4,
    dpi = 600
)
