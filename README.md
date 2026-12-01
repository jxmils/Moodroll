# Moodroll

Find the photos in your camera roll that fit your feed.

1. **Collect the look.** Paste a Pinterest board or pin link (or a `pin.it` share link), an Are.na channel,
   any web page, or add screenshots from Photos.
2. **Find your matches.** Moodroll reads the board's colours, light and subjects, then ranks your own photos
   by how well they fit. It suggests a post of the best few, skipping bursts and retakes.
3. **Pick.** Pick and order up to 20 photos, preview them on a 3:4 profile grid and optionally nudge their colours
   toward the board. At the end Moodroll asks whether to save fresh copies to Photos: they are dated now and put in
   a "Moodroll" album, so they sit at the top of the camera roll (and Instagram's picker) when it's time to post.

Everything runs on the phone. Photos are never uploaded; links are read from public pages only.

## How matching works

Each picture gets a signature (`Moodroll/Model/ImageSignature.swift`):

- **Palette:** five dominant colours, k-means in CIE Lab.
- **Tone:** brightness, contrast, saturation, warmth, tint and lifted blacks.
- **Subject:** Vision's image feature print.
- **Quality:** Vision's iOS 18 aesthetics score, which also flags screenshots, receipts and documents so they
  are left out.

A board's profile (`Aesthetic.swift`) is the spread of its pictures. A photo scores on palette distance, tone
z-scores against that spread, and feature-print distance relative to how alike the board's own pictures are.
One slider moves weight between "colour and light" and "also the subject".

On five public Are.na channels with different looks (beige, black-and-white film, night, Danish pastel, dark
academia), a board of 8 images ranks its channel's held-out images above the other channels' with a mean AUC
of 0.955 at the default setting. Re-run it with `Tools/calibrate.sh`.

"Match the look" (`LookTransfer.swift`) adjusts exposure, contrast, saturation, warmth/tint and black level with
Core Image. It never repaints content, and the original photos are not changed.

## Build and check

Open `Moodroll.xcodeproj`, pick your team, run on an iPhone with iOS 18 or later. The bundle id prefix is the
`MOODROLL_ID_PREFIX` build setting (default `com.jasonmiller`).

- `Tools/check.sh`: type-checks the app against the iOS SDK, lints the project, runs the self-test (85 checks:
  colour maths, link parsing, ranking, de-duplication, grading, storage, the whole app flow on a sample library)
  and renders the screens to `build/check/*.png`. Works with only the Command Line Tools.
- `Tools/live-import.sh`: imports from real Pinterest, Are.na and web links.
- `Tools/calibrate.sh`: the real-image matching test above.
- CI (`.github/workflows/ios.yml`) runs the checks and builds for iPhone and the Simulator with Xcode 26, then
  publishes logs and renders to the `ci-results` branch. On `main` it then signs and uploads to TestFlight once
  the Apple secrets are added; see [docs/testflight.md](docs/testflight.md).

Not verified without a phone: PhotoKit scanning speed on a large library, and saving copies into the album.
