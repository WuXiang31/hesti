"""Human-readable explanations, text reports and HTML contact sheets."""
from __future__ import annotations

import html
from pathlib import Path

import numpy as np

from .config import KEEP_RULES
from .features import ZS_PROMPTS


def explain(row, ref) -> str:
    why = []
    if row.get("screenshot"):
        why.append("screenshot")
    if row["brightness"] < 0.08 or row["dark_frac"] > 0.85:
        why.append("nearly black")
    if row["lap_center"] < ref["lap_lo"]:
        why.append("blurry")
    if row["dup_size"] > 1 and row["dup_not_best"]:
        why.append(f"duplicate {int(row['dup_rank'])}/{int(row['dup_size'])} (not the best)")
    zs = [row[f"zs_{k}"] for k in range(len(ZS_PROMPTS))]
    j = int(np.argmax(zs))
    if zs[j] > 0.3:
        why.append(f"looks like: {ZS_PROMPTS[j][1]}")
    return ", ".join(why)


def leak_warning(res) -> list[str]:
    if res.ap[res.kind] < 0.98:
        return []
    return ["",
            "⚠️  Accuracy this high is suspicious. Usually something other than the photo itself",
            "    gives the answer away (e.g. metadata that differs for deleted photos).",
            "    Check train_errors.html and please open an issue before trusting this model."]


def train_brief(res, cfg) -> str:
    review_n = res.at_low["selected"] - res.at_sure["selected"]
    auto = (f"auto-add catches {res.at_sure['recall']:.0%} of junk at {res.at_sure['precision']:.0%} precision"
            if res.at_sure["selected"] else "nothing confident enough to auto-add")
    lines = [f"  {res.n} photos, {res.n_pos} junk · avg precision {res.ap[res.kind]:.2f} · {auto} · "
             f"review share {review_n / max(1, res.n):.0%}", *leak_warning(res)]
    return "\n".join(lines)


def train_summary(res, cfg) -> str:
    review_n = res.at_low["selected"] - res.at_sure["selected"]
    lines = [
        "=" * 64,
        f"Model: {res.kind}   average precision={res.ap[res.kind]:.3f}   ROC-AUC={res.roc_auc:.3f}",
        f"  (lr={res.ap['lr']:.3f}, gb={res.ap['gb']:.3f}, ens={res.ap['ens']:.3f})",
        f"Examples: {res.n} photos, {res.n_pos} marked as junk "
        f"({res.n_missing} skipped: no local preview)",
        "",
        f"Auto-add to '{cfg.delete_album}'  (threshold {res.sure:.3f})",
        *([f"  {res.at_sure['precision']:.0%} of these are photos you'd delete (target ≥ {cfg.precision:.0%})",
           f"  catches {res.at_sure['recall']:.0%} of all your junk automatically"]
          if res.at_sure["selected"] else
          [f"  nothing reaches the {cfg.precision:.0%} precision target yet — everything goes to review.",
           "  Try `--precision 0.85`, or clean up labels (see train_errors.html) and retrain."]),
        f"Add to '{cfg.review_album}' for you to check  (threshold {res.low:.3f}–{res.sure:.3f})",
        f"  {review_n} photos ({review_n / max(1, res.n):.1%}); together these catch "
        f"{res.at_low['recall']:.0%} of your junk",
        f"  the remaining {1 - res.at_low['recall']:.0%} of junk is left alone (kept, never harmed)",
        *leak_warning(res),
        "",
        "Keep rules (photos hit / of which you had marked junk):",
    ]
    for col, (hit, pos) in res.rule_hits.items():
        on = "on " if col in cfg.keep_rules else "off"
        warn = "  ← conflicts with your past choices; consider turning off" \
            if col in cfg.keep_rules and pos >= 5 and pos > 0.2 * hit else ""
        lines.append(f"  [{on}] {col:<15} {KEEP_RULES[col]}: {hit} / {pos}{warn}")
    lines += ["", "Per month (photos / junk). A month with 0 junk may not have been reviewed —",
              "exclude it with --train-from/--train-until:"]
    lines.append("  month     photos  junk  junk%   avg-precision")
    lines += [f"  {m}  {n:6d}  {k:4d}  {k / max(1, n):4.0%}   "
              f"{'  –  ' if ap != ap else f'{ap:.2f}'}" for m, n, k, ap, _ in res.monthly]
    lines.append("  (a month with much lower avg-precision is where your choices are hardest to predict)")
    lines.append("=" * 64)
    return "\n".join(lines)


CSS = """
:root{--bg:#fafafa;--card:#fff;--fg:#222;--mute:#666}
@media (prefers-color-scheme:dark){:root{--bg:#161616;--card:#232323;--fg:#eee;--mute:#aaa}}
body{font-family:-apple-system,system-ui,sans-serif;margin:16px;background:var(--bg);color:var(--fg)}
h2{margin-top:28px}.g{display:grid;grid-template-columns:repeat(auto-fill,minmax(170px,1fr));gap:10px}
.c{background:var(--card);border-radius:8px;padding:6px;font-size:12px;box-shadow:0 1px 2px #0003}
.c img{width:100%;height:150px;object-fit:cover;border-radius:4px;background:#8884}
.p{font-weight:600}.w{color:var(--mute)}
"""


def write_html(path: Path, title: str, sections):
    """sections: list of (heading, list-of-dicts with img/prob/date/filename/why)."""
    out = [f"<!doctype html><meta charset=utf-8><meta name=viewport content='width=device-width'>"
           f"<title>{html.escape(title)}</title><style>{CSS}</style><h1>{html.escape(title)}</h1>"]
    for name, items in sections:
        out.append(f"<h2>{html.escape(name)} ({len(items)})</h2><div class=g>")
        for it in items:
            img = it.get("img")
            src = Path(img).as_uri() if isinstance(img, str) and img else ""
            out.append(
                f"<div class=c><img loading=lazy src='{html.escape(src)}'>"
                f"<div class=p>{it['prob']:.2f} · {html.escape(str(it['date'])[:16])}</div>"
                f"<div>{html.escape(str(it.get('filename', '')))}</div>"
                f"<div class=w>{html.escape(str(it.get('why', '') or ''))}</div></div>")
        out.append("</div>")
    Path(path).write_text("\n".join(out), encoding="utf-8")
