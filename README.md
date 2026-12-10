# Hesti

[![PyPI](https://img.shields.io/pypi/v/photo-tidy)](https://pypi.org/project/photo-tidy/)
[![Python CI](https://github.com/WuXiang31/hesti/actions/workflows/ci.yml/badge.svg)](https://github.com/WuXiang31/hesti/actions/workflows/ci.yml)
[![Apple apps](https://github.com/WuXiang31/hesti/actions/workflows/apple.yml/badge.svg)](https://github.com/WuXiang31/hesti/actions/workflows/apple.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](https://github.com/WuXiang31/hesti/blob/main/LICENSE)
[![Platforms](https://img.shields.io/badge/platform-macOS%20%7C%20iOS-lightgrey)](#download)

**Clear out thousands of junk photos in minutes, without picking them one by one.**

*Named after Hestia, Greek goddess of the hearth: settlers carried one flame to a new home, not the whole fire. Hesti keeps the one photo worth carrying. (Formerly Photo Tidy; the command-line tool is still `photo-tidy`.)*

Hesti for Mac and iPhone finds blurry, dark and accidental shots, near-duplicate bursts and throwaway screenshots. It keeps the best shot of every group and lets you skim and delete the rest. Everything runs on your device.

On my own library of 17,000 photos it found 500 groups of similar shots; I cleared 7,000 photos and freed 50 GB.

**Website:** [wuxiang31.github.io/hesti](https://wuxiang31.github.io/hesti/) · [中文说明](https://github.com/WuXiang31/hesti/blob/main/README.zh-CN.md)

## Download

- **Mac** (macOS 15 or later): download the `.dmg` from [Releases](https://github.com/WuXiang31/hesti/releases/tag/mac-v1.0.0) and drag Hesti to Applications. The app isn't notarised yet, so the first time macOS blocks it: open **System Settings › Privacy & Security** and click **Open Anyway**.
- **iPhone** (iOS 18 or later): not on the App Store yet. You can build it from source with Xcode, see [macos/README.md](macos/README.md).
- **Command line** (Python, Mac): `pip install "photo-tidy[mac]"`, see [Command-line tool](#command-line-tool) below.

## What it finds

| | |
|---|---|
| **Similar shots** | Groups bursts and near-duplicates (perceptual hashes plus Apple Vision image embeddings) and keeps the best one to three by sharpness, exposure and faces. Click any photo to swap. |
| **Blurry or dark** | Pocket shots, black frames, finger-on-lens accidents. |
| **Throwaway screenshots** | Order numbers, verification codes, delivery and payment screens older than three weeks, read with on-device OCR (English and Chinese) and barcode detection. |
| **Not sure** | The ones it can't decide on: swipe left to keep, right to delete. |
| **Like photos you deleted** | Learns from what you keep and delete. On my library it ranks junk at 0.41 average precision, about 10× random. |

**Safe by design**

- Nothing is deleted until you confirm, and deleted photos stay in *Recently Deleted* for 30 days.
- Only small previews are read; your full-size photos are never downloaded, and nothing leaves your device.
- Videos are skipped. English and 简体中文, switchable in the app.

**On the Mac:** <kbd>Space</kbd> shows the photo under the pointer full size, <kbd>←</kbd> <kbd>→</kbd> move between photos (or keep / delete in *Not Sure*), <kbd>Return</kbd> switches keep / delete, <kbd>⌘Z</kbd> undoes.

## How it's built

- Swift and SwiftUI with Apple's own frameworks only (PhotoKit, Vision, ImageIO), so the app stays a few MB. The Mac and iPhone apps share one core for analysis, rules and learning.
- Tests use Swift Testing and draw fake screenshots to check the screenshot rules end to end. Build instructions are in [macos/README.md](macos/README.md).
- Built with Claude Code: I designed the features and checked every change, Claude wrote most of the code.

## Command-line tool

The original Python tool, for people comfortable with the terminal. It works through albums in Apple Photos and uses a CLIP model.

### Quick start

```bash
python3 -m venv ~/.photo-tidy-venv && source ~/.photo-tidy-venv/bin/activate
pip install "photo-tidy[mac]"    # first run also downloads the CLIP model (~600 MB)
```

(From source: `git clone https://github.com/WuXiang31/hesti.git && cd hesti && pip install -e ".[mac]"`.)

1. Give your terminal app **Full Disk Access** (System Settings → Privacy & Security), then restart it.
2. In Photos, make an album called **To Delete** and drag in a few hundred photos you don't want from a period you've gone through carefully. That's what photo-tidy learns from.
3. Run it:

```bash
photo-tidy run --since 2025-01-01     # the first day you have NOT sorted yet
```

That learns from your album, scores the newer photos, and puts the likely junk into a **To Review** album. In Photos, drag the real junk from **To Review** into **To Delete**. When you're done — or next month — just run:

```bash
photo-tidy run
```

It removes the finished review album (photos stay in your library), learns from what you chose, and queues up the photos taken since last time. Delete the contents of **To Delete** whenever you like.

Want different album names, thresholds or keep rules? Copy [`examples/config.toml`](https://github.com/WuXiang31/hesti/blob/main/examples/config.toml) to `~/.photo-tidy/config.toml` and edit it.

### How it works

| signal | source |
|---|---|
| Your past decisions | photos in albums whose name starts with your delete album's name are junk; photos you've reviewed and left alone are keepers |
| What the photo shows | [OpenCLIP](https://github.com/mlfoundations/open_clip) embedding + zero-shot prompts ("a photo of the floor", "a receipt", "a movie or TV screen"…) |
| Image quality | sharpness (whole frame and centre), brightness, contrast, dark fraction, Apple's aesthetic scores via [osxphotos](https://github.com/RhetTbull/osxphotos) |
| Context | time to neighbouring shots, perceptual-hash / CLIP similarity, near-duplicate groups and which shot is best |

A logistic regression and a gradient-boosted model are compared with day-grouped cross-validation (so bursts can't leak between folds); the better one, or their average, is kept. Thresholds are picked from out-of-fold predictions to hit a target precision.

**Safety nets on top of the model**

- **Keep rules** — favourites, edited photos, photos with a title/caption, photos in any other album, photos with a named person, and saved images (not from a camera, not screenshots) are never suggested. Each can be turned off; `train` tells you when a rule conflicts with your past choices.
- **Best of group** — in a group of near-duplicates, the best shot is always kept.
- **Deleting doesn't make it forget** — photos in *Recently Deleted* count as junk, and every junk photo is remembered in `~/.photo-tidy/history.sqlite`, so the model keeps learning after Photos empties the trash.
- **Stale-result guard** — `apply` refuses a prediction made with an older model or one that was already applied.
- **Leak warning** — if accuracy comes out suspiciously high (≥ 0.98), `train` warns you: that usually means something other than the photo gives the answer away.

### Commands

| command | what it does |
|---|---|
| `photo-tidy run` | the routine: finish last review → learn → score new photos → add to the review album |
| `photo-tidy train` | train and print a report (accuracy, keep-rule conflicts, per-month accuracy) |
| `photo-tidy predict [--since D] [--until D]` | score a date range and write `~/.photo-tidy/report.html`; changes nothing |
| `photo-tidy apply [--review-only] [--min-prob P]` | add the last prediction to albums |
| `photo-tidy suspects [--top N]` | put photos the model thinks you *missed* during review into the review album — the fastest way to clean up your labels |
| `photo-tidy extract` | pre-compute image features |

Useful options: `train --precision 0.95` (more conservative), `--disable-rule saved_image` (repeatable, also on `predict`), `train --train-from/--train-until`, `--delete-album/--review-album/--work-dir/--library`.

### Reading the training report

- **average precision** — how well the model ranks your junk above your keepers. Compare it with each month's junk share: a model that guesses at random scores about the junk share.
- **A month with much lower precision** usually means mixed criteria (e.g. you also deleted ordinary-looking photos you just didn't want) or photos you didn't actually review.
- **A rule conflict** (`← conflicts with your past choices`) means you often deleted photos that rule protects.
- `train_errors.html` shows where the model disagrees with you. Many of the "model says junk, you kept it" photos are junk you missed — `photo-tidy suspects` puts them in front of you.

### Troubleshooting

| symptom | fix |
|---|---|
| `Could not get path to photo library database` | give your terminal app Full Disk Access and restart it, or set `library = "…/X.photoslibrary"` in the config |
| `Not authorised to send Apple events to Photos (-1743)` | run `tccutil reset AppleEvents "$__CFBundleIdentifier"` then `osascript -e 'tell application "Photos" to count albums'` in the same terminal and click OK |
| Photos asks to confirm adding photos | expected once per `apply`; click Apply |
| Your movie stills / screen photos keep getting suggested | put them in their own album — photos in other albums are kept |
| A trip album you *do* want to cull | `photo-tidy predict --since … --until … --disable-rule in_other_album` |

## Roadmap

- [x] Native Mac app (SwiftUI + PhotoKit + Vision)
- [x] Publish the command-line tool to PyPI
- [x] iPhone app, being tested with friends
- [ ] TestFlight / App Store
- [ ] Videos
- [ ] Learn which shot you prefer in a group of similar shots
- [ ] Optional local vision-language model for borderline photos

## Contributing

See [CONTRIBUTING.md](https://github.com/WuXiang31/hesti/blob/main/CONTRIBUTING.md). Tests run on any OS with a synthetic library: `pip install -e ".[test]" && pytest`.

## License

[MIT](https://github.com/WuXiang31/hesti/blob/main/LICENSE)
