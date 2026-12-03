# Photo Tidy for Mac (work in progress)

A native macOS app version of [photo-tidy](../README.md): finds blurry, dark, accidental and
duplicate photos, lets you go through them one by one (← keep, → delete), and frees the space.

- Uses only built-in Apple frameworks (PhotoKit, Vision, SwiftUI) — the app is a few MB.
- Only reads small previews, never downloads your full-size originals.
- Never deletes without asking; deleted photos go to *Recently Deleted* for 30 days.

## Build

Needs Xcode 16 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```bash
brew install xcodegen
cd macos
xcodegen            # creates PhotoTidy.xcodeproj from project.yml
open PhotoTidy.xcodeproj
```

Then press ⌘R in Xcode.

Press ⌘U to run the tests (in `PhotoTidyTests/`): they draw fake screenshots to check the
throwaway-screenshot rules end to end, and check how similar shots are grouped and ranked.

Tip: in the target's *Signing & Capabilities* tab, choose your (free) Personal Team. Otherwise
macOS may ask for Photos access again after every rebuild.
