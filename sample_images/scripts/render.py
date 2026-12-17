"""Render validation screens (HTML) to PNG and write ground-truth JSON.

Markup inside templates:
  <x-pii c="category" t="tag1,tag2" d="1">text</x-pii>   -> must be masked (d="1": needs dictionary)
  <x-neg r="reason">text</x-neg>                           -> must NOT be masked
"""
import json, sys, pathlib
from PIL import Image
from playwright.sync_api import sync_playwright

sys.path.insert(0, str(pathlib.Path(__file__).parent))
from templates import TEMPLATES, CATEGORY_JA

OUT = pathlib.Path(__file__).resolve().parent.parent / "dataset"
IMG = OUT / "images"
GT = OUT / "ground_truth"
IMG.mkdir(parents=True, exist_ok=True)
GT.mkdir(parents=True, exist_ok=True)

COLLECT_JS = """
() => {
  const root = document.getElementById('screen').getBoundingClientRect();
  const s = window.devicePixelRatio;
  const box = r => [Math.round((r.left-root.left)*s), Math.round((r.top-root.top)*s),
                    Math.round(r.width*s), Math.round(r.height*s)];
  const vis = r => r.width > 0 && r.height > 0;
  const pii = [...document.querySelectorAll('x-pii')].map(e => ({
    text: e.textContent, category: e.getAttribute('c'),
    tags: (e.getAttribute('t')||'').split(',').filter(Boolean),
    requires_dictionary: e.getAttribute('d') === '1',
    boxes: [...e.getClientRects()].filter(vis).map(box)}));
  const neg = [...document.querySelectorAll('x-neg')].map(e => ({
    text: e.textContent, reason: e.getAttribute('r') || '',
    boxes: [...e.getClientRects()].filter(vis).map(box)}));
  return {pii, neg};
}
"""

def main(only=None):
    manifest = []
    with sync_playwright() as p:
        browser = p.chromium.launch(channel="chrome")
        for t in TEMPLATES:
            if only and t["id"] not in only:
                continue
            ctx = browser.new_context(viewport={"width": t["width"], "height": 800},
                                      device_scale_factor=t.get("scale", 1))
            page = ctx.new_page()
            page.set_content(t["html"], wait_until="load")
            page.evaluate("document.fonts.ready")
            data = page.evaluate(COLLECT_JS)
            el = page.locator("#screen")
            path = IMG / f"{t['id']}.png"
            el.screenshot(path=str(path))
            iw, ih = Image.open(path).size
            s = t.get("scale", 1)
            items = []
            for i, it in enumerate(data["pii"], 1):
                it["id"] = f"{t['id']}#{i}"
                it["category_ja"] = CATEGORY_JA[it["category"]]
                items.append(it)
            negs = data["neg"]
            for i, it in enumerate(negs, 1):
                it["id"] = f"{t['id']}#n{i}"
            gt = {
                "image": f"images/{t['id']}.png",
                "title": t["title"],
                "scale": s,
                "width": iw,
                "height": ih,
                "difficulty_notes": t.get("notes", ""),
                "items": items,
                "negatives": negs,
            }
            (GT / f"{t['id']}.json").write_text(json.dumps(gt, ensure_ascii=False, indent=2))
            manifest.append({"id": t["id"], "title": t["title"], "scale": s,
                             "items": len(items), "negatives": len(negs)})
            ctx.close()
            print(f"{t['id']}: {len(items)} items, {len(negs)} negatives")
        browser.close()
    if not only:
        (OUT / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2))

if __name__ == "__main__":
    main(sys.argv[1:] or None)
