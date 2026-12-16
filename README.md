# LAVA Studio

A native macOS study app for Longhi Academy of Visual Arts. Drop references in once, then study by mode with a timer and the Notan & Color breakdowns. Runs fully offline.

## Build and run

```sh
./scripts/build.sh
open "build/LAVA Studio.app"
```

Requires macOS 14+ and Xcode (or the Command Line Tools). Tests: `swift test --disable-sandbox`.

## How it works

- **Library.** Link the folders you already use (sidebar › Link a Folder, or drop a folder on the window). They are watched with FSEvents, so new images are picked up while the app is open, and every launch rescans. Single images, or images dragged from a browser, are copied into `~/Pictures/LAVA Inbox`, which is also watched, so you can drop files there from Finder too.
- **Auto-sorting.** Each image is sorted into Heads, Figure, Landscape & City, Animation or Creature on device with Apple Vision (face rectangles with yaw, human body pose, human rectangles and scene classification), plus a flat-color measure for animation. Sub-tags include Front / Three-quarter / Profile / Lost profile / Back of head, Standing / Seated, City / Landscape / Water, Artwork. Two settings, as sliders at the top of **Not Used**, hide images automatically and re-sort the library as soon as they change: **Back view** hides heads turned at least a chosen angle (head turn is estimated from the face's yaw, or with no face from which of nose, eyes, ears, neck and shoulders Vision sees: about 90° profile, 135° lost profile, 180° back of the head; default 120°, or Off); full figures seen from behind stay in Figure. **Similar images** (Off, then near-identical only up to loosely alike) compares Apple Vision image feature prints, cached in Application Support/LAVA Studio/Prints; in each set of similar images the best copy stays (one you sorted by hand, else the largest, else the oldest) and the others go to Not Used tagged Duplicate. Each image is compared directly with the copies kept, never through a chain. Right-click a duplicate for Show Kept Copy in Finder; moving it to a group by hand brings it back. **Not Used** has a filter (All · Back view · Duplicate · Other) and no drop banner; anything can be flagged by hand with a reason from the right-click menu or the selection bar (Not Used ▸ Back view / Duplicate / Other). When the rules change, auto-sorted images are sorted again in the background. Low-confidence results wait in **Needs a Look**. Any image can be moved by right-click; manual choices are never overwritten.
- **Sorting by hand.** Quick Sort (sidebar, Library toolbar or Needs a Look) shows one image at a time: 1 Heads, 2 Figure, 3 Landscape & City, 4 Animation, 5 Creature, 0 Not used, → or Return keeps the guess, ← goes back. In any grid, ⌘-click or Shift-click selects several and the bar at the bottom moves them together.
- **Study.** Pick a mode, time per reference and how many. Sessions pick random references from that mode. You can combine groups. Each finished session (20 s or more) goes in the Log with every reference shown and the time spent on each; click one to analyze it. When a session ends you can add photos of your work (drop them, choose files, or take one with your iPhone through Continuity Camera); you can add or remove photos later from the Log. Keys: Space pause, ← → previous/next, Q squint (with a strength slider), V value, G grid, M mirror, L plumb line (drag it, double-click to centre), H hide controls, Esc end.
- **Breakdowns.** Notan (Original light plus six redesigns: light focal, dark focal, dark left, dark right, grounded, diagonal), Values (2–6 Munsell value steps) and Simplify (strength, detail, optional color families). Click any image to read its color: Munsell notation, value, chroma and a spectral mix from your own paints. Paint (P) shows any breakdown in colors mixed from your paints; B&W (B) and Flip (F) apply to both panels; zoom stays locked between the original and the breakdown. Export (⌘E) saves a PNG of the breakdown. Analyzing is not logged.
- **Artists I Admire.** A catalog of artists with tags, a note on what you admire, a star, and an optional folder of their work shown as a gallery. Filter by tag or search.

## Where things live

- Library, log and settings: `~/Library/Application Support/LAVA Studio/library.json`
- Thumbnails and saved studies: same folder, `Thumbnails/` and `Studies/`
- Dropped images: `~/Pictures/LAVA Inbox`
- Artists: `~/Library/Application Support/LAVA Studio/artists.json`

## Credits

The notan and color math is a Swift port of the earlier Notan Studio (engine.js, color-design.js, color-simplify.js, shape-smoothing.js, color-breakdown.js, munsell-match.js). Paint mixing runs the bundled spectral.js 3.0.0 (MIT, see `Resources/spectral-LICENSE.txt`) in JavaScriptCore, with the Gamblin / Winsor & Newton catalog snapshot. Munsell renotation data: RIT Munsell Color Science Laboratory `real.dat`.

## Data

Everything stays on this Mac in `~/Library/Application Support/LAVA Studio`: `library.json` (plain JSON: folders, references, the session log, your paints) and `Studies/Photos/` (JPEG copies of photos of your work, referred to by file name only). The format is kept simple and portable so a future mobile version can read it.

