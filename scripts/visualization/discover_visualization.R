library(ggplot2)
library(ggrepel)
library(scales)
library(dplyr)
library(tidyr)
library(extrafont)
font_dir <- Sys.getenv("FONT_DIR", "/mnt/c/projects_update/RAG_project/fonts")
if (dir.exists(font_dir)) font_import(font_dir, prompt = FALSE)

expanded <- Sys.getenv("EVAL")
if (expanded == "") stop("Set EVAL to the repository root.")
plot_dir = file.path(expanded, "discover_cases", "plot", "global")
summary_dir = file.path(expanded, "discover_cases", "case_level")
dir.create(plot_dir, recursive = TRUE, showWarnings = FALSE)

methods_test = c(
    "GeneKnow" = "GeneKnow Discover",
    "Codex_with_skill" = "Codex with skill",
    "Gemini-3.1-pro" = "Gemini 3.1 Pro",
    "GPT-6" = "GPT-6",
    "OpenScholar" = "OpenScholar",
    "Opus-5.5" = "Opus 5.5"
)

## Read in per-case summaries
summary_files <- list.files(summary_dir, pattern = "^case[0-9]+_summary\\.csv$", full.names = TRUE)
if(length(summary_files) == 0) stop("No case-level summaries found in ", summary_dir)
summary_df <- do.call(rbind, lapply(summary_files, read.csv, stringsAsFactors = FALSE))
summary_df <- summary_df[summary_df$method %in% names(methods_test),]
if(nrow(summary_df) == 0) stop("No rows for the configured methods in ", summary_dir)

alg_total_df <- summary_df %>%
    group_by(method) %>%
    summarise(
        across(c("supported", "opposed", "unsure", "non_verifiable"), sum),
        .groups = "drop"
    )

alg_total_long_df <- alg_total_df %>%
    pivot_longer(
        cols = c("supported", "opposed", "unsure", "non_verifiable"),
        names_to = "type",
        values_to = "count"
    )

ref_total_df <- summary_df %>%
    group_by(method) %>%
    summarise(
        "real paper&url" = sum(real_paper_url),
        "fake paper" = sum(fake_paper),
        "fake url" = sum(fake_url) + sum(url_unchecked),
        .groups = "drop"
    )

ref_total_long_df <- ref_total_df %>%
    pivot_longer(
        cols = c("real paper&url", "fake paper", "fake url"),
        names_to = "type",
        values_to = "count"
    )


# Plot claim stacked bar plot
claim_type_colors = c("supported" = "#b3cde3", "unsure" = "#fed9a6", "opposed" = "#fbb4ae", "non_verifiable" = "#e5d8bd")
alg_total_long_df$type <- factor(alg_total_long_df$type, levels = rev(c("supported", "unsure", "opposed", "non_verifiable")))
alg_total_long_df$method <- factor(alg_total_long_df$method, levels = c(names(methods_test)))

p1 <- ggplot(alg_total_long_df, aes(x = method, y = count, fill = type)) +
    geom_bar(stat = "identity", width = 0.6) +
    scale_x_discrete(labels = methods_test) +
    scale_fill_manual(values = claim_type_colors) +
    theme_bw() +
    labs(
        y = "Number of claims",
        fill = "claim type"
    ) +
    theme(
        aspect.ratio = 0.7,
        legend.position="none",
        text = element_text(size = 8, family = "Arial"),
        panel.grid.major = element_blank(),
        panel.grid.minor = element_blank(),
        axis.title.x = element_blank(),
        axis.text.x = element_text(size = 6, color = "black", angle = 30, hjust = 0.9, vjust = 0.9),
        axis.text.y = element_text(size = 6, color = "black")
    )

ggsave(
    filename = "discover_claims_eval_stack_bar.png",
    plot = p1,
    device = "png",
    path = plot_dir,
    width = 2.0,
    height = 2.2,
    dpi = 600,
)


# Claim pie plot
p_list <- list()
for(m in names(methods_test)){
    pie_df <- alg_total_long_df[which(alg_total_long_df$method == m),]
    pie_df <- pie_df[order(pie_df$type,decreasing = TRUE), ] # order by type factor levels, this is for correct percentage label

    pct_fun <- label_percent(accuracy = 0.01, scale = 100/sum(pie_df$count))
    label_df <- pie_df[which(pie_df$count > 0),] # df for percentage display
    label_df$pct <- sapply(label_df$count, pct_fun)
    label_df$pct_value <- as.numeric(gsub("%$", "", label_df$pct))
    label_df$cum_count <- cumsum(label_df$count)
    
    label_df_small <- label_df[which(label_df$pct_value < 5),]
    label_df_big <- label_df[which(label_df$pct_value >= 5 ),]

    p_list[[m]] <- ggplot(pie_df, aes(x="", y=count, fill=type)) +
        geom_bar(width = 1, stat = "identity") +
        scale_fill_manual(values = claim_type_colors) +
        coord_polar("y", start=0) +
        geom_text(data = label_df_big, mapping = aes(y = cum_count - count / 2, label = pct), size=1.5) +
        geom_text_repel( data = label_df_small, aes(y = cum_count - count / 2, label = pct), nudge_x = 1, direction = "y", segment.size = 0.2, size = 1.5) +
        theme_bw()+
        theme(
            legend.position="none",
            text = element_text(size = 6, family = "Arial"),
            plot.title = element_text(hjust = 0.5),
            plot.margin = unit(c(0,0,0,0), "in"),
            axis.title.x = element_blank(),
            axis.title.y = element_blank(),
            axis.text.x = element_blank(),
            axis.text.y = element_blank(),
            panel.border = element_blank(),
            panel.grid=element_blank(),
            axis.ticks = element_blank(),
        )
}

for(m in names(methods_test)){
    ggsave(
        filename = paste0("discover_claims_pie_", m, ".png"),
        plot = p_list[[m]],
        device = "png",
        path = plot_dir,
        width = 1,
        height = 1,
        dpi = 600,
    )
}



# Plot reference stacked bar plot
ref_type_colors = c("real paper&url" = "#8dd3c7", "fake url" = "#fdb462", "fake paper" = "#fb8072")
ref_total_long_df$type <- factor(ref_total_long_df$type, levels = rev(c("real paper&url", "fake url", "fake paper")))
ref_total_long_df$method <- factor(ref_total_long_df$method, levels = c(names(methods_test)))

p3 <- ggplot(ref_total_long_df, aes(x = method, y = count, fill = type)) +
    geom_bar(stat = "identity", width = 0.6) +
    scale_x_discrete(labels = methods_test) +
    scale_fill_manual(values = ref_type_colors) +
    theme_bw() +
    labs(
        y = "Number of references",
        fill = "claim type"
    ) +
    theme(
        aspect.ratio = 0.6,
        legend.position="none",
        text = element_text(size = 8, family = "Arial"),
        plot.margin = margin(t = 5.5, r = 5.5, b = 5.5, l = 10, unit = "pt"),
        panel.grid.major = element_blank(),
        panel.grid.minor = element_blank(),
        axis.title.x = element_blank(),
        axis.text.x = element_text(size = 6, color = "black", angle = 30, hjust = 0.9, vjust = 0.9),
        axis.text.y = element_text(size = 6, color = "black")
    )

ggsave(
    filename = "discover_reference_stack_bar.png",
    plot = p3,
    device = "png",
    path = plot_dir,
    width = 2.0,
    height = 2.2,
    dpi = 600,
)

# Reference pie plot
p_list2 <- list()
for(m in names(methods_test)){
    pie_df <- ref_total_long_df[which(ref_total_long_df$method == m),]
    pie_df <- pie_df[order(pie_df$type,decreasing = TRUE), ] # order by type factor levels, this is for correct percentage label

    pct_fun <- label_percent(accuracy = 0.01, scale = 100/sum(pie_df$count))
    label_df <- pie_df[which(pie_df$count > 0),] # df for percentage display
    label_df$pct <- sapply(label_df$count, pct_fun)
    label_df$pct_value <- as.numeric(gsub("%$", "", label_df$pct))
    label_df$cum_count <- cumsum(label_df$count)
    
    label_df_small <- label_df[which(label_df$pct_value < 7),]
    label_df_big <- label_df[which(label_df$pct_value >= 7),]

    p_list2[[m]] <- ggplot(pie_df, aes(x="", y=count, fill=type)) +
        geom_bar(width = 1, stat = "identity") +
        scale_fill_manual(values = ref_type_colors) +
        coord_polar("y", start=0) +
        geom_text(data = label_df_big, mapping = aes(y = cum_count - count / 2, label = pct), size=2) +
        geom_text_repel(data = label_df_small, aes(y = cum_count - count / 2, label = pct), nudge_x = 1, direction = "y", segment.size = 0.2, size = 2) +
        # ggtitle(methods_test[m]) +
        theme_bw()+
        theme(
            legend.position="none",
            text = element_text(size = 6, family = "Arial"),
            plot.title = element_text(hjust = 0.5),
            plot.margin = unit(c(0,0,0,0), "in"),
            axis.title.x = element_blank(),
            axis.title.y = element_blank(),
            axis.text.x = element_blank(),
            axis.text.y = element_blank(),
            panel.border = element_blank(),
            panel.grid=element_blank(),
            axis.ticks = element_blank(),
        )
}

for(m in names(methods_test)){
    ggsave(
        filename = paste0("discover_reference_pie_", m, ".png"),
        plot = p_list2[[m]],
        device = "png",
        path = plot_dir,
        width = 1,
        height = 1,
        dpi = 600,
    )
}
