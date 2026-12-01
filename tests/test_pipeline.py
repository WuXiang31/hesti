"""End-to-end test with a synthetic Photos library and a fake CLIP model.

Runs anywhere (no macOS / Photos / torch needed)."""
import datetime as dt
import random

import numpy as np
import pandas as pd
import pytest
from PIL import Image, ImageFilter

from photo_tidy import cli, features, library, model
from photo_tidy.config import load_config

DELETE = "To Delete 2"


class FakeClip:
    def __init__(self):
        rng = np.random.default_rng(1)
        self.R = rng.normal(size=(32 * 32 * 3, 512)).astype(np.float32)
        self.rng = rng

    def images(self, ims):
        X = np.stack([np.asarray(i.resize((32, 32)), dtype=np.float32).ravel() / 255 for i in ims])
        E = (X - 0.5) @ self.R
        return E / np.linalg.norm(E, axis=1, keepdims=True)

    def texts(self, t):
        E = self.rng.normal(size=(len(t), 512))
        return E / np.linalg.norm(E, axis=1, keepdims=True)


def make_library(tmp_path):
    rng = np.random.default_rng(0)
    random.seed(0)

    def scene():
        a = rng.integers(0, 255, (8, 8, 3), dtype=np.uint8)
        im = Image.fromarray(a).resize((400, 300), Image.NEAREST)
        noise = rng.integers(-40, 40, (300, 400, 3))
        return Image.fromarray(np.clip(np.asarray(im, int) + noise, 0, 255).astype(np.uint8))

    recs, truth = [], {}
    state = {"t": None}

    def add(im, junk, **kw):
        u = f"u{len(recs):05d}"
        p = tmp_path / f"{u}.jpg"
        im.save(p)
        r = dict(uuid=u, date=state["t"], filename=f"IMG_{len(recs)}.JPG", img=str(p),
                 albums=[DELETE] if junk else [], in_delete_album=junk, in_review_album=False,
                 screenshot=False, screen_recording=False, burst=False, burst_selected=False,
                 burst_key=False, favorite=False, edited=False, has_title=False, has_desc=False,
                 in_other_album=False, named_person=False, n_faces=0, from_camera=True,
                 saved_image=False, selfie=False, portrait=False, live_photo=False, hidden=False,
                 shared=False, has_location=True, width=4032, height=3024,
                 labels=["floor"] if junk else ["outdoor"])
        r.update(kw)
        recs.append(r)
        truth[u] = junk

    for day in range(100):
        state["t"] = dt.datetime(2024, 1, 1, 9) + dt.timedelta(days=day)
        for _ in range(random.randint(3, 7)):
            state["t"] += dt.timedelta(minutes=random.randint(5, 90))
            x = random.random()
            if x < 0.1:
                add(scene().filter(ImageFilter.GaussianBlur(6)), True)
            elif x < 0.17:
                add(Image.fromarray((np.asarray(scene()) * 0.04).astype(np.uint8)), True)
            elif x < 0.27:  # burst: keep the sharp one, junk the rest
                base = scene()
                add(base, False)
                for _ in range(2):
                    state["t"] += dt.timedelta(seconds=2)
                    add(base.filter(ImageFilter.GaussianBlur(1.2)), True)
            elif x < 0.30:  # blurry but favorited -> must be protected
                add(scene().filter(ImageFilter.GaussianBlur(6)), False, favorite=True)
            else:
                add(scene(), False)
    # photos after the cut-off haven't been sorted yet
    cut = dt.datetime(2024, 3, 15)
    for r in recs:
        if r["date"] >= cut:
            r["in_delete_album"], r["albums"] = False, []
    return recs, truth


@pytest.fixture
def env(tmp_path, monkeypatch):
    img_dir = tmp_path / "img"
    img_dir.mkdir()
    recs, truth = make_library(img_dir)

    def fake_load(cfg, since=None, until=None, include_trash=False):
        return [dict(r) for r in recs if not r.get("gone")
                and (not since or r["date"] >= since) and (not until or r["date"] < until)]

    monkeypatch.setattr(features, "CLIP_FACTORY", FakeClip)
    monkeypatch.setattr(library, "load_library", fake_load)
    monkeypatch.setattr(model, "load_library", fake_load)
    work = tmp_path / "work"
    return recs, truth, work


def test_train_and_predict(env, capsys):
    recs, truth, work = env
    common = ["--work-dir", str(work), "--config", str(work / "none.toml"), "--delete-album", DELETE]
    cli.main(["train", *common])
    out = capsys.readouterr().out
    assert "average precision" in out
    assert (work / "model.joblib").exists() and (work / "train_errors.html").exists()

    cli.main(["predict", *common, "--since", "2024-03-15"])
    df = pd.read_csv(work / "predictions.csv")
    df["truth"] = df.uuid.map(truth)
    moved = df[df.bucket.isin(["delete", "review"])]
    # high precision on the confident bucket, and good recall overall
    delete = df[df.bucket == "delete"]
    assert len(delete) > 0 and delete.truth.mean() >= 0.9
    assert moved.truth.sum() / max(1, df.truth.sum()) >= 0.8
    # favorites are never touched
    favs = {r["uuid"] for r in recs if r["favorite"]}
    assert not favs & set(moved.uuid)
    assert (work / "report.html").exists()


def test_config_prefix_and_rules(tmp_path):
    cfg = load_config(tmp_path / "missing.toml", work_dir=tmp_path, delete_album="To Delete 2",
                      delete_prefix="To Delete")
    assert cfg.is_delete_album("To Delete") and cfg.is_delete_album("To Delete 2")
    assert not cfg.is_delete_album("Holiday")
    with pytest.raises(ValueError):
        load_config(tmp_path / "missing.toml", work_dir=tmp_path, keep_rules=["nope"])


def test_thresholds_keep_margin():
    y = np.array([0, 0, 0, 1, 1, 1])
    p = np.array([0.1, 0.2, 0.3, 0.7, 0.8, 0.9])
    sure, low = model.pick_thresholds(y, p, 0.95, 0.95)
    assert 0.3 < sure < 0.7 and low <= sure


def test_deleted_junk_is_remembered(env, capsys):
    recs, truth, work = env
    common = ["--work-dir", str(work), "--config", str(work / "none.toml"), "--delete-album", DELETE]
    cli.main(["train", *common])
    for r in recs:  # user deletes all junk from the library
        if r["in_delete_album"]:
            r["gone"] = True
    capsys.readouterr()
    cli.main(["train", *common])
    out = capsys.readouterr().out
    assert "already deleted for good" in out and "average precision" in out


def test_suspects(env, monkeypatch):
    recs, truth, work = env
    common = ["--work-dir", str(work), "--config", str(work / "none.toml"), "--delete-album", DELETE]
    cli.main(["train", *common])
    added = {}
    import photo_tidy.albums as albums
    monkeypatch.setattr(albums, "add_to_album", lambda name, uu: added.setdefault(name, uu) and len(uu))
    cli.main(["suspects", *common, "--top", "5", "--yes"])
    assert len(added["To Review"]) == 5


def _common(work):
    return ["--work-dir", str(work), "--config", str(work / "none.toml"), "--delete-album", DELETE]


def test_run_routine(env, monkeypatch, capsys):
    recs, truth, work = env
    import photo_tidy.albums as albums
    added, review_left = {}, {"n": 0}
    monkeypatch.setattr(albums, "add_to_album", lambda name, uu: added.setdefault(name, list(uu)) and len(uu))
    monkeypatch.setattr(albums, "album_size", lambda name: review_left["n"])
    removed = []
    monkeypatch.setattr(albums, "remove_album", lambda name: removed.append(name) or True)

    cli.main(["run", *_common(work), "--since", "2024-03-15", "--yes"])
    # by default everything goes to the review album, nothing straight to the delete album
    assert set(added) == {"To Review"} and len(added["To Review"]) > 0
    assert sum(truth[u] for u in added["To Review"]) / len(added["To Review"]) > 0.5

    # next run: review album still has photos -> removed (with --yes), then nothing new to do
    review_left["n"] = 5
    capsys.readouterr()
    cli.main(["run", *_common(work), "--yes"])
    out = capsys.readouterr().out
    assert removed == ["To Review"]
    assert "Continuing from where the last predict ended" in out and "No new photos" in out


def test_apply_refuses_stale_or_repeated(env, monkeypatch):
    recs, truth, work = env
    import photo_tidy.albums as albums
    monkeypatch.setattr(albums, "add_to_album", lambda name, uu: len(uu))
    cli.main(["train", *_common(work)])
    cli.main(["predict", *_common(work), "--since", "2024-03-15"])
    cli.main(["apply", *_common(work), "--yes"])
    with pytest.raises(SystemExit, match="already applied"):
        cli.main(["apply", *_common(work), "--yes"])
    cli.main(["apply", *_common(work), "--yes", "--again"])
    import time
    time.sleep(1.1)
    cli.main(["train", *_common(work)])
    with pytest.raises(SystemExit, match="retrained"):
        cli.main(["apply", *_common(work), "--yes", "--again"])


def test_bad_date_is_friendly():
    with pytest.raises(SystemExit, match="YYYY-MM-DD"):
        cli._date("上次整理到的日期")


def test_export_deleted(env, tmp_path):
    recs, truth, work = env
    for r in recs[:5]:
        r["trashed"] = True
    out = tmp_path / "exported"
    cli.main(["export-deleted", *_common(work), str(out)])
    import json
    m = json.loads((out / "manifest.json").read_text())
    assert len(m["photos"]) == 5 and len(list(out.glob("*.jpg"))) == 5
