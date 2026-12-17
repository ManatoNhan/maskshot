"""Score MaskShot detections against the ground truth.

Usage:
  python3 scripts/score.py predictions/            # folder with <image id>.json per image
  python3 scripts/score.py predictions/ --coverage 0.95

Prediction file format (one per image, same name as the ground truth, e.g. 01_mail_inbox.json):
  {"masks": [[x, y, w, h], ...]}                    # or
  {"masks": [{"box": [x, y, w, h], "category": "person"}, ...]}
Coordinates are pixels of the PNG (origin top-left), same as ground_truth/*.json.

Rules
  detected   : the union of predicted boxes covers >= --coverage of every box of the item
  false hit  : a negative whose area is covered >= --neg-overlap by predicted boxes
  Unmarked text is ignored (neither rewarded nor penalised).
"""
import argparse, json, pathlib, sys
from collections import defaultdict
import numpy as np

ROOT = pathlib.Path(__file__).resolve().parent.parent / "dataset"


def load_masks(p):
    data = json.loads(p.read_text())
    out = []
    for m in data.get("masks", []):
        out.append(m["box"] if isinstance(m, dict) else m)
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("pred_dir")
    ap.add_argument("--coverage", type=float, default=0.98)
    ap.add_argument("--neg-overlap", type=float, default=0.5)
    ap.add_argument("--exclude", nargs="*", default=[], help="image ids to skip, e.g. 24_long_member_list")
    ap.add_argument("--no-dictionary", action="store_true", help="exclude items that need a dictionary")
    a = ap.parse_args()
    pred_dir = pathlib.Path(a.pred_dir)

    cat_tot, cat_hit = defaultdict(int), defaultdict(int)
    tag_tot, tag_hit = defaultdict(int), defaultdict(int)
    misses, false_hits = [], []
    neg_tot = 0
    per_image = []
    for gtp in sorted((ROOT / "ground_truth").glob("*.json")):
        if gtp.stem in a.exclude:
            continue
        gt = json.loads(gtp.read_text())
        img_tot = img_hit = 0
        pp = pred_dir / gtp.name
        if not pp.exists():
            print(f"[skip] no prediction for {gtp.stem}", file=sys.stderr)
            continue
        cov = np.zeros((gt["height"], gt["width"]), dtype=bool)
        for x, y, w, h in load_masks(pp):
            x0, y0 = max(0, int(x)), max(0, int(y))
            cov[y0:int(y + h), x0:int(x + w)] = True
        for it in gt["items"]:
            if a.no_dictionary and it["requires_dictionary"]:
                continue
            ok = True
            for x, y, w, h in it["boxes"]:
                region = cov[y:y + h, x:x + w]
                if region.size == 0 or region.mean() < a.coverage:
                    ok = False
            img_tot += 1
            img_hit += ok
            c = it["category"]
            cat_tot[c] += 1
            cat_hit[c] += ok
            for t in it["tags"]:
                tag_tot[t] += 1
                tag_hit[t] += ok
            if not ok:
                misses.append((it["id"], c, it["text"], ",".join(it["tags"])))
        per_image.append((gtp.stem, img_hit, img_tot))
        for ng in gt["negatives"]:
            neg_tot += 1
            area = sum(w * h for _, _, w, h in ng["boxes"]) or 1
            hit = sum(cov[y:y + h, x:x + w].sum() for x, y, w, h in ng["boxes"])
            if hit / area >= a.neg_overlap:
                false_hits.append((ng["id"], ng["reason"], ng["text"]))

    tot, hit = sum(cat_tot.values()), sum(cat_hit.values())
    print(f"\n検出率（全体）: {hit}/{tot} = {hit / max(tot, 1):.1%}")
    print(f"誤検出（negatives を隠した数）: {len(false_hits)}/{neg_tot}\n")
    print("カテゴリ別")
    for c in sorted(cat_tot):
        print(f"  {c:13s} {cat_hit[c]:4d}/{cat_tot[c]:<4d} {cat_hit[c] / cat_tot[c]:.1%}")
    print("\n画像別")
    for i, h, t in per_image:
        print(f"  {i:28s} {h:4d}/{t:<4d}")
    print("\n難しさのタグ別（見落としがあったものだけ）")
    for t in sorted(tag_tot, key=lambda t: tag_hit[t] / tag_tot[t]):
        if tag_hit[t] < tag_tot[t]:
            print(f"  {t:20s} {tag_hit[t]}/{tag_tot[t]}")
    print("\n見落とし")
    for m in misses:
        print("  ", *m)
    print("\n誤検出")
    for f in false_hits:
        print("  ", *f)


if __name__ == "__main__":
    main()
