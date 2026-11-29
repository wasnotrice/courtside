# App icon

[`courtside-icon.svg`](courtside-icon.svg) is the master copy of the app icon.
Generate every other icon from it.

It's a square with no rounded corners and no transparency, because app stores
and launchers apply their own mask. Don't serve it: the copies in `web/static/`
are what the app uses.

## Design

Three quarter-circles in the bottom-right corner of an ink square: the rim,
the paint and the three-point line, fading from the app's orange toward the
background. On a 512 grid, all three are centered on the corner at (512, 512).

| Layer | Radius | Color | |
|---|---|---|---|
| Ground | | `#15202b` | the app's `--ink` |
| Outer ring | 400 | `#5a2e21` | orange over ink at 35% |
| Middle ring | 280 | `#943a19` | orange over ink at 65% |
| Inner ring | 160 | `#d9480f` | the app's `--accent` |

The outer radius stops at 400 so the outer ring meets the edges below a
112-unit corner rounding instead of being clipped by it.

## Generated files

| File | What it is |
|---|---|
| `web/static/favicon.svg` | The master with the corners rounded (`rx="112"`) for browser tabs |
| `web/static/apple-touch-icon.png` | 180 px, square, for the iOS home screen |

To regenerate the PNG, or to make the 1024 px App Store and 512 px Google Play
sizes:

```sh
rsvg-convert -w 180 -h 180 docs/brand/courtside-icon.svg | magick - -alpha off web/static/apple-touch-icon.png
```

## Not covered: Android adaptive and maskable icons

Android launchers crop adaptive and maskable icons to a circle or squircle and
show only about the middle two-thirds of the image. A circle crop removes
the corners, and this design lives in a corner, so most of the inner ring
would disappear. Supporting those needs a separate variant with the rings
moved inward or scaled down. Design it when a web app manifest or a native
Android app needs one.
