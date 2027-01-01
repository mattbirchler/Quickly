#!/usr/bin/env python3
"""Reads or sets Quickly's version and build number in project.yml.

  version.py get          prints "<version> <build>", like "0.1 1"
  version.py set 0.2 7    sets them
"""
import pathlib
import re
import sys

PATH = pathlib.Path(__file__).resolve().parent.parent / "project.yml"
text = PATH.read_text()
args = sys.argv[1:]

if args == ["get"]:
    version = re.search(r"MARKETING_VERSION: (\S+)", text).group(1).strip('"')
    build = re.search(r"CURRENT_PROJECT_VERSION: (\S+)", text).group(1)
    print(version, build)
elif args[:1] == ["set"] and len(args) == 3:
    version, build = args[1], args[2]
    if not re.fullmatch(r"\d+(\.\d+)*", version) or not build.isdigit():
        sys.exit("usage: version.py set <version like 0.2> <build number>")
    # Quoted, or YAML reads a version like 0.10 as the number 0.1.
    text = re.sub(r"MARKETING_VERSION: \S+", f'MARKETING_VERSION: "{version}"', text)
    text = re.sub(r"CURRENT_PROJECT_VERSION: \S+", f"CURRENT_PROJECT_VERSION: {build}", text)
    PATH.write_text(text)
else:
    sys.exit(__doc__)
