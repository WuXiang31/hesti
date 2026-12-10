# App Store listing

Everything App Store Connect asks for, kept in the repo so it's reviewed like code.
The layout is the one [fastlane deliver](https://docs.fastlane.tools/actions/deliver/) uses, so
it can be uploaded with `fastlane deliver` later, or pasted in by hand.

- `metadata/en-US/`, `metadata/zh-Hans/`: name (30), subtitle (30), promotional text (170),
  keywords (100, comma-separated, no spaces after commas), description (4000), URLs.
- `metadata/review_information/notes.txt`: notes for App Review.
- `screenshots/`: 6.9" iPhone screenshots, 1320 × 2868.

## Answers for App Store Connect

| Question | Answer |
|---|---|
| Category | Photo & Video (secondary: Utilities) |
| Age rating | 4+ (no objectionable content) |
| App Privacy | Data Not Collected |
| Uses encryption | No (`ITSAppUsesNonExemptEncryption` is false) |
| Price | Free |
| Sign-in required | No |
| Content rights | No third-party content |
