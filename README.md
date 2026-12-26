# Reading ruler (band) for KOReader

A Kindle-style reading ruler: a movable, undimmed band of book lines with the rest of the page faded behind a white or black layer. The header and footer stay untouched.

The band is measured in **book lines**, not pixels. By default it shows **3 lines**; you can set it to **2–7 lines**.

## Installation

1. Download **`readingrulerband.koplugin.zip`** from the [Releases](../../releases) page — not the automatically generated **Source code (zip)** archive. The source archive's top-level folder is named after the repository and tag; the plugin zip's folder is already named `readingrulerband.koplugin`.
2. Extract it into KOReader's `plugins` directory. On a PocketBook this is usually `applications/koreader/plugins/`.
3. Make sure the resulting folder is `plugins/readingrulerband.koplugin/` and contains `_meta.lua` and `main.lua` directly. Avoid a nested `readingrulerband.koplugin/readingrulerband.koplugin/` folder.
4. Restart KOReader.

If you already use the line-based Reading Ruler plugin, disable it while using this one so the two overlays do not stack.

## Enabling it

1. Open a reflowable book (EPUB, FB2, TXT, etc.) in normal page mode.
2. Open the KOReader reader menu.
3. Open **Reading ruler (band)**.
4. Tap **Enable reading ruler**.

The setting is saved in KOReader's reader settings and stays enabled for supported books.

## Menu settings

| Setting | What it does |
| --- | --- |
| **Enable reading ruler** | Turns the band and layer on or off. |
| **Band height** | Number of book lines in the band: **2–7**, default **3**. |
| **Dimming of other lines** | Strength of the layer outside the band: **0–100%**, default **50%**. `0%` changes nothing; `100%` hides the other lines. |
| **Color outside the band** | **White** (default) fades lines toward white; **Black** darkens them. |
| **Tap outside the band to move forward** | Master tap-movement switch, enabled by default. When on, taps outside the band move it forward unless backward tapping is also enabled and the tap is above the band. When off, tapping never moves the ruler and **Tap above the band to move backward** is automatically unchecked and disabled. |
| **Tap above the band to move backward** | Enabled by default, but available only while **Tap outside the band to move forward** is on. When on, tapping above moves backward and tapping below moves forward. When off (with forward tapping still on), tapping anywhere outside the band—above or below—moves forward. |
| **Page and volume buttons move the band** | Enabled by default. While the ruler is active, previous/next hardware keys move the band instead of turning pages. |
| **Button step** | **One band** (default) or **one line** per key press/tap. |

## Moving the band

Tap behavior has three states:

| Forward tap | Backward tap | Tap below the band | Tap above the band |
| --- | --- | --- | --- |
| On | Off | Moves forward | Moves forward |
| On | On | Moves forward | Moves backward |
| Off | Automatically off | Does nothing | Does nothing |

- Turning **Tap outside the band to move forward** off automatically unchecks and disables **Tap above the band to move backward**. Turning forward tapping back on leaves backward tapping off until you enable it again.
- **Tap inside the band:** does nothing (it does not turn the page).
- **Tap in KOReader's menu zones:** still opens the KOReader menu normally.
- Taps that move the band use the current **Button step** and wrap to the adjacent page at the page edges, just like the hardware keys. For backward page movement, the band lands on the last full band at the bottom.
- With backward tapping off, use the previous-page/volume-up key or a swipe to go back.
- **Hardware previous/next keys:** move the band by the current **Button step**. On PocketBook these are the page keys; on Android the volume keys are mapped to page back/forward. The keys return to normal page turning when the ruler is disabled or when **Page and volume buttons move the band** is unchecked.
- **Page-edge wrapping** (when that tap direction or the hardware keys are enabled):
  - Moving below the last band turns to the next page and places the band at the top.
  - Moving above the first band turns to the previous page and places the band at the bottom, on the last full band.
- **Short final lines:** when fewer lines remain than the band height, the band shrinks to cover just the remaining lines instead of skipping them. The next step turns the page.
- **Normal page turns:** going forward to a new page puts the band at the top; going backward puts it at the bottom, including turns made with swipes or a table of contents jump.
- **Backward steps at the top:** stepping up clamps on the first band before turning to the previous page.

Line detection probes both the top and bottom of each page at left, centre, and right, so a short first or last line is not dropped. The page footer height is not used to filter lines, which keeps the last line detectable; only the drawn layer is clipped above the footer and below the page header.

## Supported documents

- **Supported:** reflowable books rendered by crengine (EPUB, FB2, TXT, and similar formats), in single-page **page mode**.
- **Not supported:** PDF, DjVu, CBZ/image documents, continuous/scroll mode, and two-page view. Trying to enable the ruler in these cases shows a short notification. (The menu entry can still be seen; the ruler stays inactive.)

## Notes and limitations

- Taps on links and footnote markers are passed to KOReader first, so footnote popups, link boxes, larger tap areas, and link-related settings keep working while the ruler is active. Other body taps are still consumed by the ruler; use long-press or the KOReader menu for highlights and dictionary lookups.
- Hardware control depends on KOReader reporting the buttons as page-back/forward keys. If a device sends separate, unmapped volume keycodes, those keys will not move the band.
- Header and footer are never dimmed. Full-height layer drawing is clipped to the area below the page header and above the visible KOReader footer.
- Two-page mode is intentionally disabled rather than trying to align a band across both pages.

## Battery and performance

- The plugin has no timers, polling loops, or background tasks. While you are not turning pages or moving the band, it does no work.
- Line layout is cached and rebuilt only when the page, text layout, or relevant screen geometry changes. Moving the band within a page does not re-read the page text.
- Footer updates (clock, battery, etc.) only trigger work when the footer height actually changes. Otherwise the cached layout is reused without a repaint.
- Stepping the band within a page repaints only the strip between the old and new band positions instead of the whole screen. Page turns, enable/disable, and settings changes still repaint normally.
- Each new page runs five quick text-selection probes (top and bottom, left/centre/right) so short first and last lines are not missed. This happens once per page layout, not on every band step or repaint.

## Development

Files:

- `_meta.lua` — plugin metadata shown in KOReader.
- `main.lua` — reader events, line collection, painting, menu, tap/key handling.
- `lib/band.lua` — dependency-free geometry for line grouping, band bounds, dim areas, and movement.
- `tests/test_band.lua` — pure Lua checks for line grouping and band geometry.

Run the geometry checks from this folder with Lua or LuaJIT:

```sh
lua tests/test_band.lua
```

The release workflow in `.github/workflows/release.yml` packages this repository on any pushed tag and attaches `readingrulerband.koplugin.zip` to a GitHub release. Push a tag such as:

```sh
git tag v1.0.0
git push origin v1.0.0
```

You can also publish an existing tag without creating a new one: open the repository's **Actions → Release KOReader plugin → Run workflow** and enter the tag name.

The workflow zip always contains a top-level folder named `readingrulerband.koplugin`. GitHub's automatic **Source code (zip)** archive is separate and cannot be renamed by the workflow.

For the workflow to run, this folder must be the root of its GitHub repository so `.github/workflows/release.yml` is at the repository root.
