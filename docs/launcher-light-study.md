# A cooler accent for Quickly

Try **Ice** as an optional theme. Give the status mark and the selected result’s Return key the same blue. The mark tells you what Quickly is doing. The key tells you what will happen if you press Return. Both stay easy to find among colorful app icons.

![Ice mockup with Mail selected and a blue Return key](shots/study-ice.png)

These mockups use the same query, selection, and app icons. Silver keeps the near-neutral palette and adds depth with a fine edge around the selection and a faint highlight on the controls. It’s the smaller change, though the outline on Return is harder to pick out at a glance.

| Current Monochrome | Silver |
| --- | --- |
| ![Monochrome mockup with a flat gray selected row](shots/study-current.png) | ![Silver mockup with a lightly edged selection and outlined Return key](shots/study-silver.png) |

In light mode, switch to deep blue so the accent stays legible on a pale background. During dictation the same color moves to the waveform and stop control.

![Ice in light mode with simulated dictation](shots/study-voice.png)

## What to try first

1. **Start with color.** Keep Monochrome as the default. A preset in [Theme.swift](../QuicklyKit/Sources/QuicklyKit/Theme.swift) can supply the colors below using Instrument Sans and soft corners. Check the shared accent in Settings and the action menu as well as the launcher.
2. **Give Return a keycap.** In [ResultsView.swift](../Quickly/ResultsView.swift), use the existing hint space for a 26 × 21 pt accent fill with a 6 pt radius. Draw the arrow in the surface color. Keep the full row highlight and leave numbered shortcuts quiet. Change the selection immediately on each arrow press.
3. **Finish at the rim.** In [LauncherController.swift](../Quickly/LauncherController.swift), fade a fine highlight across the top edge from the logo. Keep the opaque surface, 680 pt width, 78 pt field and 46 pt result rows. The faint dots near the controls are optional. Drop them first if the header feels busy.

Keep the existing 450 ms opening glint and Reduce Motion behavior in [LauncherMotion.swift](../Quickly/LauncherMotion.swift). The rim and keycap need no animation at rest. Cache any decorative drawing outside the typing path. A palette alone can’t add the rim or keycap.

## Palette

The first three colors are preset inputs. The last two come from Quickly’s `ThemePalette.resolved(dark:)`.

| Appearance | Surface | Text | Accent | Secondary text | Selection |
| --- | --- | --- | --- | --- | --- |
| Ice dark | `#121A24` | `#EFF5FC` | `#8BDCFF` | `#BEC5CC` | `#243745` |
| Ice light | `#F6FAFF` | `#162334` | `#005C86` | `#4A5463` | `#D5E5EF` |
| Silver dark | `#1C1E21` | `#F4F5F6` | `#E4EAF1` | `#C4C6C7` | `#3A3D40` |
| Silver light | `#F7F8FA` | `#202226` | `#2E3946` | `#515357` | `#DCDEE2` |

On the flat Ice selection, secondary text measures 7.06∶1 in dark mode and 5.94∶1 in light mode. Recheck the final composited gradients and pressed rows in AppKit before shipping. Test keyboard navigation with long titles and running-app dots, then check the launch and typing budgets.
