# Contributing

Thanks for helping! A few ground rules:

- **Never delete.** photo-tidy only adds photos to albums. PRs that delete or modify photos won't be merged.
- **Local only.** No photo, thumbnail or embedding leaves the user's machine unless a future feature makes that an explicit opt-in.
- Run the tests before opening a PR — they use a synthetic library and a fake CLIP model, so they run on any OS:
  ```bash
  pip install -e ".[test]"
  pytest -q
  ```

## Layout

| module | what it does |
|---|---|
| `library.py` | reads metadata from Apple Photos via osxphotos |
| `features.py` | image features (CLIP, sharpness, exposure, phash), SQLite cache, feature table with temporal / near-duplicate context |
| `model.py` | training with grouped cross-validation, threshold selection, prediction + safety nets |
| `report.py` | explanations, text summary, HTML contact sheets |
| `albums.py` | adds photos to / removes albums via photoscript (AppleScript) |
| `history.py` | remembers junk photos after they are deleted |
| `state.py` | last predict range, prediction metadata (stale-result guard) |
| `cli.py` | command-line interface |
