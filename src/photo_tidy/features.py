"""Image features (CLIP embedding, sharpness, exposure, perceptual hash), a SQLite cache,
and the feature table used by the model (adds temporal and near-duplicate context)."""
from __future__ import annotations

import json
import math
import sqlite3
from typing import Callable

import numpy as np

from .config import Config
from .library import SCORE_FIELDS

CLIP_ARCH, CLIP_WEIGHTS = "ViT-B-32", "laion2b_s34b_b79k"

# Zero-shot prompts: extra features, and used to explain decisions in reports.
ZS_PROMPTS = [
    ("a blurry photo taken by accident", "accidental blur"),
    ("a photo of the floor", "floor"),
    ("a photo of someone's feet or shoes", "feet/shoes"),
    ("a dark photo taken inside a pocket or bag", "pocket/bag"),
    ("a finger covering the camera lens", "finger on lens"),
    ("a photo of a ceiling or a lamp", "ceiling/lamp"),
    ("a completely black photo", "black frame"),
    ("a motion blurred photo", "motion blur"),
    ("an anime illustration", "anime art"),
    ("a phone wallpaper", "wallpaper"),
    ("a receipt or invoice", "receipt"),
    ("an identity document or ID card", "ID document"),
    ("a workout or fitness chart", "workout chart"),
    ("handwritten or printed notes", "notes"),
    ("a job advertisement", "job ad"),
    ("a screenshot of a chat conversation", "chat screenshot"),
    ("a screenshot of a web page or app", "app/web screenshot"),
    ("a photo of a document", "document"),
    ("a photo of people", "people"),
    ("a landscape or travel photo", "landscape"),
    ("a photo of food", "food"),
    ("a photo of a movie or TV screen", "movie/TV screen"),
    ("a still frame from a film", "film still"),
]
PROMPTS = [p for p, _ in ZS_PROMPTS]

PIX_FIELDS = ["lap", "lap_center", "tenengrad", "brightness", "contrast", "dark_frac",
              "bright_frac", "saturation", "edge_density"]


class Clip:
    """OpenCLIP wrapper; uses Apple GPU (MPS) when available."""

    def __init__(self):
        import open_clip
        import torch

        self.torch = torch
        self.dev = "mps" if torch.backends.mps.is_available() else "cpu"
        self.model, _, self.pre = open_clip.create_model_and_transforms(
            CLIP_ARCH, pretrained=CLIP_WEIGHTS, device=self.dev)
        self.model.eval()
        self.tok = open_clip.get_tokenizer(CLIP_ARCH)

    def images(self, ims) -> np.ndarray:
        with self.torch.no_grad():
            x = self.torch.stack([self.pre(i) for i in ims]).to(self.dev)
            e = self.model.encode_image(x)
            e = e / e.norm(dim=-1, keepdim=True)
        return e.float().cpu().numpy()

    def texts(self, texts) -> np.ndarray:
        with self.torch.no_grad():
            e = self.model.encode_text(self.tok(texts).to(self.dev))
            e = e / e.norm(dim=-1, keepdim=True)
        return e.float().cpu().numpy()


# Swappable for tests or alternative embedding backends.
CLIP_FACTORY: Callable[[], Clip] = Clip


def load_image(path):
    from PIL import Image, ImageOps
    try:
        import pillow_heif
        pillow_heif.register_heif_opener()
    except Exception:
        pass
    im = Image.open(path)
    im = ImageOps.exif_transpose(im).convert("RGB")
    im.thumbnail((512, 512))
    return im


def pixel_stats(im) -> dict:
    import cv2
    a = np.asarray(im)
    gray = cv2.cvtColor(a, cv2.COLOR_RGB2GRAY)
    h, w = gray.shape
    c = gray[h // 4: 3 * h // 4, w // 4: 3 * w // 4]
    gx = cv2.Sobel(gray, cv2.CV_64F, 1, 0)
    gy = cv2.Sobel(gray, cv2.CV_64F, 0, 1)
    edges = cv2.Canny(gray, 100, 200)
    hsv = cv2.cvtColor(a, cv2.COLOR_RGB2HSV)
    return {
        "lap": math.log1p(cv2.Laplacian(gray, cv2.CV_64F).var()),
        "lap_center": math.log1p(cv2.Laplacian(c, cv2.CV_64F).var()),
        "tenengrad": math.log1p(float(np.mean(gx ** 2 + gy ** 2))),
        "brightness": float(gray.mean() / 255),
        "contrast": float(gray.std() / 255),
        "dark_frac": float((gray < 25).mean()),
        "bright_frac": float((gray > 235).mean()),
        "saturation": float(hsv[..., 1].mean() / 255),
        "edge_density": float((edges > 0).mean()),
    }


# ----------------------------------------------------------------------------- cache
def open_db(cfg: Config):
    con = sqlite3.connect(cfg.db_path)
    con.execute("""create table if not exists feats(
        uuid text primary key, ok int, pix text, phash text, emb blob)""")
    return con


def ensure_text_emb(cfg: Config, clip=None):
    if cfg.text_emb_path.exists():
        z = np.load(cfg.text_emb_path, allow_pickle=True)
        if list(z["prompts"]) == PROMPTS:
            return
    clip = clip or CLIP_FACTORY()
    np.savez(cfg.text_emb_path, prompts=np.array(PROMPTS, dtype=object), emb=clip.texts(PROMPTS))


def extract(cfg: Config, records: list[dict], batch_size: int = 32, progress=print):
    """Compute and cache image features for records not yet in the cache."""
    import imagehash

    con = open_db(cfg)
    have = {r[0] for r in con.execute("select uuid from feats")}
    todo = [r for r in records if r["uuid"] not in have and r["img"]]
    if not todo:
        con.close()
        ensure_text_emb(cfg)
        return
    progress(f"Extracting image features: {len(todo)} new ({len(have)} cached)")
    clip = CLIP_FACTORY()
    ensure_text_emb(cfg, clip)
    batch = []

    def flush():
        if not batch:
            return
        embs = clip.images([b[1] for b in batch])
        con.executemany("insert or replace into feats values (?,?,?,?,?)",
                        [(u, 1, json.dumps(s), ph, e.astype(np.float16).tobytes())
                         for (u, _, s, ph), e in zip(batch, embs)])
        con.commit()
        batch.clear()

    for i, r in enumerate(todo, 1):
        try:
            im = load_image(r["img"])
            batch.append((r["uuid"], im, pixel_stats(im), str(imagehash.phash(im))))
        except Exception as e:  # unreadable / unsupported file
            con.execute("insert or replace into feats values (?,?,?,?,?)",
                        (r["uuid"], 0, json.dumps({"error": str(e)[:200]}), None, None))
        if len(batch) >= batch_size:
            flush()
        if i % 500 == 0:
            progress(f"  {i}/{len(todo)}")
    flush()
    con.close()


def load_feats(cfg: Config, uuids) -> dict:
    con = open_db(cfg)
    out = {}
    q = "select uuid, ok, pix, phash, emb from feats where uuid in (%s)"
    uu = list(uuids)
    for i in range(0, len(uu), 900):
        chunk = uu[i:i + 900]
        for u, ok, pix, ph, emb in con.execute(q % ",".join("?" * len(chunk)), chunk):
            if ok:
                out[u] = (json.loads(pix), ph, np.frombuffer(emb, dtype=np.float16).astype(np.float32))
    con.close()
    return out


# ----------------------------------------------------------------------------- feature table
def build_table(cfg: Config, records: list[dict]):
    """Join metadata with cached image features and add temporal / near-duplicate context.

    Returns (df, E, missing): df sorted by date, E the matching CLIP embeddings,
    missing the records with no usable image features."""
    import imagehash
    import pandas as pd

    feats = load_feats(cfg, [r["uuid"] for r in records])
    rows = [r for r in records if r["uuid"] in feats]
    missing = [r for r in records if r["uuid"] not in feats]
    if not rows:
        return pd.DataFrame(), np.zeros((0, 0)), missing
    df = pd.DataFrame(rows).sort_values("date").reset_index(drop=True)
    E = np.stack([feats[u][2] for u in df.uuid])
    pix = pd.DataFrame([feats[u][0] for u in df.uuid])
    for c in PIX_FIELDS:
        df[c] = pix[c].values
    hashes = [imagehash.hex_to_hash(feats[u][1]) for u in df.uuid]

    # zero-shot probabilities over the prompt set
    z = np.load(cfg.text_emb_path, allow_pickle=True)
    logits = 100.0 * E @ z["emb"].T
    logits -= logits.max(1, keepdims=True)
    P = np.exp(logits)
    P /= P.sum(1, keepdims=True)
    for j in range(P.shape[1]):
        df[f"zs_{j}"] = P[:, j]

    # temporal context
    t = df.date.values.astype("datetime64[s]").astype(np.int64)
    n = len(df)
    gap_prev, gap_next = np.full(n, 1e6), np.full(n, 1e6)
    gap_prev[1:] = np.diff(t)
    gap_next[:-1] = np.diff(t)
    ham_prev, ham_next = np.full(n, 64.0), np.full(n, 64.0)
    sim_prev, sim_next = np.zeros(n), np.zeros(n)
    for i in range(1, n):
        h = float(hashes[i] - hashes[i - 1])
        s = float(E[i] @ E[i - 1])
        ham_prev[i], ham_next[i - 1] = h, h
        sim_prev[i], sim_next[i - 1] = s, s
    df["log_gap_prev"] = np.log1p(np.clip(gap_prev, 0, 1e6))
    df["log_gap_next"] = np.log1p(np.clip(gap_next, 0, 1e6))
    df["min_gap"] = np.minimum(df.log_gap_prev, df.log_gap_next)
    df["ham_prev"], df["ham_next"] = ham_prev, ham_next
    df["sim_prev"], df["sim_next"] = sim_prev, sim_next
    df["max_sim"] = np.maximum(sim_prev, sim_next)
    df["density_10m"] = np.searchsorted(t, t + 600, "right") - np.searchsorted(t, t - 600, "left") - 1

    # near-duplicate groups: consecutive shots close in time and visually near-identical
    link = (gap_prev <= 180) & ((ham_prev <= 12) | (sim_prev >= 0.93))
    df["dup_gid"] = np.cumsum(~link)
    s_overall = df["s_overall"].fillna(0).values if "s_overall" in df else np.zeros(n)
    df["quality"] = s_overall + 0.15 * df.lap_center.values + 0.05 * df.lap.values
    df["dup_size"] = df.groupby("dup_gid").uuid.transform("count")
    df["dup_rank"] = df.groupby("dup_gid").quality.rank(ascending=False, method="first")
    df["dup_not_best"] = (df.dup_rank > 1).astype(float)
    df["dup_quality_gap"] = df.groupby("dup_gid").quality.transform("max") - df.quality

    w = df.width.replace(0, np.nan)
    h = df.height.replace(0, np.nan)
    df["aspect"] = (np.maximum(w, h) / np.minimum(w, h)).fillna(1.0)
    df["log_mpix"] = np.log1p((w * h / 1e6).fillna(0))
    hour = df.date.dt.hour + df.date.dt.minute / 60
    df["hour_sin"], df["hour_cos"] = np.sin(2 * np.pi * hour / 24), np.cos(2 * np.pi * hour / 24)
    fn = df.filename.str.lower()
    df["fn_img"] = fn.str.startswith("img_")
    df["fn_png"] = fn.str.endswith(".png")
    df["fn_wechat"] = fn.str.contains("mmexport|wx_camera|微信")
    df["fn_other"] = ~(df.fn_img | df.fn_wechat | df.screenshot)
    return df, E, missing


BOOL_COLS = ["screenshot", "screen_recording", "burst", "burst_selected", "burst_key", "favorite",
             "edited", "has_title", "has_desc", "in_other_album", "named_person", "from_camera",
             "saved_image", "selfie", "portrait", "live_photo", "hidden", "shared", "has_location",
             "fn_img", "fn_png", "fn_wechat", "fn_other"]
NUM_COLS = (["n_faces", "aspect", "log_mpix", "hour_sin", "hour_cos"] + PIX_FIELDS +
            ["log_gap_prev", "log_gap_next", "min_gap", "ham_prev", "ham_next", "sim_prev",
             "sim_next", "max_sim", "density_10m", "dup_size", "dup_rank", "dup_not_best",
             "dup_quality_gap"])


def design(df, E, label_vocab):
    """Return (X_tabular, X_tabular_plus_embedding)."""
    score_cols = [f"s_{f}" for f in SCORE_FIELDS]
    for c in score_cols:
        if c not in df:
            df[c] = 0.0
    zs_cols = [f"zs_{j}" for j in range(len(PROMPTS))]
    scores = df[score_cols].fillna(0).values
    has_score = (np.abs(scores).sum(1) > 0).astype(float)[:, None]
    L = (np.array([[lab in labs for lab in label_vocab] for labs in df.labels], dtype=float)
         if label_vocab else np.zeros((len(df), 0)))
    tab = np.hstack([df[BOOL_COLS].astype(float).values, df[NUM_COLS].astype(float).values,
                     scores, has_score, df[zs_cols].values, L])
    return tab, np.hstack([tab, E])
