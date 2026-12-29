#!/usr/bin/env python3
"""Draws docs/speech.svg and docs/speech-ru.svg: the comparison of speech models in the README."""
from pathlib import Path

GREEN, YELLOW, RED = "#5fd38a", "#ffd24a", "#ff7b6b"
# Name, words of 100 that differ from the majority, seconds for 50 minutes of sound, colour.
MODELS = [("GigaAM v4", 6.1, 40, GREEN), ("TinyASR", 11.0, 34, YELLOW), ("Whisper", 13.2, 135, YELLOW), ("Apple", 24.4, 88, RED)]
TEXTS = {
    "speech.svg": {
        "title": "Four speech models on the same recordings", "note": "Shorter is better in both charts",
        "words": "Disagrees with the majority", "time": "Time for 50 minutes of sound",
        "verdict": ["best", "fair", "fair", "poor"], "percent": lambda x: f"{x:.1f}%",
        "seconds": lambda s: f"{s} s" if s < 60 else f"{s // 60} min {s % 60} s"},
    "speech-ru.svg": {
        "title": "Четыре модели на одних и тех же записях", "note": "На обоих графиках чем короче, тем лучше",
        "words": "Расходится с большинством", "time": "Время на 50 минут звука",
        "verdict": ["лучше всех", "нормально", "нормально", "плохо"], "percent": lambda x: f"{x:.1f}%".replace(".", ","),
        "seconds": lambda s: f"{s} с" if s < 60 else f"{s // 60} мин {s % 60} с"},
}


def chart(t):
    out = [
        '<svg xmlns="http://www.w3.org/2000/svg" width="880" height="350" viewBox="0 0 880 350" role="img" '
        f'aria-label="{t["title"]}" font-family="-apple-system,BlinkMacSystemFont,Segoe UI,Helvetica,Arial,sans-serif">',
        '<rect width="880" height="350" rx="14" fill="#0a2540"/>',
        f'<text x="32" y="48" fill="#fff" font-size="24" font-weight="600">{t["title"]}</text>',
        f'<text x="32" y="74" fill="#b9cde0" font-size="15">{t["note"]}</text>',
        f'<text x="176" y="116" fill="#8fd3ff" font-size="15" font-weight="600">{t["words"]}</text>',
        f'<text x="544" y="116" fill="#8fd3ff" font-size="15" font-weight="600">{t["time"]}</text>']
    for i, (name, words, seconds, colour) in enumerate(MODELS):
        y = 134 + i * 52
        out += [
            f'<text x="32" y="{y + 15}" fill="#fff" font-size="16" font-weight="600">{name}</text>',
            f'<text x="32" y="{y + 33}" fill="{colour}" font-size="13">{t["verdict"][i]}</text>',
            f'<rect x="176" y="{y}" width="{words / 24.4 * 250:.0f}" height="30" rx="3" fill="{colour}"/>',
            f'<text x="{176 + words / 24.4 * 250 + 10:.0f}" y="{y + 21}" fill="#fff" font-size="16">{t["percent"](words)}</text>',
            f'<rect x="544" y="{y}" width="{seconds / 135 * 190:.0f}" height="30" rx="3" fill="{colour}"/>',
            f'<text x="{544 + seconds / 135 * 190 + 10:.0f}" y="{y + 21}" fill="#fff" font-size="16">{t["seconds"](seconds)}</text>']
    return "\n".join(out + ["</svg>", ""])


for name, texts in TEXTS.items():
    (Path(__file__).parent.parent / "docs" / name).write_text(chart(texts), encoding="utf-8")
