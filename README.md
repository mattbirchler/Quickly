<div align="center">

<img src="docs/images/icon.png" alt="Quickly's icon: an amber ring and a cream pointer on a dark tile" width="160">

# Quickly

**The Mac launcher that does anything you can imagine**

It's fast, it's free, and when it can't do something yet, Claude Code can teach it.

<a href="https://github.com/mattbirchler/Quickly/releases/latest/download/Quickly.dmg"><img src="docs/images/download.png" alt="Download Quickly for Mac" width="300"></a>

Free and open source. Needs macOS 26 or later.

<br>

<img src="docs/images/hero.jpg" alt="Quickly open over a desktop, showing two stat widgets, five pinned apps, upcoming events and recent files under its search field" width="100%">

</div>

## Get going in a minute

1. **[Download Quickly](https://github.com/mattbirchler/Quickly/releases/latest/download/Quickly.dmg)**, open it, and drag Quickly to Applications.
2. Open it and press **Option-Space**.
3. Type a few letters of an app's name and press Return.

That's the whole idea. It keeps itself up to date from there.

## Why I think you'll like it

- **It's fast.** The goal is to be on screen within 50 milliseconds and to answer every keystroke within 16. I have a test that fails if it gets slower.
- **It's yours.** Show nothing but a search field, or fill it with widgets, apps, events and files. Pick a theme or describe your own.
- **It's private.** No account and no analytics. Your clipboard, history and usage counts stay on your Mac.
- **It can learn.** Connect Claude Code and you can ask for things Quickly has never heard of. You see what it made before you run it.

## What it can do

| Type this | And you get |
| --- | --- |
| `saf` | Safari. Apps, folders and System Settings open by name, typos included |
| `5 km in mi` | The answer as you type. Math, units, time zones, dates and currency all work |
| `left half` | The front window moved there. Halves, thirds, quarters, next display and more |
| `windows invoice` | The open window with "invoice" in its title, from any app |
| `volume 30` | Volume at 30%. Also Wi-Fi, dark mode, sleep, lock, screenshots, mute mic and more |
| `export pdf` | That menu command in the app you're using, without hunting through menus |
| `next meeting` | Your next event, and Return joins the call when it's about to start |
| `/invoice` | Files with that in the name |

And a few things that have their own spot:

- **Clipboard history.** Press **⌃⇧V** to find and paste text, links, images and files you copied earlier. Anything a password manager marks as private is skipped.
- **Emoji picker.** Press **⌃⌘Space** and search by what you mean. `ship it` finds 🚀.
- **Snippets and quicklinks.** Save text you type a lot and pages you open a lot, then get to them by name.
- **Dictation.** Press **⌘D** and talk. It's transcribed on your Mac.
- **Edit selected text.** Select text in any app, open Quickly and type "fix the grammar" or "make this shorter". It runs on Apple Intelligence, on your Mac, and you see the result before it replaces anything.
- **Apple Shortcuts.** Run any of yours by name.
- **Shortcuts for everything.** Press **⌘K** on a result to give it a keyboard shortcut or a short name.

[The full guide](docs/guide.md) covers all of it.

## Connect Claude Code and ask for anything

This is the part I'm most excited about. When Quickly doesn't know how to do something, ask for it in plain words. Claude Code writes a small tool that does it (Quickly calls these **skills**), and it's saved so you can use it again.

<img src="docs/images/claude-ask.jpg" alt="A request for a world clock typed into Quickly, with Ask Claude selected" width="100%">

### Set it up once

You'll need a paid Claude plan (Pro or higher), since the free plan doesn't include Claude Code. No API key needed.

**1. Install Claude Code.** Open the Terminal app, paste this in and press Return:

```sh
curl -fsSL https://claude.ai/install.sh | bash
```

**2. Sign in.** In the same window, type `claude`, press Return, and follow the steps in your browser. You can close Terminal when you're done. If it says it can't find `claude`, open a new Terminal window and try again.

**3. Check it.** Open Quickly and type `doctor`. Claude Code should be on the list and ready to go.

That's it. Quickly finds Claude Code by itself and uses the plan you already pay for. Already have Claude Code? Skip to step 3.

### Then ask for something

1. **Type what you want** and choose **Ask Claude**. Plain words are fine.
2. **Carry on with your day.** Quickly tells you when it's ready. The world clock in these pictures took Claude 52 seconds.
3. **Look it over.** You get a card that says what it does, what it can touch, and the code if you want to read it. Not quite right? Say what to change.
4. **Run it.** It's saved for next time, and then there's no waiting at all.

<table>
<tr>
<td width="50%"><img src="docs/images/claude-review.jpg" alt="The review card for the finished world clock, showing what it does before it runs"></td>
<td width="50%"><img src="docs/images/claude-result.jpg" alt="The finished world clock floating on the desktop, with the time in Chicago, London and Tokyo"></td>
</tr>
<tr>
<td align="center"><em>You check it first</em></td>
<td align="center"><em>Then it's yours</em></td>
</tr>
</table>

<img src="docs/images/claude-reuse.jpg" alt="The same request typed again, now finding the saved Floating world clock skill first" width="100%">

<p align="center"><em>Ask again later and it's the first result</em></p>

### Some things to try

- "turn off my computer in 10 minutes"
- "a 4 minute tea timer with big green numbers"
- "resize the images I pick to 1200 pixels wide"
- "how long has my Mac been awake"
- "make a calendar event from this" (with some text selected)
- "theme warm paper with serif type", to have it design a theme

Skills remember how they work, not just what you asked. Once you have one that turns your Mac off in 10 minutes, "turn off my computer in 45 minutes" just works.

You can also connect an online service under **Settings → Connections** and ask questions about your own data, or pin a live number to Quickly like the ones in the picture up top. [Here's how that works](docs/connected-skills.md).

### Is that safe?

I wouldn't want an AI running whatever it likes on my Mac either, so here's how it works:

- **Nothing Claude writes runs for real until you say so.** You always see the card first. If a skill only looks things up, Quickly may test it once beforehand, in a sandbox with no network and nowhere to save anything.
- **Claude works in a locked-down session.** While it's building, it can't run the skill, delete your files or control your apps.
- **Changes need your OK again.** If a skill changes, Quickly stops trusting it until you've looked at the new version.
- **Your sign-in stays yours.** Quickly runs the `claude` command you installed. It never sees your password or account.

Everything else in Quickly works without Claude. If you never connect it, you still have a great launcher.

## As simple or as busy as you want

Press **⌘,** in Quickly to choose what shows up before you type, and how it looks. These are all the same app:

<table>
<tr>
<td width="50%"><img src="docs/images/look-minimal.jpg" alt="Quickly as only a search field, in the dark Ember theme"></td>
<td width="50%"><img src="docs/images/look-paper.jpg" alt="Quickly in a light paper theme with a serif font, showing pinned apps and recent websites"></td>
</tr>
<tr>
<td width="50%"><img src="docs/images/look-workbench.jpg" alt="Quickly in a dark blue theme with square corners, showing large app tiles, events and files"></td>
<td width="50%"><img src="docs/images/look-everything.jpg" alt="Quickly in a purple theme, filled with widgets, apps, events, files and websites"></td>
</tr>
</table>

## Questions

**Why does it ask for Accessibility?** So it can paste for you, move and switch windows, and read the text you've selected or the menus of the app you're in. Everything else works without it.

**Does anything leave my Mac?** What you ask Claude goes to Claude. Quickly also fetches currency rates when you convert money, downloads the dictation model once, checks for updates, and talks to any online service you connect yourself.

**What does it cost?** Nothing. The Claude part uses your own Claude plan.

**Something's not working.** Type `doctor` in Quickly to check every permission with a button to fix each one. If that doesn't do it, [open an issue](https://github.com/mattbirchler/Quickly/issues).

## Want to poke at the code?

Quickly is open source under the [MIT License](LICENSE). [Working on Quickly](docs/development.md) covers building it yourself, and [the guide](docs/guide.md) explains every feature in detail.

Updates are handled by [Sparkle](https://sparkle-project.org) and dictation by [FluidAudio](https://github.com/FluidInference/FluidAudio). The fonts are [Instrument Sans](Quickly/Fonts/InstrumentSans-OFL.txt) and [Chakra Petch](Quickly/Fonts/ChakraPetch-OFL.txt), both under the Open Font License.

---

<div align="center">

Made by [Matt Birchler](https://birchtree.me) at [Birchtree Productions](https://birchtree.productions)

<a href="https://github.com/mattbirchler/Quickly/releases/latest/download/Quickly.dmg"><img src="docs/images/download.png" alt="Download Quickly for Mac" width="300"></a>

</div>
