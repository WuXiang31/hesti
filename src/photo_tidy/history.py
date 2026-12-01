"""Remember photos you marked as junk, so the model keeps learning from them after you
delete them (Recently Deleted is emptied after 30 days)."""
from __future__ import annotations

import datetime as dt
import json
import sqlite3

from .config import Config


def _open(cfg: Config):
    con = sqlite3.connect(cfg.work_dir / "history.sqlite")
    con.execute("create table if not exists junk(uuid text primary key, rec text)")
    return con


def remember_junk(cfg: Config, records: list[dict]) -> None:
    con = _open(cfg)
    rows = []
    for r in records:
        d = dict(r, date=r["date"].isoformat(), img=None)
        rows.append((r["uuid"], json.dumps(d, ensure_ascii=False)))
    con.executemany("insert or replace into junk values (?, ?)", rows)
    con.commit()
    con.close()


def recall_junk(cfg: Config) -> list[dict]:
    con = _open(cfg)
    out = []
    for (rec,) in con.execute("select rec from junk"):
        r = json.loads(rec)
        r["date"] = dt.datetime.fromisoformat(r["date"])
        r["in_delete_album"] = True
        out.append(r)
    con.close()
    return out
