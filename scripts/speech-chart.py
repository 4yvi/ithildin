#!/usr/bin/env python3
"""Draws docs/speech.svg and docs/speech-ru.svg, the comparison of speech models in the README, to look like the open notch.

The colours are those of IthildinKit/RGBA.swift and Panel/PanelParts.swift, the pixels those of PixelCore/Art.swift.
"""
from pathlib import Path

WALL, TEXT, DIM, LINE, OFF = "#4a4f9c", "#f1f1f3", "#a0a0ab", "#26262c", "#2a2a31"
GREEN, YELLOW, RED = "#4cd98a", "#ffc14d", "#ff5a4d"
MIC = ["...###...", "..#####..", "..#####..", "..#####..", "#.#####.#", "#.#####.#", "#..###..#", ".#.....#.", "..#####..",
       "....#....", "..#####.."]
SHEET = ["#######..", "#.....##.", "#.....###", "#.......#", "#.#####.#", "#.......#", "#.#####.#", "#.......#", "#.#####.#",
         "#.......#", "#########"]
# Name, percent that differs from the majority, seconds for 50 minutes of sound, colour of the model as a whole.
MODELS = [("GigaAM v4", 6.5, 40, GREEN), ("TinyASR", 10.8, 34, YELLOW), ("Whisper", 12.9, 135, YELLOW), ("Apple", 25.1, 107, RED)]
CELLS, PERCENT_PER_CELL, SECONDS_PER_CELL = 20, 1.25, 7
TEXTS = {
    "speech.svg": {
        "title": "Four speech models, the same recordings", "note": "Tested on Russian speech. The shorter the bar, the better",
        "words": "Disagrees with the majority", "time": "Time for 50 min of sound",
        "verdict": ["best", "fair", "fair", "poor"], "percent": lambda x: f"{x:.1f}%",
        "seconds": lambda s: f"{s} s" if s < 60 else f"{s // 60} min {s % 60} s"},
    "speech-ru.svg": {
        "title": "Четыре модели, одни и те же записи", "note": "Проверено на русской речи. Чем короче полоска, тем лучше",
        "words": "Расходится с большинством", "time": "Время на 50 мин звука",
        "verdict": ["лучше всех", "нормально", "нормально", "плохо"], "percent": lambda x: f"{x:.1f}%".replace(".", ","),
        "seconds": lambda s: f"{s} с" if s < 60 else f"{s // 60} мин {s % 60} с"},
}


def art(rows, x, y, size, colour):
    d = "".join(f"M{x + i * size:g} {y + j * size:g}h{size + 0.03:g}v{size + 0.03:g}h-{size + 0.03:g}z"
                for j, row in enumerate(rows) for i, cell in enumerate(row) if cell == "#")
    return f'<path d="{d}" fill="{colour}"/>'


def bar(x, y, lit, colour):
    return "".join(f'<rect x="{x + i * 8}" y="{y}" width="6" height="14" fill="{colour if i < lit else OFF}"/>' for i in range(CELLS))


def grade(value, values):
    """In each column by itself: the best is green, the worst is red."""
    return GREEN if value == min(values) else RED if value == max(values) else YELLOW


def text(x, y, words, size=15, colour=TEXT, weight=400):
    return f'<text x="{x}" y="{y}" fill="{colour}" font-size="{size}" font-weight="{weight}">{words}</text>'


def chart(t):
    edge = "M0 1H48Q60 1 60 13V382Q60 410 88 410H792Q820 410 820 382V13Q820 1 832 1H880"
    out = [
        '<svg xmlns="http://www.w3.org/2000/svg" width="880" height="460" viewBox="0 0 880 460" role="img" '
        f'aria-label="{t["title"]}" font-family="-apple-system,BlinkMacSystemFont,SF Pro Text,Segoe UI,Helvetica,Arial,sans-serif">',
        '<defs><filter id="glow" x="-10%" y="-10%" width="120%" height="125%"><feGaussianBlur stdDeviation="11"/></filter></defs>',
        f'<rect width="880" height="460" fill="{WALL}"/>',
        f'<path d="{edge}" fill="none" stroke="{GREEN}" stroke-width="9" opacity="0.6" filter="url(#glow)"/>',
        f'<path d="{edge}" fill="#000" stroke="{GREEN}" stroke-width="1.5"/>', f'<rect width="880" height="1" fill="{GREEN}"/>',
        art(SHEET, 90, 30, 4, GREEN), text(146, 50, t["title"], 21, weight=600), text(146, 73, t["note"], 15, DIM),
        f'<rect x="88" y="96" width="704" height="1" fill="{LINE}"/>',
        text(268, 126, t["words"], 14, DIM), text(534, 126, t["time"], 14, DIM)]
    for i, (name, percent, seconds, colour) in enumerate(MODELS):
        y = 146 + i * 62
        out += [
            art(MIC, 92, y, 3, colour), text(134, y + 14, name, 16, weight=600), text(134, y + 33, t["verdict"][i], 13, colour),
            bar(268, y + 8, round(percent / PERCENT_PER_CELL), grade(percent, [m[1] for m in MODELS])), text(438, y + 20, t["percent"](percent), 15),
            bar(534, y + 8, round(seconds / SECONDS_PER_CELL), grade(seconds, [m[2] for m in MODELS])), text(704, y + 20, t["seconds"](seconds), 15)]
    return "\n".join(out + ["</svg>", ""])


for file, texts in TEXTS.items():
    (Path(__file__).parent.parent / "docs" / file).write_text(chart(texts), encoding="utf-8")
