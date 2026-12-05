# Photo Tidy for Mac and iPhone

Native Mac and iPhone apps for [Photo Tidy](../README.md): find blurry, dark, accidental and
duplicate photos and throwaway screenshots, keep the best of each group, and free the space.
The two apps share one core (`PhotoTidy/Analysis`, `Model`, `Photos`); only the screens differ.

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

Choose the **PhotoTidy** scheme for the Mac app or **PhotoTidyiOS** for iPhone, then press ⌘R.

To run the iPhone app on your own phone with a free Apple ID: in the PhotoTidyiOS target's
*Signing & Capabilities*, pick your Personal Team (or set `DEVELOPMENT_TEAM` in `project.yml`),
plug in the phone, and on the phone allow the developer under *Settings › General › VPN & Device
Management*. Free provisioning lasts 7 days.

Press ⌘U to run the tests (in `PhotoTidyTests/`): they draw fake screenshots to check the
throwaway-screenshot rules end to end, and check how similar shots are grouped and ranked.

Tip: in the target's *Signing & Capabilities* tab, choose your (free) Personal Team. Otherwise
macOS may ask for Photos access again after every rebuild.

## Release (Mac)

```bash
cd macos && ./scripts/make-dmg.sh      # needs: brew install create-dmg
```

Then create a GitHub release tagged `mac-vX.Y.Z` with the `.dmg` from `build/release/`. Use the
`mac-` prefix: `v*` tags publish the Python tool to PyPI.
