"""User configuration: album names, work directory, thresholds, keep rules."""
from __future__ import annotations

import tomllib
from dataclasses import dataclass, field, fields
from pathlib import Path

# Photos matching any enabled rule are never suggested for deletion.
KEEP_RULES = {
    "favorite": "favorited",
    "edited": "edited",
    "has_title": "has a title",
    "has_desc": "has a caption",
    "in_other_album": "in another album",
    "named_person": "has a named person",
    "saved_image": "saved image (not from a camera, not a screenshot)",
}

DEFAULT_CONFIG_PATH = Path.home() / ".photo-tidy" / "config.toml"


@dataclass
class Config:
    work_dir: Path = Path.home() / ".photo-tidy"
    # Path to a .photoslibrary bundle. Empty = the system library (auto-detected).
    library: str = ""
    # Confident junk is added here.
    delete_album: str = "To Delete"
    # Every album whose name starts with this prefix counts as "marked as junk" for training.
    # Defaults to delete_album, so e.g. "To Delete" also matches "To Delete 2".
    delete_prefix: str = ""
    # Uncertain photos are added here for a human to check.
    review_album: str = "To Review"
    # Target precision for photos added automatically to delete_album.
    precision: float = 0.9
    # Share of junk that delete_album + review_album together should catch.
    review_recall: float = 0.85
    # `run`: False = put every suggestion in review_album so you pick everything yourself;
    # True = confident junk goes straight to delete_album.
    auto_delete: bool = False
    # `run`: only suggest photos scoring at least this (0 = use the model's own threshold).
    review_min_prob: float = 0.0
    # First day you have reviewed (YYYY-MM-DD). Empty = guessed from your delete albums.
    train_from: str = ""
    keep_rules: list[str] = field(default_factory=lambda: list(KEEP_RULES))

    def __post_init__(self):
        self.work_dir = Path(self.work_dir).expanduser()
        if not self.delete_prefix:
            self.delete_prefix = self.delete_album
        unknown = set(self.keep_rules) - set(KEEP_RULES)
        if unknown:
            raise ValueError(f"unknown keep_rules: {sorted(unknown)}; valid: {sorted(KEEP_RULES)}")

    @property
    def db_path(self) -> Path:
        return self.work_dir / "features.sqlite"

    @property
    def model_path(self) -> Path:
        return self.work_dir / "model.joblib"

    @property
    def text_emb_path(self) -> Path:
        return self.work_dir / "text_emb.npz"

    def is_delete_album(self, name: str) -> bool:
        return name.startswith(self.delete_prefix)


def load_config(path: Path | None = None, **overrides) -> Config:
    path = Path(path).expanduser() if path else DEFAULT_CONFIG_PATH
    data = {}
    if path.exists():
        with open(path, "rb") as f:
            data = tomllib.load(f)
    allowed = {f.name for f in fields(Config)}
    bad = set(data) - allowed
    if bad:
        raise ValueError(f"{path}: unknown keys {sorted(bad)}")
    data.update({k: v for k, v in overrides.items() if v is not None})
    cfg = Config(**data)
    cfg.work_dir.mkdir(parents=True, exist_ok=True)
    return cfg
