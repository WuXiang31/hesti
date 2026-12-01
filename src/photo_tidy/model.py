"""Train a personal junk-photo classifier from existing albums, and score new photos."""
from __future__ import annotations

import datetime as dt
import math
from dataclasses import dataclass, field

import numpy as np

from .config import KEEP_RULES, Config
from .features import PROMPTS, build_table, design, extract
from .library import load_library

PAD = dt.timedelta(hours=6)  # extra context around a date range for temporal features


def make_models():
    from sklearn.ensemble import HistGradientBoostingClassifier
    from sklearn.linear_model import LogisticRegression
    from sklearn.pipeline import make_pipeline
    from sklearn.preprocessing import StandardScaler

    lr = make_pipeline(StandardScaler(),
                       LogisticRegression(C=0.05, class_weight="balanced", max_iter=5000))
    gb = HistGradientBoostingClassifier(max_iter=300, learning_rate=0.05, max_leaf_nodes=15,
                                        l2_regularization=1.0, class_weight="balanced",
                                        random_state=0)
    return lr, gb


def oof_predict(Xtab, Xall, y, groups, k=5):
    """Out-of-fold probabilities, grouped by day so bursts can't leak across folds."""
    from sklearn.model_selection import GroupKFold

    k = max(2, min(k, len(set(groups))))
    p_lr, p_gb = np.zeros(len(y)), np.zeros(len(y))
    for tr, te in GroupKFold(n_splits=k).split(Xall, y, groups):
        if len(set(y[tr])) < 2:
            continue
        lr, gb = make_models()
        lr.fit(Xall[tr], y[tr])
        gb.fit(Xtab[tr], y[tr])
        p_lr[te] = lr.predict_proba(Xall[te])[:, 1]
        p_gb[te] = gb.predict_proba(Xtab[te])[:, 1]
    return p_lr, p_gb


def pick_thresholds(y, p, target_precision, review_recall):
    """(sure, low): p >= sure -> delete album, low <= p < sure -> review album."""
    from sklearn.metrics import precision_recall_curve

    prec, rec, thr = precision_recall_curve(y, p)
    prec, rec = prec[:-1], rec[:-1]

    # Put each threshold halfway into the gap below the chosen score: identical
    # out-of-fold result, but a safety margin for new photos whose scores drift.
    def mid(i):
        return float((thr[i] + thr[i - 1]) / 2) if i > 0 else float(thr[i])

    ok = np.where(prec >= target_precision)[0]
    sure = mid(ok[0]) if len(ok) else 1.01
    ok2 = np.where(rec >= review_recall)[0]
    low = mid(ok2[-1]) if len(ok2) else 0.0
    return sure, min(low, sure)


def at_threshold(y, p, t):
    sel = p >= t
    tp = int((sel & (y == 1)).sum())
    return {"selected": int(sel.sum()), "precision": tp / max(1, int(sel.sum())),
            "recall": tp / max(1, int((y == 1).sum()))}


def keep_mask(df, rules):
    m = np.zeros(len(df), bool)
    for col in rules:
        m |= df[col].astype(bool).values
    return m


def reviewed_window(pos_dates, coverage=0.9):
    """Guess the period you actually reviewed: the shortest date span that contains
    `coverage` of your junk photos. A few stray photos added to the delete album from
    other periods would otherwise stretch the range over months you never sorted, and
    every photo in those months would wrongly count as "keep"."""
    d = sorted(pos_dates)
    k = max(1, math.ceil(coverage * len(d)))
    i = min(range(len(d) - k + 1), key=lambda j: d[j + k - 1] - d[j])
    day = dict(hour=0, minute=0, second=0, microsecond=0)
    return d[i].replace(**day), (d[i + k - 1] + dt.timedelta(days=1)).replace(**day)


@dataclass
class TrainResult:
    start: dt.datetime
    end: dt.datetime
    n: int
    n_pos: int
    n_missing: int
    kind: str
    ap: dict
    roc_auc: float
    sure: float
    low: float
    at_sure: dict
    at_low: dict
    rule_hits: dict  # rule -> (photos hit, of which you had marked junk)
    monthly: list    # (YYYY-MM, photos, junk, avg precision, auto-add precision)
    errors_fp: object = None  # DataFrame: model says junk, you kept
    errors_fn: object = None  # DataFrame: you marked junk, model says keep
    extra: dict = field(default_factory=dict)


def train(cfg: Config, train_from=None, train_until=None, progress=print) -> TrainResult:
    import joblib
    from sklearn.metrics import average_precision_score, roc_auc_score

    progress("Reading Photos library…")
    from .history import recall_junk, remember_junk

    all_recs = load_library(cfg, include_trash=True)
    remember_junk(cfg, [r for r in all_recs if r["in_delete_album"]])
    known = {r["uuid"] for r in all_recs}
    gone = [r for r in recall_junk(cfg) if r["uuid"] not in known]
    if gone:
        progress(f"Also learning from {len(gone)} junk photos you've already deleted for good.")
        all_recs = sorted(all_recs + gone, key=lambda r: r["date"])
    n_trash = sum(1 for r in all_recs if r.get("trashed"))
    if n_trash:
        progress(f"Counting {n_trash} photos in Recently Deleted as junk.")
    pos_dates = [r["date"] for r in all_recs if r["in_delete_album"]]
    if not pos_dates:
        raise SystemExit(f"No photos found in albums starting with '{cfg.delete_prefix}'. "
                         "Sort some junk into that album first so there is something to learn from.")
    from .state import predicted_until

    day = dict(hour=0, minute=0, second=0, microsecond=0)
    if train_from is None and cfg.train_from:
        train_from = dt.datetime.fromisoformat(cfg.train_from)
    reviewed_to = predicted_until(cfg)
    if reviewed_to:
        # You've been using predict/run: everything up to the last predict has been offered to
        # you for review (photos still in the review album are left out below).
        start = train_from or min(pos_dates).replace(**day)
        end = train_until or reviewed_to
    else:
        # First time: guess the period you sorted by hand from where your junk is concentrated.
        auto_start, auto_end = reviewed_window(pos_dates)
        start = train_from or auto_start
        end = train_until or auto_end
    outside = sum(1 for d in pos_dates if not (start <= d < end))
    if outside:
        progress(f"Note: {outside} of {len(pos_dates)} junk photos fall outside the training range "
                 "and are ignored (use --train-from/--train-until to change the range).")
    recs = [r for r in all_recs if start - PAD <= r["date"] < end + PAD]
    progress(f"Training range: {start:%Y-%m-%d} → {end:%Y-%m-%d}")
    extract(cfg, recs, progress=progress)

    df, E, missing = build_table(cfg, recs)
    sel = ((df.date >= start) & (df.date < end) & ~df.in_review_album).to_numpy(dtype=bool, copy=True)
    df, E = df[sel].reset_index(drop=True), E[sel]
    y = df.in_delete_album.astype(int).values
    if y.sum() < 20 or (1 - y).sum() < 20:
        raise SystemExit(f"Too few examples ({y.sum()} junk / {(1 - y).sum()} kept); need ≥20 of each.")

    # Apple's scene labels are not used: Photos drops them for photos in Recently Deleted,
    # so "no labels" would leak "this was deleted" into training. CLIP covers the semantics.
    vocab = []
    Xtab, Xall = design(df, E, vocab)
    groups = df.date.dt.strftime("%Y-%m-%d").values
    progress("Cross-validating…")
    p_lr, p_gb = oof_predict(Xtab, Xall, y, groups)
    cands = {"lr": p_lr, "gb": p_gb, "ens": (p_lr + p_gb) / 2}
    aps = {k: float(average_precision_score(y, v)) for k, v in cands.items()}
    kind = max(aps, key=aps.get)
    p = cands[kind]

    hard = keep_mask(df, cfg.keep_rules)
    p_eff = np.where(hard, 0.0, p)
    sure, low = pick_thresholds(y, p_eff, cfg.precision, cfg.review_recall)

    lr, gb = make_models()
    if kind in ("lr", "ens"):
        lr.fit(Xall, y)
    if kind in ("gb", "ens"):
        gb.fit(Xtab, y)
    ref = {"lap_lo": float(df.lap_center[y == 0].quantile(0.05))}
    joblib.dump({"kind": kind, "lr": lr if kind != "gb" else None, "gb": gb if kind != "lr" else None,
                 "vocab": vocab, "sure": sure, "low": low, "ref": ref, "n_prompts": len(PROMPTS),
                 "trained": f"{start:%Y-%m-%d}→{end:%Y-%m-%d}"}, cfg.model_path)

    rule_hits = {}
    for col in KEEP_RULES:
        m = df[col].astype(bool).values
        rule_hits[col] = (int(m.sum()), int((m & (y == 1)).sum()))
    months = df.date.dt.strftime("%Y-%m").values
    monthly = []
    for m in sorted(set(months)):
        mm = months == m
        ym, pm = y[mm], p_eff[mm]
        ap_m = float(average_precision_score(ym, pm)) if 0 < ym.sum() < len(ym) else float("nan")
        st = at_threshold(ym, pm, sure)
        monthly.append((m, int(mm.sum()), int(ym.sum()), ap_m, st["precision"] if st["selected"] else float("nan")))
    df["prob"] = p_eff
    from .report import explain
    df["why"] = [explain(r, ref) for _, r in df.iterrows()]
    return TrainResult(
        start=start, end=end, n=len(y), n_pos=int(y.sum()), n_missing=len(missing), kind=kind,
        ap=aps, roc_auc=float(roc_auc_score(y, p)), sure=sure, low=low,
        at_sure=at_threshold(y, p_eff, sure), at_low=at_threshold(y, p_eff, low),
        rule_hits=rule_hits,
        monthly=monthly,
        errors_fp=df[y == 0].nlargest(120, "prob"), errors_fn=df[y == 1].nsmallest(120, "prob"))


def load_model(cfg: Config):
    import joblib
    if not cfg.model_path.exists():
        raise SystemExit("No model yet — run `photo-tidy train` first.")
    M = joblib.load(cfg.model_path)
    if M.get("n_prompts") != len(PROMPTS):
        raise SystemExit("Model was trained with a different feature set — run `photo-tidy train` again.")
    return M


def score(df, E, M):
    Xtab, Xall = design(df, E, M["vocab"])
    if M["kind"] == "lr":
        return M["lr"].predict_proba(Xall)[:, 1]
    if M["kind"] == "gb":
        return M["gb"].predict_proba(Xtab)[:, 1]
    return (M["lr"].predict_proba(Xall)[:, 1] + M["gb"].predict_proba(Xtab)[:, 1]) / 2


def predict(cfg: Config, since: dt.datetime, until: dt.datetime | None = None,
            sure_override: float | None = None, progress=print):
    """Score photos in [since, until). Returns (df, n_missing).

    df.bucket is one of: delete, review, keep, already (already in a delete album)."""
    from .report import explain

    M = load_model(cfg)
    progress("Reading Photos library…")
    recs = load_library(cfg, since - PAD, until + PAD if until else None)
    extract(cfg, recs, progress=progress)
    df, E, missing = build_table(cfg, recs)
    if df.empty:
        return df, len(missing)
    sel = (df.date >= since).to_numpy(dtype=bool, copy=True)
    if until:
        sel = sel & (df.date < until).to_numpy(dtype=bool)
    df, E = df[sel].reset_index(drop=True), E[sel]
    missing = [r for r in missing if r["date"] >= since and (not until or r["date"] < until)]
    if df.empty:
        return df, len(missing)

    if "in_other_album" not in cfg.keep_rules:
        # The model learned "in another album ⇒ keep" from your history. When that rule is
        # turned off (e.g. to cull a trip album), score photos as if they weren't in one.
        df["in_other_album"] = False
    p = score(df, E, M)
    sure = M["sure"] if sure_override is None else sure_override
    low = min(M["low"], sure)
    bucket, why = [], []
    for i, r in df.iterrows():
        hits = [KEEP_RULES[c] for c in cfg.keep_rules if r[c]]
        if r.in_delete_album:
            bucket.append("already"); why.append("already in a delete album")
        elif hits:
            bucket.append("keep"); why.append("kept: " + ", ".join(hits))
        elif p[i] >= sure:
            bucket.append("delete"); why.append(explain(r, M["ref"]))
        elif p[i] >= low:
            bucket.append("review"); why.append(explain(r, M["ref"]))
        else:
            bucket.append("keep"); why.append("")
    df["prob"], df["bucket"], df["why"] = p, bucket, why

    # Safety net: never move every shot of a near-duplicate group — keep the best one.
    for _, g in df.groupby("dup_gid"):
        if len(g) > 1 and g.bucket.isin(["delete", "review", "already"]).all():
            best = g.quality.idxmax()
            if df.at[best, "bucket"] in ("delete", "review"):
                df.at[best, "bucket"] = "keep"
                df.at[best, "why"] = "best shot of its group"
    return df, len(missing)
