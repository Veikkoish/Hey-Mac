# Build the shell

A miniature iMac G4 that holds an iPhone as its screen. Thirteen printed parts,
from [hardware/Exports](../hardware/Exports).

![The thirteen parts with their sizes](hardware/parts.png)

**How sure this is:** sizes and fits below are measured from the STL files. Lines
marked **check** are inferred from the shapes or from the
[closing animation](../hardware/Renders/closing.mp4), and need confirming on a
real build before anyone else relies on them.

## Which iPhone fits

The pocket is 144.2 × 71.8 mm and about 8 mm deep. That is an iPhone X or XS
without a case (143.6 × 70.9 × 7.7 mm). An iPhone 11 Pro (144.0 × 71.4 × 8.1 mm)
would leave 0.1 mm on each side, so don't count on it. Others don't fit.

The app needs iOS 18.6, and an iPhone X stops at iOS 16. **So use an iPhone XS.**

Any other iPhone works in a regular stand. Pick “On a regular stand” in setup.

## Parts

| Part | Job | Suggested finish |
|---|---|---|
| Base-B | Bottom plate, with screw posts and the cable opening | White |
| Base-T | Dome | White, sanded |
| Base-attach | Neck that turns in the dome | Chrome or silver |
| Rot-Disc | Holds the neck in the dome from below **(check)** | Any, hidden |
| Arm-left, Arm-right | Two halves of the arm | Chrome or silver |
| bolt, nut (two of each, **check**) | Pivots at both ends of the arm | Chrome or silver |
| Disp-attach | Joins the arm to the screen, tilts | Chrome or silver |
| Disp-back | Holds the phone, with a round recess for a thin wireless charger **(check)** | White |
| Disp-front | Bezel | White |
| Disp-ring | Rim around the bezel | Clear |

Printed solid it is about 185 cm³ of plastic, so roughly 230 g of PLA at most,
and much less with normal infill.

## Printing

No tested print profile exists yet. These are starting points for a 0.4 mm
nozzle:

- 0.12–0.16 mm layers for the dome, arm and bezel, since their curves show every
  layer. 0.2 mm for the rest.
- Dome upright on its rim, plate flat, screen parts face down.
- Arm halves with the open side up and supports in the round ends.
- Bolts lying down are stronger, standing up they are rounder. Print a bolt and nut
  first and try the thread before printing the arm.

## You also need

- An iPhone XS, and its cable or a flat wireless charger for the recess.
- Small self-tapping screws for the four posts in the base and the holes around
  the screen back. **Measure the holes first (check).**
- Sandpaper from 240 to 1000, filler primer, gloss white and chrome paint. Or print
  in white and silver and skip painting.

## Putting it together

1. Dry-fit everything before painting. Paint adds about 0.1 mm to each side.
2. Put the neck (Base-attach) through the hole in the dome, and lock it from below
   with Rot-Disc so that it still turns.
3. Lead the charging cable in through the base, up the neck and into one arm half.
4. Close the arm halves around the neck and Disp-attach. Push a bolt through each end
   and tighten its nut with a coin or a flat screwdriver until the arm holds the
   phone's weight but still moves. The pins in both joints limit the travel.
5. Fix Disp-attach to the screen back.
6. Screw the dome to the bottom plate.
7. Do the app's setup with the phone still in your hand, choose **In the printed iMac**,
   then put the phone in and close the bezel and rim over it.

## Before you leave it on

- The app keeps the screen on. Feel the phone after an hour. If it's hot rather
  than warm, use a cable instead of wireless charging.
- Go through [the mounted device checks](MOUNTED_DEVICE_CHECKS.md).

## Changing the parts

The source is `hardware/mac.blend`. After exporting new STL files, redraw the
picture above with `python3 docs/hardware/draw_parts.py`.
