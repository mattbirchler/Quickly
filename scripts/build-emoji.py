#!/usr/bin/env python3
"""Builds Quickly/Resources/emoji.tsv from Unicode's emoji list and the CLDR
English annotations (names and search keywords).

    python3 scripts/build-emoji.py            # downloads the three source files
    python3 scripts/build-emoji.py <folder>   # uses copies already in <folder>

One emoji per line, tab separated:
    emoji, name, keywords (| between them), group number, emoji version,
    the five skin tone variants (space between them, or empty),
    rank among the commonly used ones (1 is the most used, 0 is unranked)
"""
import json
import os
import sys
import tempfile
import urllib.request

SOURCES = {
    "emoji-test.txt": "https://unicode.org/Public/emoji/latest/emoji-test.txt",
    "annotations.json": "https://raw.githubusercontent.com/unicode-org/cldr-json/main/cldr-json/"
                        "cldr-annotations-full/annotations/en/annotations.json",
    "derived.json": "https://raw.githubusercontent.com/unicode-org/cldr-json/main/cldr-json/"
                    "cldr-annotations-derived-full/annotationsDerived/en/annotations.json",
}
TONES = [0x1F3FB, 0x1F3FC, 0x1F3FD, 0x1F3FE, 0x1F3FF]
VARIATION = 0xFE0F
# The emoji people use most, most used first. Kept by hand, loosely after the
# frequency ranking Unicode publishes. It only breaks ties between good
# matches, so "heart" offers the red heart before the heart with an arrow.
POPULAR = """
😂 ❤️ 🤣 👍 😭 🙏 😘 🥰 😍 😊 🎉 😁 💕 🥺 😅 🔥 ☺️ 🤦 ♥️ 🤷 🙄 😆 🤗 😉 🎂 🤔 👏 🙂 😳 🥳 😎 👌 💜 😔 💪 ✨ 💖 👀 😋 😏
😢 👉 💗 😩 💯 🌹 💞 🎈 💙 😃 😡 💐 😜 🙈 🤞 😄 🤤 🙌 🤪 ❣️ 😀 💋 💀 👇 💔 😌 💓 🤩 🙃 😬 😱 😴 🤭 😐 🌞 😒 😇 🌸 😈 🎶
✌️ 🎊 🥵 😞 💚 ☀️ 🖤 💰 😚 👑 🎁 💥 🙋 ☹️ 😑 🥴 👈 💩 ✅ 👋 🤮 😤 🤢 🌟 ❗ 😥 🌈 💛 😝 😫 😲 🔴 🌻 🤯 💃 👊 🤬 🏃 😕 ⚡
☕ 🍀 💦 ⭐ 🦋 🤨 🌺 😹 🤘 🌷 💝 💤 🤝 🐰 😓 💘 🍻 😟 😣 🧐 😠 🤠 😻 🌙 😛 🤙 🙊 🚀 👎 🫶 🫡 🫠 🤌 😮 🍕 🍺 ☠️ 🤓 💡 📌 🎯
""".split()

GROUPS = ["Smileys & Emotion", "People & Body", "Animals & Nature", "Food & Drink", "Travel & Places",
          "Activities", "Objects", "Symbols", "Flags"]


def main():
    folder = sys.argv[1] if len(sys.argv) > 1 else tempfile.mkdtemp()
    for name, url in SOURCES.items():
        path = os.path.join(folder, name)
        if not os.path.exists(path):
            urllib.request.urlretrieve(url, path)

    with open(os.path.join(folder, "annotations.json"), encoding="utf-8") as file:
        annotations = json.load(file)["annotations"]["annotations"]
    with open(os.path.join(folder, "derived.json"), encoding="utf-8") as file:
        annotations.update(json.load(file)["annotationsDerived"]["annotations"])

    def annotation(emoji):
        # CLDR leaves the variation selector out of its keys.
        return annotations.get(emoji) or annotations.get(emoji.replace(chr(VARIATION), "")) or {}

    bases = []      # (key, emoji, name, group, version)
    variants = {}   # key -> {tone index: emoji}
    group = None
    version_of_file = ""
    with open(os.path.join(folder, "emoji-test.txt"), encoding="utf-8") as file:
        for line in file:
            if line.startswith("# Version:"):
                version_of_file = line.split(":")[1].strip()
            if line.startswith("# group:"):
                group = line.split(":", 1)[1].strip()
            if line.startswith("#") or ";" not in line or group == "Component":
                continue
            codes, rest = line.split(";", 1)
            status, comment = rest.split("#", 1)
            if status.strip() != "fully-qualified":
                continue
            points = [int(code, 16) for code in codes.split()]
            emoji = "".join(map(chr, points))
            _, version, name = comment.strip().split(" ", 2)
            key = tuple(p for p in points if p not in TONES and p != VARIATION)
            tones = [p for p in points if p in TONES]
            if not tones:
                bases.append((key, emoji, name, GROUPS.index(group), version.lstrip("E")))
            elif len(set(tones)) == 1:
                variants.setdefault(key, {})[TONES.index(tones[0])] = emoji

    rank = {emoji.replace(chr(VARIATION), ""): position + 1 for position, emoji in enumerate(POPULAR)}
    lines = []
    for key, emoji, fallback_name, group_index, version in bases:
        entry = annotation(emoji)
        name = (entry.get("tts") or [fallback_name])[0]
        name_words = set(name.lower().replace(":", " ").split())
        keywords = [k for k in entry.get("default", []) if k.lower() not in name_words and k.lower() != name.lower()]
        if len(key) == 2 and all(0x1F1E6 <= p <= 0x1F1FF for p in key):
            # A country's flag is two letters in disguise: U and S.
            keywords.append("".join(chr(p - 0x1F1E6 + ord("A")) for p in key))
        tones = variants.get(key, {})
        tone_text = " ".join(tones[i] for i in range(5)) if len(tones) == 5 else ""
        popularity = str(rank.get(emoji.replace(chr(VARIATION), ""), 0))
        lines.append("\t".join([emoji, name, "|".join(keywords), str(group_index), version, tone_text, popularity]))

    out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Quickly", "Resources", "emoji.tsv")
    with open(out, "w", encoding="utf-8") as file:
        file.write("\n".join(lines) + "\n")
    toned = sum(1 for line in lines if line.split("\t")[5])
    ranked = sum(1 for line in lines if line.split("\t")[6] != "0")
    missing = [e for e in POPULAR if e.replace(chr(VARIATION), "") not in {l.split("\t")[0].replace(chr(VARIATION), "") for l in lines}]
    if missing or ranked != len(set(POPULAR)):
        print("Popular list problems:", missing, ranked, len(POPULAR))
    print(f"Emoji {version_of_file}: {len(lines)} emoji, {toned} with skin tones, {os.path.getsize(out) // 1024} KB")


if __name__ == "__main__":
    main()
