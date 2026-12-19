#!/usr/bin/env python3
"""shapes.txt からアイコンの SVG を書き出す。

    python3 design/export.py

書き出すもの（このファイルと同じフォルダ）:
    eider-icon.svg          背景なしのアイコン
    eider-icon-preview.svg  背景色を敷いたプレビュー
    layers/NN-部位名.svg     部位ごとの SVG
"""
import pathlib
import shutil

here = pathlib.Path(__file__).resolve().parent
background = None
shapes = []  # (部位名, 色, パス)
for line in (here / "shapes.txt").read_text().splitlines():
    if not line.strip() or line.startswith("#"):
        continue
    name, color, *rest = line.split(" ", 2)
    if name == "background":
        background = color
    else:
        shapes.append((name, color, rest[0]))

head = '<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">\n'


def element(name, color, d):
    return f'  <path id="{name}" fill="{color}" fill-rule="evenodd" d="{d}"/>\n'


body = "".join(element(*s) for s in shapes)
(here / "eider-icon.svg").write_text(head + body + "</svg>\n")
rect = f'  <rect width="1024" height="1024" fill="{background}"/>\n' if background else ""
(here / "eider-icon-preview.svg").write_text(head + rect + body + "</svg>\n")

layers = here / "layers"
shutil.rmtree(layers, ignore_errors=True)
layers.mkdir()
for i, s in enumerate(shapes, 1):
    (layers / f"{i:02d}-{s[0]}.svg").write_text(head + element(*s) + "</svg>\n")

print(f"書き出し: eider-icon.svg, eider-icon-preview.svg, layers/（{len(shapes)} 部位）")
