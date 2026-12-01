"""Command-line interface: photo-tidy train | predict | apply | extract."""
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
    cfg = load_config(args.config, work_dir=args.work_dir, library=args.library, delete_album=args.delete_album,
                      delete_prefix=args.delete_prefix, review_album=args.review_album,
                      precision=getattr(args, "precision", None),
                      review_recall=getattr(args, "review_recall", None))
    for r in getattr(args, "disable_rule", None) or []:
        if r in cfg.keep_rules:
            cfg.keep_rules.remove(r)
    return cfg


def cmd_train(args):
    from .model import train
    from .report import train_summary, write_html

    cfg = _cfg(args)
    res = train(cfg, _date(args.train_from), _date(args.train_until))
    text = train_summary(res, cfg)
    print(text)
    (cfg.work_dir / "train_report.txt").write_text(text, encoding="utf-8")
    write_html(cfg.work_dir / "train_errors.html", "Where the model disagrees with your past choices", [
        ("Model says junk, but you kept it (risk of false positives)", res.errors_fp.to_dict("records")),
        ("You marked it junk, but the model would keep it (missed)", res.errors_fn.to_dict("records")),
    ])
    res.errors_fp[["uuid", "date", "filename", "prob"]].to_csv(cfg.work_dir / "suspects.csv", index=False)
    print(f"Saved to {cfg.work_dir}: model.joblib, train_report.txt, train_errors.html")
    print(f"Tip: `photo-tidy suspects` puts the photos the model thinks you missed into "
          f"'{cfg.review_album}' so you can check them in Photos.")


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
    if not args.yes and input("Continue? [y/N] ").strip().lower() != "y":
        sys.exit("Cancelled.")
    add_to_album(cfg.review_album, df.uuid.tolist())
    print(f"Done. In Photos, open '{cfg.review_album}', select the real junk and drag it into "
          f"'{cfg.delete_album}'. Then delete the '{cfg.review_album}' album (album only, not the "
          "photos) and run `photo-tidy train` again.\n"
          f"(Photos still sitting in '{cfg.review_album}' are left out of training.)")


def cmd_predict(args):
    from .model import predict
    from .report import write_html

    cfg = _cfg(args)
    marker = cfg.work_dir / "last_predict_until.txt"
    since = _date(args.since)
    if since is None:
        if not marker.exists():
            sys.exit("First run: pass --since YYYY-MM-DD.")
        since = _date(marker.read_text().strip())
        print(f"Continuing from where the last predict ended: {since:%Y-%m-%d}")
    until = _date(args.until)
    df, n_missing = predict(cfg, since, until, args.threshold)
    marker.write_text((until or dt.datetime.now()).strftime("%Y-%m-%dT%H:%M:%S"))
    if df.empty:
        sys.exit("No photos in that date range.")
    df[["uuid", "date", "filename", "prob", "bucket", "why", "img"]].to_csv(
        cfg.work_dir / "predictions.csv", index=False)
    rng = f"{df.date.min():%Y-%m-%d} → {df.date.max():%Y-%m-%d}"
    secs = [
        (f"Will be added to '{cfg.delete_album}'", df[df.bucket == "delete"]),
        (f"Will be added to '{cfg.review_album}' for you to check", df[df.bucket == "review"]),
        ("Kept, highest scores (spot-check)", df[df.bucket == "keep"].nlargest(150, "prob")),
    ]
    report = cfg.work_dir / "report.html"
    write_html(report, f"photo-tidy preview {rng} (dry run — nothing changed)",
               [(n, d.sort_values("date").to_dict("records")) for n, d in secs])
    c = df.bucket.value_counts()
    print(f"{rng}: {len(df)} photos (videos excluded; {n_missing} skipped, no local preview)")
    print(f"  delete {c.get('delete', 0)} · review {c.get('review', 0)} · keep {c.get('keep', 0)} · "
          f"already in album {c.get('already', 0)}")
    print(f"Open {report}\nWhen happy: photo-tidy apply")


def cmd_apply(args):
    import pandas as pd

    from .albums import add_to_album

    cfg = _cfg(args)
    path = cfg.work_dir / "predictions.csv"
    if not path.exists():
        sys.exit("Run `photo-tidy predict` first.")
    df = pd.read_csv(path)
    if args.min_prob is not None:
        df = df[df.prob >= args.min_prob]
    delete = df[df.bucket == "delete"].uuid.tolist()
    review = [] if args.no_review else df[df.bucket == "review"].uuid.tolist()
    if args.review_only:
        # put everything in the review album so you can pick before anything reaches delete_album
        todo = {cfg.review_album: delete + review}
    else:
        todo = {cfg.delete_album: delete, cfg.review_album: review}
    for name, uu in todo.items():
        print(f"  {name}: {len(uu)} photos")
    if not args.yes and input("Add to these albums? Nothing is deleted. [y/N] ").strip().lower() != "y":
        sys.exit("Cancelled.")
    for name, uu in todo.items():
        if uu:
            print(f"Added {add_to_album(name, uu)} photos to '{name}'")


def cmd_extract(args):
    from .features import extract
    from .library import load_library

    cfg = _cfg(args)
    extract(cfg, load_library(cfg, _date(args.since), _date(args.until)))
    print("Done.")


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
    common.add_argument("--delete-album", help="album for confident junk")
    common.add_argument("--delete-prefix", help="albums starting with this count as junk for training")
    common.add_argument("--review-album", help="album for uncertain photos")
    sp = ap.add_subparsers(dest="cmd", required=True)

    t = sp.add_parser("train", parents=[common], help="train on your existing albums, print accuracy")
    t.add_argument("--train-from", help="YYYY-MM-DD (default: earliest photo in a delete album)")
    t.add_argument("--train-until", help="YYYY-MM-DD (default: latest photo in a delete album)")
    t.add_argument("--precision", type=float, help="target precision for auto-adding (default 0.95)")
    t.add_argument("--review-recall", type=float, help="share of junk delete+review should catch")
    t.add_argument("--disable-rule", action="append", choices=list(KEEP_RULES),
                   help="turn off a keep rule (repeatable)")
    t.set_defaults(fn=cmd_train)

    p = sp.add_parser("predict", parents=[common], help="dry run: score a date range, write report")
    p.add_argument("--since", help="YYYY-MM-DD (default: where the last predict ended)")
    p.add_argument("--until", help="YYYY-MM-DD (exclusive)")
    p.add_argument("--threshold", type=float, help="override the auto-delete threshold (0–1)")
    p.add_argument("--disable-rule", action="append", choices=list(KEEP_RULES))
    p.set_defaults(fn=cmd_predict)

    a = sp.add_parser("apply", parents=[common], help="add the last prediction to albums")
    a.add_argument("--yes", action="store_true", help="don't ask for confirmation")
    a.add_argument("--no-review", action="store_true", help="only add confident junk")
    a.add_argument("--review-only", action="store_true",
                   help="put confident junk in the review album too, so you pick everything yourself")
    a.add_argument("--min-prob", type=float, help="only add photos scoring at least this (0–1)")
    a.set_defaults(fn=cmd_apply)

    s = sp.add_parser("suspects", parents=[common],
                      help="put likely-missed junk from the training period into the review album")
    s.add_argument("--top", type=int, default=120, help="how many (default 120)")
    s.add_argument("--yes", action="store_true")
    s.set_defaults(fn=cmd_suspects)

    e = sp.add_parser("extract", parents=[common], help="pre-compute image features for a range")
    e.add_argument("--since"); e.add_argument("--until")
    e.set_defaults(fn=cmd_extract)
    return ap


def main(argv=None):
    args = build_parser().parse_args(argv)
    args.fn(args)


if __name__ == "__main__":
    main()
