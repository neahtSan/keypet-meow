# KeyPet log

## 2026-12-02

**GIF pet**
- Animated GIFs now play. Frames are decoded with CGImageSource, using each frame's own delay (default 0.1s, minimum 0.02s).
- Solid backdrops are removed. A flood fill from the border clears any colour that touches the edge, so a GIF on black looks cut out.
- Frames are cropped to the union of their bounding boxes, so the pet and the counter sit centred.
- The animation plays only while typing and freezes 0.6s after the last key (`Counter.typing`).

**App icon**
- `icon.png` is the new logo. `build.sh` turns it into `KeyPet.icns`. If the Dock keeps the old one, run `killall Dock`.

**Daily stats (SQLite)**
- Every key press adds one to today's row in `~/.keypet/keypet.sqlite`, table `days(day 'yyyy-MM-dd' local, n)`. It runs in WAL mode with `synchronous=NORMAL`.
- Settings has a new "สถิติ" section with three views:
  - daily: 14 days;
  - weekly: 12 weeks, starting Monday;
  - monthly: 12 months.
- Each view shows a Swift Charts bar chart plus the total for the current period.
- Stats start from today. The older lifetime count (`count` in UserDefaults) has no dates, so it was not imported.
- The settings window is now 700x560.

**Resize**
- Scroll or pinch on the pet to resize it, within 50 to 220, the same range as the slider. The size is saved.
- Hovering over the pet shows −/+ buttons in the top-right corner, 20pt per click, so first-time users can find resizing. The panel resizes around its top-right corner, so the buttons stay under the cursor. DragHost lets clicks in that corner through to SwiftUI; everywhere else still drags.

**Typing speed**
- While typing, a live WPM shows next to the counter: key presses in the last 3s, with 5 presses counted as one word. Below 40 WPM it shows 🐢 in green, 40 to 79 shows 🐇 in orange, and 80 and up shows 🔥 in red. It hides 0.6s after the last key.
- WPM has its own line under the counter, and keeps its space while hidden so the pet doesn't jump. The counter now reads `1,234 KEYS`.

**Skins**
- Saved image sets live in `~/.keypet/skins/<name>/` (`pet.png`, plus `pet-press.png` if the set has one).
- Settings has a "ชุดที่บันทึกไว้" section where you can switch sets, save the current images under a name, and delete a set.
- Picking or clearing an image by hand marks the set as unsaved.
- Two sets so far:
  - `aemeath`: the brainrot GIF.
  - `pwee`: pointing (`pwee-order`) when idle, megaphone (`pwee-order-sud`, was `pwee-fighting`) on a key press.
- pwee is the active set now.

**โหด press mode (`Anim.boss`, now the active mode)**
- On each press, the pet zooms to 1.22x, tilts ±12°, and glows red.
- A red bubble above the pet yells at you based on how you type:
  - stopped: "หยุดทำไม?!";
  - under 40 WPM: "เต่ายังเร็วกว่า!";
  - 40 to 79 WPM: "ได้แค่นี้?!";
  - 80 WPM and up: "ไฟลุกแล้ว! อีก!".
- The line changes every 15 presses.
- The panel is 35pt taller to fit the bubble.
- You can edit the yell lines in Settings, under "คำด่าโหมดโหด". There is one field per speed tier, with lines separated by commas, and a reset button. They are saved in UserDefaults `yells`.

**Public repo prep**
- The folder is now its own git repo (`git init`, nothing committed yet). `.gitignore` covers `KeyPet.app/`, `KeyPet.iconset/` and `.DS_Store`.
- Added `README.md` (install, Input Monitoring, usage, data, uninstall) and an MIT `LICENSE`.
- `./build.sh dmg` packs `KeyPet.dmg` with a styled drag-to-Applications window: 600x400, cream-to-blue background with the title, an orange paw-print trail pointing from the app to Applications, and first-launch hints at the bottom. The background is `assets/dmg-background.tiff` (1x plus 2x for Retina), drawn by `assets/dmg-background.py`. Finder AppleScript sets the layout, so the first run asks to let Terminal control Finder. It is ignored by git, so upload it to a GitHub Release. It isn't notarized, so the README explains Open Anyway and `xattr`.
- `./build.sh install` builds, replaces `/Applications/KeyPet.app`, and opens it.

**Ships with pwee only**
- `assets/skins/pwee/` holds the pwee images, shrunk to 512px (about 300K each). `build.sh` copies only that folder into `KeyPet.app/Contents/Resources/skins/`. aemeath stays local in `~/.keypet/skins` and is never bundled.
- On a fresh install (no `~/.keypet/pet.png` and no `skin` default yet), the app copies pwee into `~/.keypet/skins/pwee` and makes it the active pet. Existing users are untouched. Tested with a throwaway bundle id and an empty home folder.
- The built-in dango drawing is gone. pwee is now the default pet: any slot without its own image falls back to the bundled pwee image, and "ใช้ค่าเริ่มต้น" in Settings goes back to pwee.
- Repo: https://github.com/neahtSan/keypet-meow, branch `feat/pilot`.

**Ideas, not done**
- Days with no presses are missing from the chart, not shown as 0.
- The chart re-queries on every press. Throttle it if that ever feels slow.
- Notarizing the dmg needs a paid Apple Developer account ($99/yr). That would remove the Gatekeeper step.
