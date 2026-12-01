# Changelog

## 0.2.1 — 2026-12-01

- Docs and example config use English album names (To Delete / To Review).

## 0.2.0 — 2026-12-01

- `photo-tidy run`: one command for the routine — finish the last review, learn, score new photos, queue them for review.
- `train` works without arguments: trains from your earliest junk up to the last predict.
- Deleted photos keep teaching the model: *Recently Deleted* counts as junk and junk is remembered in `history.sqlite`.
- `apply` refuses stale predictions (older model, or already applied); `--again` to override.
- Warning when training accuracy is suspiciously high (likely data leakage).
- Apple scene labels are no longer used (Photos clears them for deleted photos, which leaked the answer).
- `suspects` command, per-month accuracy, `--review-only` / `--min-prob`, movie/TV-screen prompts.
- Defaults: precision 0.9, review recall 0.85. New config keys `auto_delete`, `review_min_prob`, `train_from`.
- Friendlier errors for missing Full Disk Access / Automation permission and bad dates.

## 0.1.0 — 2026-12-01

- First release: train on your delete album, predict, apply.
