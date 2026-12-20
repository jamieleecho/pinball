# Lost World Pinball — Development Guide

## What this is

A CoCo 3 remake of Tandy's 1983 MC-10 game *Lost World Pinball*, built on a
copy of the [DynoSprite](https://github.com/richard42/dynosprite) engine (taken
from the `space-bandits` fork of it, which is the sibling project next door).

The original manual is the specification for the rules; the archived screenshot
of the real table is the specification for the layout. Both are summarised in
`README.md`.

## Hardware budget

- **CPU:** 6809 at 1.79 MHz (6309 build is ~29% faster)
- **Screen:** 320x200, 16 colours from 64, double buffered
- **Frame rate:** about 30 Hz in play, two video fields a tick. That is not a
  setting -- the engine runs as fast as the work allows -- and the physics
  constants are quoted per tick, so the rate is a unit rather than a finish.
  See "The frame budget" below.
- **Sound:** CPU-driven 6-bit DAC at 2 kHz

## Build

```sh
./coco-dev make all [RELEASE=1] [CPU=6309]
scripts/gen-assets.py --preview      # regenerate every asset
scripts/playtest.sh 240              # headless MAME run with screenshots
```

`./coco-dev` runs a command inside the `jamieleecho/coco-dev` image with the
project mounted at `/work`. It adds a TTY only when stdin really is one, so it
works from a script.

## The table is generated, not drawn

`scripts/table_spec.py` is the single source of truth: palette, playfield
outline, every target's bounding box, the flipper pivots, the drain, and the
layout of the right-hand panel. From it, `scripts/gen-assets.py` produces

- `game/tiles/01-table.png` — the tileset image, which *is* the artwork; the
  build extracts unique 16x16 tiles from it and derives the tilemap
- `game/objects/table_data.h` — the collision grid and lookup tables, plus the
  panel positions (`SCORE_DIGIT_Y`, `PANEL_TONGUE_X`, …). The read-outs are
  sprites drawn over artwork drawn from the same constants, so placing them
  from anywhere else is how a digit ends up sitting off its board
- `game/levels/01-table.json` — the level descriptor and its object list
- `game/sprites/*` — every sprite sheet and descriptor
- `game/images/*`, `game/sounds/*` — splash screens and effects

Never hand-edit anything under `game/` except the `.c`/`.h` files. Change the
spec and regenerate, so the picture and the physics cannot drift apart.

### The splash screens

The menu backdrop and the level loading screen are both `art/boxart.jpg`, the
1983 cassette cover, reduced by `coco_reduce()` to sixteen of the CoCo 3's
sixty-four colours and Floyd-Steinberg dithered. Three things about that are
worth keeping in mind:

- **The palette is chosen before the dither.** Maximum-coverage quantisation
  picks a spread of colours, each is snapped into the hardware's gamut, and
  only then is the picture dithered onto what survives. Quantising to arbitrary
  RGB and snapping afterwards moves every colour after its error has already
  been diffused, and the banding shows.
- **Splash images carry their own palette**, so they are not limited to the
  table's sixteen. `build-images.py` also picks the loader's text and progress
  bar colours out of that palette, which is why black and two bright inks are
  reserved before the picture gets a say.
- **A dithered photograph is expensive to load.** It barely compresses, and it
  comes off the emulated floppy at roughly a kilobyte a second, so every
  kilobyte is another second of black screen before the menu appears.

  The lever that pays is `BLACK_FLOOR`: everything darker than it becomes true
  black *before* the dither. Dithering near-black into near-black buys no
  detail the eye can find, it makes text drawn over it unreadable, and noise is
  the one thing that will not compress. The two pictures together come to
  19.4KB with no floor, 16.8KB at 32, and 14.2KB at 64.

  32 is where it sits, and it is nearly free: the night sky behind the logo was
  already darker than that, so the grain goes and the ridge, the ferns and the
  grass all stay. Past that the floor starts eating the picture rather than the
  noise -- 64 costs the ridge and most of the foreground, and by 112 there is
  little left but the logo.

  Dropping the dither altogether roughly halves the file again, but only if the
  palette is chosen to suit: maximum coverage picks colours for error diffusion
  to blend, and used flat it drops the dinosaurs into a black blob. Median cut
  picks colours the picture actually contains and comes out looking like a
  poster rather than a photograph. It was tried and not taken.

### The collision grid

The playfield is diced into 4x4 pixel cells, one byte each: the top three bits
are the kind of surface (wall, power strip, plunger, mark, bumper, scenery,
slingshot) and the low five bits index a table of 32 unit normals. Normals are
computed at generation time from the *free space* around each solid cell, so
curved walls get sensible normals without anyone writing them down.

The ball therefore needs one array lookup to know both how to bounce and what
to score. Which *instance* was hit is resolved afterwards by scanning a short
table of bounding boxes, which only happens on a scoring hit.

**The kind field is full.** Three bits, and all eight values are spoken for
(empty plus seven surfaces). A new kind of surface means retiring one, or
stealing a bit from the direction field and halving the resolution of every
normal from 32 directions to 16. That is why the launch lane's one-way gate is
a coordinate test in `01-ball.c` rather than a cell kind: it was not worth a
bit.

The tileset is likewise on a budget. The artwork currently needs 144 unique
16x16 tiles; tilemap entries are bytes, so the hard ceiling is 255. Detail
costs tiles, and large flat areas cost none.

## Fixed point, and why the arithmetic looks odd

Velocities are 8.8 fixed point. Normals are scaled by 32. CMOC's `int` is
16-bit and there is no 32-bit intermediate, so every product has to be shifted
into range *before* it is taken:

```c
static int dotNormal(int vx, int vy, signed char nx, signed char ny) {
    return (((vx >> 2) * nx) >> 3) + (((vy >> 2) * ny) >> 3);
}
```

Positions are **not** 8.8: 208 rows x 256 overflows a signed 16-bit int. Whole
pixels live in the object's `globalX`/`globalY` (which the engine needs anyway)
and only the fraction is kept in object state — see `addPos()` in
`game/objects/01-ball.c`.

## Engine facts worth knowing

- **Object state size must not be understated.** `DynospriteObject_DataSize` in
  each object's header allocates the state block; the engine packs them back to
  back, so one byte of overrun corrupts the *next* object's state. The first
  byte of an object's state is its sprite index, which makes the symptom look
  bizarre (an object silently drawing itself as something else).
- **Objects initialise before the level does** (`engine/loader.asm` calls
  `Obj_Init_CurrentObjectTable` well before the level's `Init`), so game setup
  belongs in the ball's `Init`, and the level's `Init` must not undo it.
- **`UserGlobals`'s first byte is cleared by the menu** each time a level is
  launched, which is a free "new game" signal. Anything that must outlive that
  (the high score) is guarded by a magic number instead.
- **`GameGlobals` must fit in 32 bytes**, because that is all `UserGlobals` is
  (`engine/globals.asm`). It is currently about 20. Nothing checks this, and
  overflowing it would walk into the music engine's state.
- **The keyboard matrix is rescanned every frame** into `Input_KeyMatrix[8]`,
  which is what `keyDown()` reads. The joystick emulation cannot report two
  keys at once, and a pinball game needs both flippers.
- **One object type per C file.** Multiple behaviours come from instances with
  different `InitData` in the level descriptor.
- **The ball is listed last**, so it draws over everything else — which matters
  around the feet, since those save no background and repaint themselves. The
  cost is that nothing can find the ball by taking the front of the COT: look
  for the object whose group is the ball's *and* whose state says its role is
  `BALL_ROLE_BALL`, because the launcher head shares that group and comes
  first. `scripts/playtest.lua` had to learn the same lesson.

## The engine is no longer pristine

`engine/` came across from space-bandits untouched, and everything else here
still is, but `engine/menu.asm` and `engine/main.asm` now differ.  The menu is
drawn entirely by the engine and offers no hook, so there was nowhere else to
put the changes.

The rows moved down off the box art and the values moved right to line up.
Each row's position appeared four times -- label, value, erase and redraw --
so a nudge meant editing sixteen numbers and getting all of them right; they
are now equates at the top of the file (`MenuRowMonitorY` and friends) and the
literals are gone.

Two rows are also assembled out, by `MenuShowControl` and `MenuShowMusic` at
the top of the same file.  Set either to 1 to get its row back.  The joystick
cannot report two keys at once and this game needs both flippers, and there is
no music to turn on, so both of those rows could only ever be left at the one
setting that works.  Hiding a row closes its gap: `MenuRowY` is derived from
how many rows survive, so the block stays centred on the same part of the
splash, and the start message loses its mention of the joystick button.

`main.asm` fixes a crash on a Multi-Pak.  `System_InitHardware` saves `$FF7F`
and writes `$00`, which its comment calls disconnecting the slots but which
actually *selects slot 1*; every disk access is meant to restore the saved
value first with `System_EnterDiskMode`.  The very first one -- `Disk_DirInit`
at startup -- did not, so with the controller in any other slot it read an
empty slot and trapped with `A=80` (drive not ready).  Without a Multi-Pak
writes to `$FF7F` go nowhere, which is why it only showed up on one.  MAME
reproduces it with `-ext multi`, which puts the controller in slot 4.
space-bandits has the same bug.

## When something goes wrong

Failures here surface a long way from their cause. These are the ones that have
actually happened, and what they looked like.

**Debug builds trap; release builds mostly do not.** Without `RELEASE=1` the
engine is full of `swi` instructions on failed assertions, and one paints a
register dump across the top of the screen. A disk error traps in either build
(`System_CallDSKCON`), with the FDC status in `A`:

```
SWI  Error (PC=328B DP=20)
A=FF B=2F X=8300 Y=0000 U=4400 S=3FF8
```

Look the PC up in `build/list/dynosprite-pass2.lst`, which carries the source
file and line beside every address, and the assertion names itself. Always
reach for a debug build first: with `RELEASE=1` the same fault is a hang or
quiet corruption instead. That listing is the single most useful debugging
tool in the project.

**The level loading screen stops part-way and nothing else happens.** The level
is carrying more data than the loader can place; there is no message. It has
been seen with 72KB of compiled sprite code, and went away at 43KB. If a build
that loaded yesterday hangs today, look at what just grew:

```sh
ls -la build/obj/sprite*.raw    # compiled sprite code, the usual culprit
```

**A sound effect shorter than about 200ms silently becomes nothing.** ffmpeg's
resampler needs a couple of hundred milliseconds of material to produce any
output at 2kHz, so a 40ms click resamples to a zero-byte file, the build
carries on happily, and the failure appears much later as an `swi` deep inside
the *level loader's* sound loop ("we didn't read all of the data in the
stream"). Give short effects a fast decay instead of a short duration, and
check the output is not empty:

```sh
ls -la build/obj/sound*.raw
```

**A build that hangs forever with a container stuck in ffmpeg** is ffmpeg
waiting on stdin, which never closes under `docker run -i`. The makefile passes
`-nostdin -y` for this reason; do not remove them.

**An object drawing itself as something else** is almost always a state-size
overrun — see `DynospriteObject_DataSize` above.

**The engine cannot read a DEFLATE stream of more than one block.** It has
code to start a second one and that code does not work: the symptom is an
`swi` in `Decomp_Init_Deflate_Block`, reported as a compression type that is
neither Dynamic nor Fixed Huffman, before anything is on the screen. Nothing is
wrong with the asset -- the same bytes in one block load perfectly. `gzip -9`
used to make that decision for us and had always happened to choose one block;
a black floor of 32 on the menu backdrop was the first asset it split. The
build no longer asks gzip: `Compressor.DeflateWithGzip()` uses zlib and rejects
anything that comes back as more than one block, which is exactly the low bit
of the first byte.

**A ball that is stuck can be going flat out.** The shove that unsticks a
wedged ball used to watch its speed, which misses the case where it has pinned
itself in a corner and is sliding along one surface into another: full speed,
no movement, for ever. It cost a 420-second playtest to find, and the trace
gave it away by showing the same two pixels and `vx=-2000 vy=2000` for six
minutes. The test is now whether the ball ended the tick on the pixel it
started on.

**An object that updates but never appears** may be sitting off the side of the
world. CMOC types a conditional expression by its arms, so

```c
cob->globalX = side ? 156 : 64;   /* both fit a char: 156 arrives as -100 */
```

narrows to a signed char and sign-extends into `globalX`. Nothing warns and
nothing traps; the object is simply outside the camera. Write the branch out
longhand whenever an arm is above 127. The way to see it is to read the COB out
of emulated memory — group index, `active`, `globalX`, `globalY`, and the first
byte of the state — which settles in one run what guessing at the drawing code
will not.

**The whole screen comes up in the wrong colours, stretched, and frozen** is
the tileset and the tilemap disagreeing: the tilemap indexes tiles that the
tileset no longer has. The makefile's graphics rules used to depend only on the
`.json` descriptors, so regenerating the artwork — which rewrites the PNGs and
leaves the descriptors alone — did not rebuild either of them, and an
incremental build shipped whichever half happened to be stale. The rules now
depend on the images and on the generated headers as well. `make clean` is
still the way out if the two ever get out of step.

## The frame budget

The engine does not run at a fixed rate. It draws as fast as the work allows
and tells the objects how many 60 Hz fields went past, in `Obj_MotionFactor` --
fields elapsed minus two, so nought means 30 Hz and minus one means 60.

Sixty is reachable, but not with a table on the screen. The game-over screen is
a still picture and a banner, and it measured 50.3 Hz before that banner grew
and 41.7 Hz after. The table in play sits at about 31.8. That gap is the budget:
almost all of it goes on drawing.

**Nothing in this game reads `Obj_MotionFactor`.** `GRAVITY` is fourteen 8.8
pixels *a tick*, not a second, and every other speed is quoted the same way, so
the tick rate is not a detail of how smooth the game looks -- it is the unit.
Drop to 20 Hz and the ball visibly slows; run at 60 and it doubles. A change
that costs frames changes the game, not just the picture. (`sequencer.h` does
read it, to keep a tempo when frames drop, but this game ships no music and
never includes it.)

Three things have actually cost frames here, and one habit is needed to see
any of them.

- **Measure the screen that does not depend on luck.** The in-play figure
  swings about a hertz on where the ball happened to go, so two runs of the
  same build disagree and a real regression hides in the noise. The game-over
  screen is static and repeatable, and both are worth quoting. `flashTimer`
  lives in `GameGlobals` and `playtest.lua` traces it as `tick=`; the rate is
  `60 * dtick / dframe`.
- **Objects should publish, not search.** The launcher and the spring each
  called a `findBall()` that walked the whole current object table, every tick,
  to read one byte. 30.6 Hz became 27.9. Publishing the byte in `GameGlobals`
  as `launcherPull` and deleting the walk gave 31.8 -- better than before
  either object existed. The table is short, the walk looked harmless, and it
  was three percent of the frame.
- **The cheapest draw is the one that does not happen.** A sprite that is
  opaque across the same box every frame needs no background saved *and* no
  redrawing until what it shows changes. A counter set to `BUFFERS` on each
  change covers both: paint it into each of the two buffers, then sit at
  `OBJECT_UPDATE_ACTIVE` and do nothing. The volcano was the largest sprite on
  the screen, redrawn identically every tick; it now draws on one tick in
  fifty-six. `06-lava.c` and `02-flipper.c` are the two to copy.
- **Opaque pixels cost twice.** They set how much straight-line 6809
  `sprite2asm.py` emits and how long that code takes to run, so a sprite is
  expensive to load and expensive to draw for the same reason. The size half is
  the one that fails silently -- see below.

## Sprites are compiled code

`scripts/sprite2asm.py` unrolls each sprite into straight-line 6809. That has
three consequences that dominate every sprite decision:

1. **Code size scales with opaque pixels.** A 122x32 filled plate produced over
   16KB of draw code by itself. Prefer lettering to filled plates.
2. **`SinglePixelPosition: false` halves the code**, because only the
   byte-aligned variant is emitted. It requires the object's `globalX` to
   always be even — which is why every element in `table_spec.py` starts on an
   even column, asserted by the generator.
3. **`SaveBackground: false` removes the erase code entirely** and the
   background-saving work in the draw. Only safe for a sprite that is opaque
   across its whole footprint *and* drawn in the same place every single frame,
   because nothing will ever erase it. The score digits qualify; that is why a
   hidden read-out draws `DigitBlank` rather than going inactive.

Together these took the sprite code for this game from 43KB to 21KB. It has
since grown back to about 48KB, most of that the score read-out: colouring the
digits by significance and giving each an inverted twin for the end-of-game
flash means sixty digit sprites where there were ten. That is the shape of the
cost -- a digit's sprite is an opaque 8x11 cell whatever it shows, so every
colour is a whole new set. Filling the board's white margin as well would grow
each cell by half again, which is where it was left.

Large byte-aligned blocks can also send the compiler's store-ordering search
exponential — a 66x22 plate took over twenty minutes. `ChunkHint` bounds that
search, but only on the 6309 path; on 6809 the answer is to use fewer opaque
pixels.

Each sprite is found by flood filling from its anchor. Two things go wrong
there, and they fail very differently:

- **Sprites overlapping on the sheet** — one drawn over another — fails the
  build with `****Error: sprite <name> not found within 20 pixels of location`.
  Annoying, but it tells you.
- **A sprite that is not 4-connected fails silently.** The fill takes whatever
  is joined to the anchor and leaves the rest behind, so you get a fragment on
  screen and no warning at all. Diagonal touching does not count as joined. The
  end-of-game message lost the whole "GAME OVER" line this way, arriving in the
  game as a stray letter; it is held together by a rule under each line for
  exactly that reason.

`check_connected()` in `gen-assets.py` now flood fills from every anchor at
generation time and fails the build if anything opaque inside the shape's own
box is not joined to it, so this class of bug says so instead of shipping.
Blowing text up to double size is a good way to trip it: two font pixels that
touch at a corner become two blocks that touch at a corner, and the letters
come apart. Growing the letters by a pixel -- an outline -- closes those
corners and looks better anyway.

The anchor point is also the hotspot: it is the pixel that lands on the
object's `globalX`/`globalY`. It does not have to be opaque — the search
spirals outward to find the shape — but it does have to sit at the top-left of
the bounding box you intend, because the hotspot is `anchor` minus the
bounding-box minimum.

## Physics notes

- The ball sub-steps at no more than about a pixel per step, so it cannot
  tunnel through a wall at full speed.
- Every bounce gets a small pseudo-random tangential impulse (`jitter()`).
  Without it, symmetrical situations stay symmetrical: a ball dropping down a
  vertical gap onto a bumper is fired straight back up and loops for ever. The
  bumper kick is additionally skewed to alternating sides.
- A ball whose horizontal speed stays near zero for a couple of seconds gets a
  shove. This table, like the original, has no nudge button.
- The launch lane has a one-way gate at its mouth, implemented in code rather
  than in the grid: a rising ball passes through, a falling one is turned back
  into the table.
- **The plunger's range straddles the lane.** A ball has to rise 125 pixels to
  get its centre past the mouth at `LANE_TOP`, which under `GRAVITY` costs a
  launch speed of about 947 -- `v = sqrt(512 * GRAVITY * h)`. The first three
  notches of pull are worth less than that and die in the lane; the fourth
  crawls out at under a pixel a frame; a full pull leaves at 11.7. Setting the
  floor above the threshold is what makes a plunger feel like a button, and it
  is easy to do by accident: a floor of 1300 clears the lane twice over, so
  every shot arrives at the top at much the same speed. Lowering the floor
  without steepening `LAUNCH_STEP` is the other half of the trap -- it buys a
  weak end by giving up the strong one, and the plunger just feels feeble
  instead of uniform.
- A shot too weak to round the top returns to the launcher without costing a
  ball. The shooter lane is not a drain. That path used to be unreachable and
  is now on the common route, so `playtest.lua` works through a list of pull
  strengths with a deliberately weak one first.
- **The plunger stops at full stretch.** It used to wind past `LAUNCHER_MAX_PULL`
  and wrap back to nothing, which is a full cycle every 0.53 seconds at one
  notch a tick: half a second of holding gave full power, three quarters gave
  almost none, and at about 1.1 seconds the release did not fire at all,
  because the launch branch wants a non-zero pull. It reads as the plunger
  having nothing to do with how long the knob is held, which is exactly what
  it was.

  No automated run could see it. The driver let go the moment the pull counter
  reached what it had asked for, so it never held long enough to wrap.
  `playtest.lua` now spends one shot per game holding the key for two seconds
  and prints how far back the plunger got, and `check-playtest.py` fails if
  that shot is not at full stretch. Verified in both directions: it passes on
  the fix and fails on the old code with `left it at 0 of 16`.
- **The ball can roll under a flipper, and that used to trap it.** The outlane
  feeds it into the channel between the flipper's underside and the floor, and
  that channel converges: measured at rest it was twelve pixels near the pivot
  and five at the tip, against a ball seven across. A converging channel is a
  wedge, and the shove cannot help because there is nowhere to shove it to.
  `widen_under_flippers()` shaves the floor there until the ball fits along
  the whole length. Two things it must not do: touch the drain, and take the
  last cell of floor -- near the tip the floor is one cell thick and sits on
  the bottom edge of the table, so that cell is lowered a row rather than
  removed. Shaving it opens a hole and the ball falls out of the world, which
  is the behaviour the solid drain exists to prevent.
- **A stuck ball may be moving.** The shove used to ask whether the tick ended
  on the pixel it started on. A ball wedged in a corner rattles between two
  adjacent pixels -- it moves every tick, so that test reset its own counter
  every tick and the shove never came. One sat at world (158,166)/(159,165)
  with `vx=-2000 vy=2000` for the remaining ten minutes of a run. The test is
  now distance from where the counter started, not from last tick.
- **The drain is the orange pyramid** at the bottom of the table, and it is
  solid: the ball comes to rest on it, and touching it is what loses the ball.
  It used to be cut out of the collision grid altogether -- a hole, so the ball
  fell off the bottom of the world and was counted out by crossing `DRAIN_Y`.
  That worked and it was visible: the ball sank through the one solid-looking
  thing down there and came to rest below the table's own border. `DRAIN_Y` is
  still checked, now only as a backstop.

## The Mac build

`mac/` holds an Objective-C/SpriteKit reimplementation of DynoSprite (copied
from space-bandits) and a Mac Catalyst app target. It compiles the same
`game/objects/*.c` and `game/levels/*.c` as the CoCo build, against
`mac/dynosprite/include/dynosprite.h`, where `RegisterObject` becomes a
registry call rather than an object descriptor table.

```sh
scripts/gen-xcode.py
xcodebuild -project mac/Pinball.xcodeproj -scheme "Lost World Pinball" \
  -destination 'platform=macOS,variant=Mac Catalyst' build
```

The project file is generated. Assets are attached as folder references, so
`game/levels`, `game/sprites`, `game/tiles`, `game/images` and `game/sounds`
land in the bundle under exactly the names the resource controller looks for,
and regenerating an asset needs no project edit.

Things that bite:

- **The engine's `.c` files must compile as C**; the game's must compile as
  Objective-C++. `DSPoint.c` gets C++ name mangling otherwise and nothing can
  link to it. Conversely the game needs C++, because `table_data.h` defines its
  tables at file scope: in C++ those have internal linkage and may repeat in
  every translation unit, but as C they collide.
- **`DSWindowController.m` is AppKit-only** and must stay out of the Catalyst
  target, as it is in the project this came from.
- The macOS sprite parser locates each sprite with the same spiral search and
  flood fill as `scripts/gfx-process.py`, so sprite bounds and hotspots agree
  between the two builds. It ignores keys it does not know, so `ChunkHint` is
  harmless there.
- The macOS key matrix in `DSScene.m` mirrors the CoCo layout exactly, which is
  why `keyDown()` works unchanged. The awkward part is the keys that are not
  characters. UIKit gives a modifier press an empty
  `charactersIgnoringModifiers`, so CONTROL, SHIFT and ALT are recognised by
  their HID key codes in `keyPressToString()` and handed on as the F3, F4 and
  F5 placeholders the matrix is keyed by; RETURN arrives as `\r`, not `\n`.
  Both flippers and the plunger are those keys, so getting this wrong leaves
  the Mac build looking fine and completely unplayable.
- **A duplicate key in an `NSDictionary` literal is silent, and the first one
  wins.** The matrix had `UIKeyInputF3` twice -- ALT and CONTROL -- so the
  CONTROL row was dropped on the floor at build time. Clang says nothing about
  it even at `-Wall`. If a key does nothing, check it is in the dictionary
  once before looking anywhere else.
- `images/images.json` must hold exactly one entry per level plus one for the
  title screen, or an assertion fires at launch.
### Hi-res and hi-fi

The Mac engine looks for a twin of any resource under `hires/`, mirroring the
normal layout, and falls back to the ordinary one when there is no twin. The
Display and Sound rows in the menu are what turn each on. `game/hires/` holds
those twins and is attached to the bundle as one more folder reference.

- **The pictures are the only things worth doubling.** The table is pixel art
  drawn to the CoCo's grid; there is no higher-resolution version of it to
  have. The cover is a photograph, and the sixteen-colour dither is pure loss,
  so `box_art(..., reduce=False)` keeps it in full colour at `HIRES_SCALE`
  times the screen. The scan is only 394x341, so that is not four times the
  detail -- it is the same picture at a size that does not have to be
  point-sampled onto a modern display.
- **The black box has to be scaled with everything else.** The menu is laid out
  in 320x200 whatever the texture behind it, so the crop, the fade and the box
  all take the same factor or the rows stop landing on the box.
- **The loading screen measures the low-res file and draws the hi-res one.**
  `DSLevelLoadingScene` takes its layout from `pathForResource:` directly --
  not through the resource controller -- and only the texture comes from
  `imageWithName:`. That is what lets its twin be bigger without pushing the
  text off the screen, and it will stop being true the moment someone tidies
  that line into using the resource controller.
- **The hi-fi sounds are synthesised again, not resampled up.** Same tones,
  same envelopes, same fundamentals -- 44.1kHz and sixteen bits instead of
  8kHz and eight, so a square wave's harmonics are not folding back on
  themselves. `SOUND_SPECS` names each effect once and both sets are built
  from it, so they cannot drift. 23KB becomes 252KB, which matters on a floppy
  and not in an app bundle.
- The lo-fi set must stay byte-identical when any of this is touched: it is
  what the CoCo build resamples. `check-assets.py` will say so.

- **The menu is a second implementation of the same layout.** `DSInitScene.m`
  draws it here, `engine/menu.asm` draws it on the CoCo, and both take their
  row positions from a `MenuShowControl`/`MenuShowMusic` pair that has to be
  set the same way in both. The black box the rows sit on is neither one's
  doing: `gen-assets.py` paints it into the splash from `MENU_ROWS`, so a row
  hidden on one side and shown on the other hangs off the bottom of the box.
  The Mac copy had been left at four rows for exactly that reason -- nothing
  in either build checks it, and only the picture shows it.
- **Every other file under `mac/dynosprite/` is byte-identical to
  space-bandits'.** Worth checking with `cmp` before assuming a Mac-only bug
  is in the engine; it is the one part of this tree nobody has touched.

### The engine's unit tests

`mac/dynosprite tests/` is space-bandits' test suite, brought across whole:
forty-seven test files, their fixtures, and OCMock. They test the engine
rather than the game, which is what makes them portable -- there is not one
mention of either project in them.

```sh
scripts/gen-xcode.py
xcodebuild -project mac/Pinball.xcodeproj -scheme "Lost World Pinball" \
  -testPlan dynosprite-github \
  -destination 'platform=macOS,variant=Mac Catalyst' test
```

- **The tests are not hosted.** There is no app to load them into, so the test
  target compiles its own copy of the engine -- which is why the engine's
  forty-five sources appear in two Sources phases, and why `gen-xcode.py` has
  to keep each target's build files apart. A `PBXFileReference` is shared; a
  `PBXBuildFile` is not.
- **The scheme is generated and shared.** `xcodebuild -scheme` otherwise leans
  on Xcode auto-creating schemes from targets, which is the IDE's behaviour and
  not the build system's promise. One scheme builds the app and tests the
  engine, so CI runs both from the same name.
- **`mac/dynosprite-github.xctestplan` is what CI runs**, as it is in
  space-bandits. A scheme that names a test plan hands the whole test action
  to it, so the skip list lives in the plan and nowhere else -- not in the
  scheme, not in the workflow. The plan pins its target by object id;
  `gen-xcode.py` checks that id still matches and stops if it does not, since
  a plan aimed at a target that moved fails as though the tests had vanished.
- **A label can be drawn with a plate behind it or straight onto the artwork,**
  and the two put it in different places in the node tree.
  `addLabelWithText:atPosition:withBackground:` with a plate leaves the label
  at the origin of a sprite that carries the position; without one the label
  is a child of the scene and carries the position itself, and misses the
  tenth-of-a-font-size nudge the plate gets. Anything reading `label.parent`
  has to know which it asked for -- and `SKScene` has a `backgroundColor` but
  no `color` at all, so treating the scene as a plate is an unrecognised
  selector rather than a quiet no-op. The menu draws onto the black box the
  splash already carries; the loading screen keeps its plates, because it
  centres each line from its parent's width.
- **OCMock is embedded, so it is signed on the way in.** It lives beside the
  project in `mac/Frameworks/`, and its Copy Frameworks entry carries
  `CodeSignOnCopy`; without that the bundle builds and then will not load.
- **Two tests had to be adapted**, and they are exactly the two covering what
  this project changed in the engine: `DSInitSceneTest` follows the menu's
  `MenuShowControl`/`MenuShowMusic` switches, which is why those live in
  `DSInitScene.h` rather than the `.m`; and `DSSceneTest` grew cases for the
  keys the game is played with. Everything else is byte-identical to the
  sibling's copy.
- `DSTextureManagerTest` and `DSLevelLoadingSceneTest/testDidMoveToView` want a
  window server and are skipped by the plan. `DSWindowControllerTest.m` is
  excluded from the target outright,
  following `DSWindowController.m`.

## CI

Three workflows, modelled on the sibling projects:

- `build.yml` — asset-integrity check plus both CPU builds, a headless MAME
  playtest of a full game, and the Mac build.
- `make-release.yml` — both disk images and the Mac app onto a draft release,
  plus `PBAL6809-listings.tgz` and `PBAL6309-listings.tgz`: the `build/list/`
  from the build that made each disk. A crash report from the field is a PC in
  an SWI dump, and only the listing from that exact build can name the line.
- `bump-version.yml` — bumps `package.json`, tags, and triggers the release.

Points worth remembering:

- The container image tag is pinned in both `coco-dev` and the workflows and
  the two must stay in step.
- **Never build two CPU targets in one workspace without cleaning between.**
  The intermediate sprite and object files are not named per CPU, so the 6309
  build will silently reuse 6809 sprite code. `make clean` also deletes the
  disk image it just built, so copy it aside first.
- `git` refuses to operate on the checkout inside the container until told the
  directory is safe; `check-assets.py` needs git, so that step comes first.
- CoCo 3 ROMs are copyrighted and are fetched at run time.
- The playtest asserts the *shape* of a game — launched, scored, drained,
  ended — rather than an exact score, so a MAME or timing change does not turn
  into a red build. It has been checked to give identical results under MAME
  0.286 locally and 0.287 in the image.

## Testing

`scripts/playtest.lua` drives MAME with no window: it types the load command,
presses SPACE at the menu, works the launcher on every ball, flaps the
flippers, saves screenshots, and prints `GameGlobals` and the ball's state
every few frames by reading emulated memory. Use it to check what the ball
*did*, not just that the build succeeded.

Note that the game samples input on its own 30 Hz tick, so a key held for a
single video frame can be missed entirely — the driver holds each press and
release across several frames for that reason.

The driver taps SPACE until `GameGlobals` shows the ball object's magic number,
rather than pressing it at a fixed frame, and everything after that is timed
from when the game answered. It used to press at frame 1500; growing the menu
splash from 1KB to 16KB pushed the menu past that, and the whole run failed
with the game apparently never starting. Anything keyed off how long the floppy
takes belongs on a signal from the game, not on a frame number.

`scripts/shot.py` crops MAME's 640x239 snapshot back to a clean 320x200 view
and can magnify a region.

The trace offsets in `playtest.lua` are hand-maintained against `GameGlobals`
and `BallObjectState`. Reordering a struct field silently makes the trace lie:
reading `cooldown` while believing it to be `pull` once sent a perfectly
healthy launcher to be debugged for half an hour. If a traced value looks
impossible, check the offsets before the game.

**Find an effect by differencing frames, never by predicting which frame will
show it.** Snapshots are saved every 45 frames and the flashes are on their own
periods, so the two alias: sampling a 32-tick flash at 45-frame intervals
returned the same phase eleven times running, and the score read-out was
written up as broken twice before the method changed. Hash the region across
every frame of a run and count how many distinct images come back -- two
alternating is a flash working. The same trick found the stuck lava sprite:
dump the pixels and search the sprite sheets for that exact pattern, rather
than reasoning about which object it might have been.

Being suspicious of the harness pays generally. Two "bugs" in this game turned
out to be the driver: the plunger that would not fire (the driver released the
key for fewer frames than the game samples) and the ball that would not launch
(same cause, different symptom). Confirm the game is really at fault by reading
its own state, not by watching what the driver thinks it did.
