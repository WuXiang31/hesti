"""Command-line interface: photo-tidy run | train | predict | apply | suspects | extract."""
from __future__ import annotations

import argparse
import datetime as dt
import sys

from . import __version__
from .config import KEEP_RULES, load_config


def _date(s):
    if not s:
        return None
    try:
        return dt.datetime.fromisoformat(s)
    except ValueError:
        sys.exit(f"Not a date: {s!r}. Use YYYY-MM-DD, e.g. 2026-12-01.")


def _cfg(args):
    cfg = load_config(args.config, work_dir=args.work_dir, library=args.library,
                      delete_album=args.delete_album, delete_prefix=args.delete_prefix,
                      review_album=args.review_album,
                      precision=getattr(args, "precision", None),
                      review_recall=getattr(args, "review_recall", None))
    for r in getattr(args, "disable_rule", None) or []:
        if r in cfg.keep_rules:
            cfg.keep_rules.remove(r)
    return cfg


def _confirm(args, question: str) -> bool:
    if getattr(args, "yes", False):
        return True
    return input(f"{question} [y/N] ").strip().lower() == "y"


# ----------------------------------------------------------------------------- building blocks
def do_train(cfg, train_from=None, train_until=None, brief=False):
    from .model import train
    from .report import train_brief, train_summary, write_html

    res = train(cfg, train_from, train_until)
    text = train_summary(res, cfg)
    (cfg.work_dir / "train_report.txt").write_text(text, encoding="utf-8")
    write_html(cfg.work_dir / "train_errors.html", "Where the model disagrees with your past choices", [
        ("Model says junk, but you kept it (risk of false positives)", res.errors_fp.to_dict("records")),
        ("You marked it junk, but the model would keep it (missed)", res.errors_fn.to_dict("records")),
    ])
    res.errors_fp[["uuid", "date", "filename", "prob"]].to_csv(cfg.work_dir / "suspects.csv", index=False)
    print(train_brief(res, cfg) if brief else text)
    return res


def do_predict(cfg, since=None, until=None, threshold=None):
    """Score a date range and write predictions.csv + report.html. Returns the DataFrame or None."""
    from .model import predict
    from .report import write_html
    from .state import predicted_until, save_prediction_meta, set_predicted_until

    if since is None:
        since = predicted_until(cfg)
        if since is None:
            sys.exit("First run: pass --since YYYY-MM-DD (the first day you haven't sorted yet).")
        print(f"Continuing from where the last predict ended: {since:%Y-%m-%d %H:%M}")
    df, n_missing = predict(cfg, since, until, threshold)
    set_predicted_until(cfg, until or dt.datetime.now())
    if df.empty:
        print("No new photos to look at.")
        save_prediction_meta(cfg, since, until, 0)
        return None
    df[["uuid", "date", "filename", "prob", "bucket", "why", "img"]].to_csv(
        cfg.work_dir / "predictions.csv", index=False)
    save_prediction_meta(cfg, since, until, len(df))
    rng = f"{df.date.min():%Y-%m-%d} → {df.date.max():%Y-%m-%d}"
    secs = [
        ("Confident junk", df[df.bucket == "delete"]),
        ("Worth a look", df[df.bucket == "review"]),
        ("Kept, highest scores (spot-check)", df[df.bucket == "keep"].nlargest(150, "prob")),
    ]
    report = cfg.work_dir / "report.html"
    write_html(report, f"photo-tidy preview {rng}",
               [(n, d.sort_values("date").to_dict("records")) for n, d in secs])
    c = df.bucket.value_counts()
    print(f"{rng}: {len(df)} photos (videos excluded; {n_missing} skipped, no local preview)")
    print(f"  confident {c.get('delete', 0)} · worth a look {c.get('review', 0)} · "
          f"keep {c.get('keep', 0)} · already in a delete album {c.get('already', 0)}")
    print(f"  preview: {report}")
    return df


def do_apply(cfg, review_only=False, min_prob=None, no_review=False, yes=False, again=False):
    import pandas as pd

    from .albums import add_to_album
    from .state import load_prediction_meta, mark_applied, model_stamp

    path = cfg.work_dir / "predictions.csv"
    meta = load_prediction_meta(cfg)
    if not path.exists() or meta is None:
        sys.exit("Run `photo-tidy predict` first.")
    if meta.get("photos") == 0:
        sys.exit("The last predict found no new photos — nothing to add.")
    if meta.get("model") != model_stamp(cfg):
        sys.exit("The model was retrained after this prediction. Run `photo-tidy predict` again.")
    if meta.get("applied") and not again:
        sys.exit(f"This prediction (made {meta['created']}) was already applied. "
                 "Run `photo-tidy predict` for a fresh one, or pass --again.")
    df = pd.read_csv(path)
    if min_prob:
        df = df[df.prob >= min_prob]
    delete = df[df.bucket == "delete"].uuid.tolist()
    review = [] if no_review else df[df.bucket == "review"].uuid.tolist()
    if review_only:
        todo = {cfg.review_album: delete + review}
    else:
        todo = {cfg.delete_album: delete, cfg.review_album: review}
    todo = {k: v for k, v in todo.items() if v}
    if not todo:
        print("Nothing to add — no suggestions above the threshold.")
        mark_applied(cfg)
        return
    print(f"From the prediction made {meta['created']}:")
    for name, uu in todo.items():
        print(f"  {name}: {len(uu)} photos")
    if not yes and input("Add to these albums? Nothing is deleted. [y/N] ").strip().lower() != "y":
        sys.exit("Cancelled.")
    for name, uu in todo.items():
        print(f"Added {add_to_album(name, uu)} photos to '{name}'")
    mark_applied(cfg)


# ----------------------------------------------------------------------------- commands
def cmd_run(args):
    """The monthly routine: finish last review → learn → score new photos → add to review album."""
    from .albums import album_size, remove_album

    cfg = _cfg(args)
    n = album_size(cfg.review_album)
    if n:
        print(f"'{cfg.review_album}' still has {n} photos from last time.")
        print(f"Move the ones you don't want into '{cfg.delete_album}' first — "
              "whatever is left in it counts as 'keep'.")
        if not _confirm(args, f"Done? Remove the '{cfg.review_album}' album now (its photos stay in your library)?"):
            sys.exit("OK — finish reviewing in Photos, then run `photo-tidy run` again.")
        if not remove_album(cfg.review_album):
            sys.exit(f"Couldn't remove '{cfg.review_album}' automatically. Delete that album in Photos "
                     "(album only, not the photos), then run again.")
        print(f"Removed album '{cfg.review_album}'.")

    print("\n[1/3] Learning from your choices so far…")
    do_train(cfg, brief=True)
    print("\n[2/3] Looking at new photos…")
    df = do_predict(cfg, since=_date(args.since))
    if df is None:
        return
    print("\n[3/3] Adding suggestions to albums…")
    do_apply(cfg, review_only=not cfg.auto_delete, min_prob=cfg.review_min_prob or None, yes=args.yes)
    print(f"\nNext: in Photos, open '{cfg.review_album}' and drag the junk into '{cfg.delete_album}'. "
          "Next time, just run `photo-tidy run` again.")


def cmd_train(args):
    cfg = _cfg(args)
    do_train(cfg, _date(args.train_from), _date(args.train_until))
    print(f"Saved to {cfg.work_dir}: model.joblib, train_report.txt, train_errors.html")
    print(f"Tip: `photo-tidy suspects` puts the photos the model thinks you missed into "
          f"'{cfg.review_album}' so you can check them in Photos.")


def cmd_predict(args):
    cfg = _cfg(args)
    if do_predict(cfg, _date(args.since), _date(args.until), args.threshold) is not None:
        print("When happy: photo-tidy apply")


def cmd_apply(args):
    cfg = _cfg(args)
    do_apply(cfg, review_only=args.review_only, min_prob=args.min_prob, no_review=args.no_review,
             yes=args.yes, again=args.again)


def cmd_suspects(args):
    import pandas as pd

    from .albums import add_to_album

    cfg = _cfg(args)
    path = cfg.work_dir / "suspects.csv"
    if not path.exists():
        sys.exit("Run `photo-tidy train` first.")
    df = pd.read_csv(path).nlargest(args.top, "prob")
    print(f"Adding {len(df)} photos the model thinks are junk (but aren't in a delete album) "
          f"to '{cfg.review_album}'. Nothing is deleted.")
    if not _confirm(args, "Continue?"):
        sys.exit("Cancelled.")
    add_to_album(cfg.review_album, df.uuid.tolist())
    print(f"Done. In Photos, open '{cfg.review_album}', drag the real junk into '{cfg.delete_album}', "
          "then run `photo-tidy run` (or delete the review album and run `photo-tidy train`).")


def cmd_extract(args):
    from .features import extract
    from .library import load_library

    cfg = _cfg(args)
    extract(cfg, load_library(cfg, _date(args.since), _date(args.until)))
    print("Done.")


def _export_preview(path):
    """Upright, sRGB, at most 640 px."""
    import io

    from PIL import Image, ImageCms, ImageOps
    try:
        import pillow_heif
        pillow_heif.register_heif_opener()
    except Exception:
        pass
    im = Image.open(path)
    im = ImageOps.exif_transpose(im)
    icc = im.info.get("icc_profile")
    im = im.convert("RGB")
    if icc:
        try:
            src = ImageCms.ImageCmsProfile(io.BytesIO(icc))
            im = ImageCms.profileToProfile(im, src, ImageCms.createProfile("sRGB"),
                                           renderingIntent=ImageCms.Intent.PERCEPTUAL)
        except Exception:
            pass
    im.thumbnail((640, 640), Image.LANCZOS)
    return im


def cmd_export_deleted(args):
    """Export small previews of photos in Recently Deleted, so the Photo Tidy Mac app (which
    can't see Recently Deleted) can learn from them."""
    import json
    from pathlib import Path

    from .features import load_image
    from .library import load_library

    cfg = _cfg(args)
    out = Path(args.folder).expanduser()
    out.mkdir(parents=True, exist_ok=True)
    print("Reading Photos library (including Recently Deleted)…")
    trashed = [r for r in load_library(cfg, include_trash=True) if r.get("trashed")]
    if not trashed:
        sys.exit("Recently Deleted is empty — nothing to export.")
    # Format 2: 640 px, converted to sRGB, quality 90 — the app resizes and compresses it the
    # same way it does library photos, so the two sources can't be told apart.
    manifest_path = out / "manifest.json"
    try:
        fresh = json.loads(manifest_path.read_text()).get("format") == 2
    except Exception:
        fresh = False
    manifest, skipped = [], 0
    for i, r in enumerate(trashed, 1):
        target = out / f"{r['uuid']}.jpg"
        if not (fresh and target.exists()):
            try:
                im = _export_preview(r["img"]) if r["img"] else None
            except Exception:
                im = None
            if im is None:
                skipped += 1
                continue
            im.save(target, "JPEG", quality=90)
        manifest.append({"uuid": r["uuid"], "date": r["date"].isoformat(), "filename": r["filename"]})
        if i % 500 == 0:
            print(f"  {i}/{len(trashed)}")
    (out / "manifest.json").write_text(json.dumps({"kind": "photo-tidy deleted photos", "format": 2, "photos": manifest}))
    size = sum(f.stat().st_size for f in out.glob("*.jpg"))
    print(f"Exported {len(manifest)} previews ({size / 1e6:.0f} MB) to {out}"
          + (f"; {skipped} had no local preview and were skipped" if skipped else ""))
    print("In Photo Tidy for Mac: Learning → Import Past Deletions…, pick this folder. "
          "Delete the folder afterwards.")


def build_parser():
    ap = argparse.ArgumentParser(
        prog="photo-tidy",
        description="Learn which photos you consider junk from albums you've already sorted, "
                    "then sort new photos for you. Never deletes anything.")
    ap.add_argument("--version", action="version", version=__version__)
    common = argparse.ArgumentParser(add_help=False)
    common.add_argument("--config", help="config file (default ~/.photo-tidy/config.toml)")
    common.add_argument("--library", help="path to a .photoslibrary (default: system library)")
    common.add_argument("--work-dir", help="cache/model/report folder (default ~/.photo-tidy)")
    common.add_argument("--delete-album", help="album for junk")
    common.add_argument("--delete-prefix", help="albums starting with this count as junk for training")
    common.add_argument("--review-album", help="album for photos you should check")
    sp = ap.add_subparsers(dest="cmd", required=True)

    r = sp.add_parser("run", parents=[common],
                      help="the routine: learn from your last review, then queue new photos for review")
    r.add_argument("--since", help="YYYY-MM-DD (default: where the last run ended; needed the first time)")
    r.add_argument("--yes", action="store_true", help="don't ask for confirmation")
    r.set_defaults(fn=cmd_run)

    t = sp.add_parser("train", parents=[common], help="train on your existing albums, print accuracy")
    t.add_argument("--train-from", help="YYYY-MM-DD (default: config train_from, else guessed)")
    t.add_argument("--train-until", help="YYYY-MM-DD (default: end of the last predict, else guessed)")
    t.add_argument("--precision", type=float, help="target precision for confident junk (default 0.9)")
    t.add_argument("--review-recall", type=float, help="share of junk the suggestions should catch (default 0.85)")
    t.add_argument("--disable-rule", action="append", choices=list(KEEP_RULES),
                   help="turn off a keep rule (repeatable)")
    t.set_defaults(fn=cmd_train)

    p = sp.add_parser("predict", parents=[common], help="score a date range and write a preview (changes nothing)")
    p.add_argument("--since", help="YYYY-MM-DD (default: where the last predict ended)")
    p.add_argument("--until", help="YYYY-MM-DD (exclusive)")
    p.add_argument("--threshold", type=float, help="override the confident-junk threshold (0–1)")
    p.add_argument("--disable-rule", action="append", choices=list(KEEP_RULES))
    p.set_defaults(fn=cmd_predict)

    a = sp.add_parser("apply", parents=[common], help="add the last prediction to albums")
    a.add_argument("--yes", action="store_true", help="don't ask for confirmation")
    a.add_argument("--no-review", action="store_true", help="only add confident junk")
    a.add_argument("--review-only", action="store_true",
                   help="put confident junk in the review album too, so you pick everything yourself")
    a.add_argument("--min-prob", type=float, help="only add photos scoring at least this (0–1)")
    a.add_argument("--again", action="store_true", help="apply a prediction that was already applied")
    a.set_defaults(fn=cmd_apply)

    s = sp.add_parser("suspects", parents=[common],
                      help="put likely-missed junk from the training period into the review album")
    s.add_argument("--top", type=int, default=120, help="how many (default 120)")
    s.add_argument("--yes", action="store_true")
    s.set_defaults(fn=cmd_suspects)

    x = sp.add_parser("export-deleted", parents=[common],
                      help="export previews of Recently Deleted photos for the Mac app to learn from")
    x.add_argument("folder", nargs="?", default="~/photo-tidy-deleted",
                   help="where to put them (default ~/photo-tidy-deleted)")
    x.set_defaults(fn=cmd_export_deleted)

    e = sp.add_parser("extract", parents=[common], help="pre-compute image features for a range")
    e.add_argument("--since")
    e.add_argument("--until")
    e.set_defaults(fn=cmd_extract)
    return ap


def main(argv=None):
    args = build_parser().parse_args(argv)
    args.fn(args)


if __name__ == "__main__":
    main()
