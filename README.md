# photo-tidy

**Teach your Mac which photos you consider junk — then let it sort the rest of your library for you.**

[中文说明](README.zh-CN.md)

photo-tidy looks at the photos you've already put into a "to delete" album in Apple Photos, learns *your* idea of junk (blurry shots, black frames, pocket/floor/finger-on-lens accidents, burst duplicates, throwaway screenshots), and then sorts newer photos into two albums:

- **To Delete** — confident junk
- **To Review** — the few it isn't sure about, for you to glance at

**It never deletes anything.** It only *adds* photos to albums; you empty them yourself. Videos are always skipped. Everything runs locally — no photo leaves your Mac.

## How it works

| signal | source |
|---|---|
| Your past decisions | photos in albums starting with your delete-album name are positives; the rest of that period are negatives |
| What the photo shows | [OpenCLIP](https://github.com/mlfoundations/open_clip) embedding + zero-shot prompts ("a photo of the floor", "a receipt", "anime illustration"…) |
| Apple's own analysis | scene labels and aesthetic scores Photos already computed, via [osxphotos](https://github.com/RhetTbull/osxphotos) |
| Image quality | sharpness (Laplacian / Tenengrad, whole frame and centre), brightness, contrast, dark fraction |
| Context | time gap to neighbouring shots, perceptual-hash / CLIP similarity, near-duplicate groups and which shot is best |

A logistic regression and a gradient-boosted model are compared with day-grouped cross-validation (so bursts can't leak between folds) and the better one (or their average) is kept. Thresholds are chosen from out-of-fold predictions to hit a target precision (default 95%).

Safety nets on top of the model:

- **Keep rules** — favourites, edited photos, photos with a title/caption, photos in any other album, photos with a named person, and saved images (not from a camera, not screenshots) are never suggested. Each rule can be turned off; `train` tells you when a rule conflicts with your past choices.
- **Best-of-group** — in a group of near-duplicates, the best shot is always kept.

## Requirements

- macOS with Apple Photos, Python 3.11+ (Apple Silicon recommended — CLIP runs on the GPU via MPS)
- Your terminal app needs **Full Disk Access** (System Settings → Privacy & Security) to read the Photos library, and will ask for permission to control Photos the first time you run `apply`.

## Install

```bash
git clone https://github.com/WuXiang31/photo-tidy.git
cd photo-tidy
python3 -m venv .venv && source .venv/bin/activate
pip install -e ".[mac]"
```

Optional config (album names, thresholds, keep rules): copy [`examples/config.toml`](examples/config.toml) to `~/.photo-tidy/config.toml`.

## Usage

```bash
# 1. Train on what you've already sorted; prints precision / recall and rule conflicts
photo-tidy train

# 2. Dry run on a date range — writes ~/.photo-tidy/report.html, changes nothing
photo-tidy predict --since 2024-08-25 --until 2024-11-01
open ~/.photo-tidy/report.html

# 3. Add the photos to the albums
photo-tidy apply
```

Also worth opening after training: `~/.photo-tidy/train_errors.html` — the photos where the model disagrees with your past choices.

### Getting better over time

1. Go through **To Review**: drag real junk into your delete album, then delete the review *album* (not the photos).
2. Remove any mistakes from the delete album.
3. Retrain including the newly sorted period: `photo-tidy train --train-until 2024-11-01`.

### Useful options

| option | effect |
|---|---|
| `train --precision 0.98` | more conservative auto-adding |
| `train --disable-rule saved_image` | stop protecting saved images (repeatable for any rule) |
| `train --train-from / --train-until` | limit training to periods you actually reviewed |
| `predict --threshold 0.9` | override the auto-add threshold for one run |
| `apply --no-review` | only add confident junk |
| `--delete-album / --delete-prefix / --review-album / --work-dir` | override config per command |

## Roadmap

- [ ] Native macOS app (SwiftUI) with a swipe-to-confirm review screen
- [ ] Learn directly from review decisions instead of album edits
- [ ] Optional local vision-language model (e.g. via Ollama) for borderline photos
- [ ] Faster incremental runs on a schedule

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Tests run on any OS with a synthetic library: `pip install -e ".[test]" && pytest`.

## License

[MIT](LICENSE)
