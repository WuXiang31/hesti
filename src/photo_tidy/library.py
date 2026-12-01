"""Read photo metadata from the macOS Photos library via osxphotos."""
from __future__ import annotations

import datetime as dt
import os
from pathlib import Path

from .config import Config

SCORE_FIELDS = [
    "overall", "curation", "promotion", "highlight_visibility", "behavioral", "failure",
    "harmonious_color", "immersiveness", "interaction", "interesting_subject",
    "intrusive_object_presence", "lively_color", "low_light", "noise", "pleasant_camera_tilt",
    "pleasant_composition", "pleasant_lighting", "pleasant_pattern", "pleasant_perspective",
    "pleasant_post_processing", "pleasant_reflection", "pleasant_symmetry",
    "sharply_focused_subject", "tastefully_blurred", "well_chosen_subject",
    "well_framed_subject", "well_timed_shot",
]
SCREENSHOT_PREFIXES = ("screenshot", "screen shot", "屏幕快照", "截屏")


def naive_local(d: dt.datetime) -> dt.datetime:
    """Wall-clock capture time with the timezone dropped (what Photos displays)."""
    return d.replace(tzinfo=None) if d.tzinfo else d


def _g(obj, attr, default=None):
    try:
        v = getattr(obj, attr)
        return default if v is None else v
    except Exception:
        return default


def image_path(p) -> str | None:
    """A local preview (derivative) if available, else the original file."""
    for d in _g(p, "path_derivatives", []) or []:
        if d and os.path.exists(d):
            return d
    path = _g(p, "path")
    if path and os.path.exists(path):
        return path
    return None


def photo_meta(p, cfg: Config) -> dict:
    albums = list(_g(p, "albums", []) or [])
    other_albums = [a for a in albums if not cfg.is_delete_album(a) and a != cfg.review_album]
    persons = list(_g(p, "persons", []) or [])
    named = [x for x in persons if x and x != "_UNKNOWN_"]
    exif = _g(p, "exif_info")
    make = _g(exif, "camera_make", "") if exif else ""
    fn = _g(p, "original_filename", "") or ""
    lat, _ = _g(p, "location", (None, None)) or (None, None)
    score = _g(p, "score")
    scores = {f"s_{f}": float(_g(score, f, 0.0) or 0.0) for f in SCORE_FIELDS} if score else {}
    screenshot = bool(_g(p, "screenshot", False)) or fn.lower().startswith(SCREENSHOT_PREFIXES)
    from_camera = bool(make)
    return {
        "uuid": p.uuid,
        "date": naive_local(p.date),
        "filename": fn,
        "img": image_path(p),
        "albums": albums,
        "in_delete_album": any(cfg.is_delete_album(a) for a in albums),
        "in_review_album": cfg.review_album in albums,
        "screenshot": screenshot,
        "screen_recording": bool(_g(p, "screen_recording", False)),
        "burst": bool(_g(p, "burst", False)),
        "burst_selected": bool(_g(p, "burst_selected", False)),
        "burst_key": bool(_g(p, "burst_key", False)),
        "favorite": bool(_g(p, "favorite", False)),
        "edited": bool(_g(p, "hasadjustments", False)),
        "has_title": bool(_g(p, "title", "")),
        "has_desc": bool(_g(p, "description", "")),
        "in_other_album": bool(other_albums),
        "named_person": bool(named),
        "n_faces": len(persons),
        "from_camera": from_camera,
        "saved_image": (not from_camera) and (not screenshot),
        "selfie": bool(_g(p, "selfie", False)),
        "portrait": bool(_g(p, "portrait", False)),
        "live_photo": bool(_g(p, "live_photo", False)),
        "hidden": bool(_g(p, "hidden", False)),
        "shared": bool(_g(p, "shared", False)),
        "has_location": lat is not None,
        "width": int(_g(p, "width", 0) or 0),
        "height": int(_g(p, "height", 0) or 0),
        "labels": [str(x).lower() for x in (_g(p, "labels", []) or [])],
        **scores,
    }


DEFAULT_LIBRARY = Path.home() / "Pictures" / "Photos Library.photoslibrary"

FDA_HELP = (
    "Can't read the Photos library. Usually this means your terminal app lacks Full Disk Access:\n"
    "  System Settings → Privacy & Security → Full Disk Access → enable the terminal you use\n"
    "  (Terminal, iTerm, Warp, PyCharm…), then quit and reopen it.\n"
    "If your library isn't in ~/Pictures, set `library = \"/path/to/X.photoslibrary\"` in\n"
    "~/.photo-tidy/config.toml or pass --library."
)


def open_photos_db(cfg: Config):
    """Open the Photos database: configured path, else system library, else ~/Pictures default."""
    import osxphotos

    candidates = [Path(cfg.library).expanduser()] if cfg.library else [None, DEFAULT_LIBRARY]
    last_err = None
    for lib in candidates:
        try:
            if lib is None:
                return osxphotos.PhotosDB()
            if not lib.exists():
                continue
            return osxphotos.PhotosDB(dbfile=str(lib))
        except (FileNotFoundError, PermissionError, OSError) as e:
            last_err = e
    raise SystemExit(f"{FDA_HELP}\n\n(details: {last_err})")


def load_library(cfg: Config, since: dt.datetime | None = None,
                 until: dt.datetime | None = None, include_trash: bool = False) -> list[dict]:
    """All still photos (videos excluded) captured in [since, until), sorted by date.

    With include_trash, photos in Recently Deleted are included too and count as junk
    (you deleted them), so deleting your junk doesn't erase what the model learns from."""
    db = open_photos_db(cfg)
    photos = list(db.photos(images=True, movies=False))
    if include_trash:
        try:
            photos += list(db.photos(images=True, movies=False, intrash=True))
        except TypeError:
            pass
    out, seen = [], set()
    for p in photos:
        if p.uuid in seen or _g(p, "ismovie", False):
            continue
        seen.add(p.uuid)
        trashed = bool(_g(p, "intrash", False))
        if trashed and not include_trash:
            continue
        d = naive_local(p.date)
        if (since and d < since) or (until and d >= until):
            continue
        r = photo_meta(p, cfg)
        r["trashed"] = trashed
        if trashed:
            r["in_delete_album"] = True
        out.append(r)
    out.sort(key=lambda r: r["date"])
    return out
