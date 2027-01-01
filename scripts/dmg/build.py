#!/usr/bin/env python3
"""Builds Quickly's drag-to-Applications disk image with `diskutil image`.

  build.py path/to/Quickly.app "Quickly 1.0" out.dmg

Makes a blank APFS image, mounts it, copies in the app, an Applications
link and the background, writes the .DS_Store that lays out the Finder
window, then converts it to a compressed read-only image. Run with the
Python in vendor/dmg-python, which has ds_store and mac_alias
(scripts/dmg.sh sets that up).
"""
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
import time

from ds_store import DSStore
from mac_alias import Alias

HERE = os.path.dirname(os.path.abspath(__file__))
BACKGROUND = os.path.join(HERE, "background.png")

# The Finder window: position and size on screen, then where the two icons sit
# on the background (scripts/dmg/background.py draws the arrow between them).
WINDOW_RECT = ((200, 120), (600, 380))
APP_ICON_AT = (150, 185)
APPLICATIONS_ICON_AT = (450, 185)
ICON_SIZE = 112.0
TEXT_SIZE = 13.0


def diskutil(*args):
    """Runs diskutil and returns stdout, or exits with its output."""
    result = subprocess.run(["/usr/sbin/diskutil", *args], capture_output=True, text=True)
    if result.returncode:
        sys.exit(f"diskutil {' '.join(args)} failed:\n{result.stdout}{result.stderr}")
    return result.stdout


def tree_size(path):
    total = 0
    for dirpath, _dirs, files in os.walk(path):
        for name in files:
            total += os.lstat(os.path.join(dirpath, name)).st_size + 4096
    return total


def write_layout(mount_point, app_name):
    """Writes the .DS_Store that gives the window its size, hides the chrome,
    sets the background and places the icons."""
    (left, top), (width, height) = WINDOW_RECT
    icon_view = {
        "viewOptionsVersion": 1,
        "backgroundType": 2,
        "backgroundColorRed": 1.0,
        "backgroundColorGreen": 1.0,
        "backgroundColorBlue": 1.0,
        "backgroundImageAlias": Alias.for_file(os.path.join(mount_point, ".background.png")).to_bytes(),
        "gridOffsetX": 0.0,
        "gridOffsetY": 0.0,
        "gridSpacing": 100.0,
        "arrangeBy": "none",
        "showIconPreview": False,
        "showItemInfo": False,
        "labelOnBottom": True,
        "textSize": TEXT_SIZE,
        "iconSize": ICON_SIZE,
        "scrollPositionX": 0.0,
        "scrollPositionY": 0.0,
    }
    window = {
        "WindowBounds": f"{{{{{left}, {top}}}, {{{width}, {height}}}}}",
        "ShowStatusBar": False,
        "ShowTabView": False,
        "ShowToolbar": False,
        "ShowPathbar": False,
        "ShowSidebar": False,
        "ContainerShowSidebar": False,
        "PreviewPaneVisibility": False,
        "SidebarWidth": 0,
    }
    with DSStore.open(os.path.join(mount_point, ".DS_Store"), "w+") as store:
        store["."]["vSrn"] = ("long", 1)
        store["."]["bwsp"] = window
        store["."]["icvp"] = icon_view
        store["."]["icvl"] = (b"type", b"icnv")
        store[app_name]["Iloc"] = APP_ICON_AT
        store["Applications"]["Iloc"] = APPLICATIONS_ICON_AT


def eject(disk):
    # Spotlight or Finder can hold the volume for a moment after writing.
    for delay in (1, 2, 4, 8):
        if subprocess.run(["/usr/sbin/diskutil", "eject", disk], capture_output=True).returncode == 0:
            return
        time.sleep(delay)
    diskutil("eject", disk)


def main():
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    app, volume_name, out = sys.argv[1].rstrip("/"), sys.argv[2], sys.argv[3]
    app_name = os.path.basename(app)

    with tempfile.TemporaryDirectory(dir=os.path.dirname(os.path.abspath(out))) as work:
        writable = os.path.join(work, "writable.dmg")
        # Room for the app plus slack for APFS, the background and .DS_Store.
        # Free space costs nothing once the image is compressed.
        size = tree_size(app) + os.path.getsize(BACKGROUND) + 64 * 1024 * 1024
        diskutil("image", "create", "blank", "--fs", "APFS", "--size", str(size),
                 "--volumeName", volume_name, writable)

        attached = plistlib.loads(diskutil("image", "attach", "--nobrowse", "--mountOptions", "noowners",
                                           "--plist", writable).encode())
        entities = attached["system-entities"]
        whole_disk = entities[0]["dev-entry"]
        mount_point = next(e["mount-point"] for e in entities if e.get("mount-point"))
        try:
            shutil.copyfile(BACKGROUND, os.path.join(mount_point, ".background.png"))
            # ditto keeps the code signature and extended attributes intact.
            subprocess.run(["/usr/bin/ditto", app, os.path.join(mount_point, app_name)], check=True)
            os.symlink("/Applications", os.path.join(mount_point, "Applications"))
            write_layout(mount_point, app_name)
            for leftover in (".Trashes", ".fseventsd"):
                shutil.rmtree(os.path.join(mount_point, leftover), ignore_errors=True)
            subprocess.run(["/bin/sync"], check=True)
        finally:
            eject(whole_disk)

        if os.path.exists(out):
            os.remove(out)
        diskutil("image", "create", "from", "--format", "UDZO", writable, out)


if __name__ == "__main__":
    main()
