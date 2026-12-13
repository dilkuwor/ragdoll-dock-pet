# April 🐾

April is a ragdoll cat who lives on top of your macOS Dock.

## Build and run
    ./build.sh --run        # builds build/April.app and launches it

To keep her around, drag `build/April.app` into /Applications and turn on **Open at Login** in her menu.

## What she does
- Walks and runs along the Dock, sits, blinks, grooms, washes her face, turns round to watch your screen,
  loafs, naps (with z's) and does a big stretch when she wakes up.
- Has an energy level: she gets sleepy after running around, and late at night.
- **Hover** over her to pet her: she purrs and hearts float up.
- **Click** her to make her meow; **double-click** for zoomies; clicking a sleeping April wakes her.
- When you come back (Mac wakes, screen unlocks, or you return after 5+ minutes away) she sits, waves her paw
  and says "Hi Mom!" or "Hi Dad!" (pick under **She Calls Me** in her menu; **Say Hi** tries it now).
- Wiggle the cursor near the Dock and she may run over to chase it.
- Menu bar icon: make her walk, run, sit, groom, nap or wake up, change her size, pause, open at login.

## Fitting the Dock exactly
Without permission she estimates the Dock's width from its settings. For a perfect fit, choose
**Fit to Dock Exactly…** in her menu and allow April under System Settings → Privacy & Security → Accessibility.

## Sprites
`tools/extract_frames.py` cuts the sprite sheets into the frames in `Resources/frames`
(needs Pillow, NumPy and SciPy):

    python3 tools/extract_frames.py "Fluffy Blue-Eyed Cat Sprite Sheet.png" fixed_greeting_clean.png Resources/frames

Rows of the first sheet: sit, walk, run, sitdown, groom, liedown, sleep, stretch. The wave comes from the last
row of the second sheet.
