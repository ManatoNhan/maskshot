"""sample_images/scripts/score.py と同じ集計で、判定だけ「正解の矩形の中の文字の画素（インク）を 98% 以上覆うか」にしたもの。

  python3 scripts/score_ink.py sample_images sample_images/predictions/<実行名> [--no-dictionary] [--exclude ID] [--misses]
"""
import argparse, json, pathlib, sys
from collections import defaultdict
import numpy as np
import zlib, struct
import subprocess, tempfile
BMP = pathlib.Path(tempfile.mkdtemp(prefix="score_ink_"))  # PNG を macOS の sips で BMP にして読む（Pillow が要らないように）
def read_bmp(path):
    d = open(path, "rb").read(); off = struct.unpack("<I", d[10:14])[0]
    w, h = struct.unpack("<ii", d[18:26]); bpp = struct.unpack("<H", d[28:30])[0] // 8
    stride = (w * bpp + 3) & ~3
    a = np.frombuffer(d[off:off + stride * abs(h)], np.uint8).reshape(abs(h), stride)[:, :w * bpp].reshape(abs(h), w, bpp)
    if h > 0: a = a[::-1]
    return a[:, :, [2, 1, 0]].astype(np.int32)
ap = argparse.ArgumentParser(); ap.add_argument("root"); ap.add_argument("pred_dir")
ap.add_argument("--coverage", type=float, default=0.98); ap.add_argument("--exclude", nargs="*", default=[])
ap.add_argument("--no-dictionary", action="store_true"); ap.add_argument("--misses", action="store_true")
a = ap.parse_args(); root = pathlib.Path(a.root) / "dataset"; pred = pathlib.Path(a.pred_dir)
IMG = {}
falses = []
def load(png, stem):
    if stem not in IMG:
        out = BMP / (stem + ".bmp")
        subprocess.run(["sips", "-s", "format", "bmp", str(png), "--out", str(out)], check=True, capture_output=True)
        IMG[stem] = read_bmp(out)
    return IMG[stem]
cat_tot, cat_hit = defaultdict(int), defaultdict(int); misses = []; fh = 0; nt = 0
def ink_mask(img, x, y, w, h):
    reg = img[y:y+h, x:x+w].astype(int)
    if reg.size == 0: return np.zeros((0, 0), bool)
    flat = reg.reshape(-1, 3); vals, counts = np.unique(flat, axis=0, return_counts=True)
    bg = vals[counts.argmax()]
    return np.abs(reg - bg).sum(axis=2) > 90
for gtp in sorted((root / "ground_truth").glob("*.json")):
    if gtp.stem in a.exclude: continue
    gt = json.loads(gtp.read_text()); pp = pred / gtp.name
    if not pp.exists(): continue
    img = load(root / gt["image"], gtp.stem)
    cov = np.zeros((gt["height"], gt["width"]), bool)
    for m in json.loads(pp.read_text())["masks"]:
        x, y, w, h = m["box"] if isinstance(m, dict) else m
        cov[max(0, int(y)):int(y + h), max(0, int(x)):int(x + w)] = True
    for it in gt["items"]:
        if a.no_dictionary and it["requires_dictionary"]: continue
        ok = True
        for x, y, w, h in it["boxes"]:
            ink = ink_mask(img, x, y, w, h)
            if ink.sum() == 0: continue
            if cov[y:y+h, x:x+w][ink].mean() < a.coverage: ok = False
        cat_tot[it["category"]] += 1; cat_hit[it["category"]] += ok
        if not ok: misses.append((it["id"], it["category"], it["text"], ",".join(it["tags"])))
    for ng in gt["negatives"]:
        nt += 1; area = sum(w*h for _,_,w,h in ng["boxes"]) or 1
        if sum(cov[y:y+h, x:x+w].sum() for x,y,w,h in ng["boxes"]) / area >= 0.5:
            fh += 1; falses.append((ng["id"], ng["reason"], ng["text"]))
print(json.dumps({"hit": sum(cat_hit.values()), "tot": sum(cat_tot.values()), "neg": fh, "negtot": nt,
                  "cats": {c: [cat_hit[c], cat_tot[c]] for c in cat_tot}}, ensure_ascii=False))
if a.misses:
    for m in misses: print(*m, file=sys.stderr)
    for f in falses: print("誤検出", *f, file=sys.stderr)
