"""Small bits of state kept in the work dir between runs."""
from __future__ import annotations

import datetime as dt
import json

from .config import Config


def predicted_until(cfg: Config) -> dt.datetime | None:
    """End of the last `predict` range: everything before it has been offered for review."""
    p = cfg.work_dir / "last_predict_until.txt"
    if not p.exists():
        return None
    try:
        return dt.datetime.fromisoformat(p.read_text().strip())
    except ValueError:
        return None


def set_predicted_until(cfg: Config, when: dt.datetime) -> None:
    (cfg.work_dir / "last_predict_until.txt").write_text(when.strftime("%Y-%m-%dT%H:%M:%S"))


def _meta_path(cfg: Config):
    return cfg.work_dir / "predictions_meta.json"


def model_stamp(cfg: Config) -> float:
    return cfg.model_path.stat().st_mtime if cfg.model_path.exists() else 0.0


def save_prediction_meta(cfg: Config, since, until, n: int) -> None:
    _meta_path(cfg).write_text(json.dumps({
        "created": dt.datetime.now().isoformat(timespec="seconds"),
        "since": since.isoformat() if since else None,
        "until": until.isoformat() if until else None,
        "photos": n, "model": model_stamp(cfg), "applied": False}))


def load_prediction_meta(cfg: Config) -> dict | None:
    p = _meta_path(cfg)
    return json.loads(p.read_text()) if p.exists() else None


def mark_applied(cfg: Config) -> None:
    m = load_prediction_meta(cfg) or {}
    m["applied"] = True
    _meta_path(cfg).write_text(json.dumps(m))
