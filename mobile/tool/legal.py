"""Turns the texts in mobile/legal/ into assets/legal.json, which the app shows
offline, and into the two web pages legal/*.html to put online. Run it after
changing a text: python3 mobile/tool/legal.py

Reads only: # ## - **bold** [text](url)."""
import html, json, re
from pathlib import Path

D = Path(__file__).resolve().parent.parent / "legal"
INLINE = re.compile(r"\*\*(.+?)\*\*|\[([^\]]+)\]\((https://[^)\s]+)\)|([\w.]+@[\w.]+\.\w+)")

def spans(text, bold=False):
    out, at = [], 0
    def add(x, **kw):
        if x:
            out.append({"x": x, **({"b": True} if bold else {}), **kw})
    for m in INLINE.finditer(text):
        add(text[at:m.start()])
        if m[1] is not None:
            out.extend(spans(m[1], True))
        elif m[3]:
            add(m[2], u=m[3])
        else:
            add(m[4], u="mailto:" + m[4])
        at = m.end()
    add(text[at:])
    return out

def blocks(md):
    out = []
    for line in md.split("\n"):
        line = line.rstrip()
        if not line:
            continue
        for mark, kind in (("## ", "h2"), ("# ", "h1"), ("- ", "li")):
            if line.startswith(mark):
                out.append({"t": kind, "s": spans(line[len(mark):])})
                break
        else:
            out.append({"t": "p", "s": spans(line)})
    return out

def to_html(bl):
    out, in_list = [], False
    for b in bl:
        body = "".join(
            (lambda t: f'<a href="{html.escape(s["u"])}">{t}</a>' if "u" in s else t)(
                f"<strong>{html.escape(s['x'])}</strong>" if s.get("b") else html.escape(s["x"], quote=False))
            for s in b["s"])
        if b["t"] == "li" and not in_list:
            out.append("<ul>"); in_list = True
        if b["t"] != "li" and in_list:
            out.append("</ul>"); in_list = False
        out.append(f"<{b['t']}>{body}</{b['t']}>")
    if in_list:
        out.append("</ul>")
    return "\n".join(out)

CSS = """
:root{color-scheme:light dark;--bg:#fff;--fg:#1b1f1d;--soft:#55605b;--line:#d8dedb;--link:#00694a}
@media(prefers-color-scheme:dark){:root{--bg:#121513;--fg:#e8ebe9;--soft:#a3aea9;--line:#313834;--link:#6fd3a8}}
*{box-sizing:border-box}
body{margin:0;background:var(--bg);color:var(--fg);font:17px/1.7 system-ui,"Noto Sans Bengali",sans-serif}
main{max-width:42rem;margin:0 auto;padding:24px 16px 64px}
nav{display:flex;gap:16px;border-bottom:1px solid var(--line);padding-bottom:12px}
h1{font-size:1.65rem;line-height:1.35;margin:32px 0 12px}
h2{font-size:1.15rem;line-height:1.45;margin:32px 0 8px}
p,ul{margin:0 0 14px}ul{padding-left:1.25rem}li{margin-bottom:6px}
a{color:var(--link);overflow-wrap:anywhere}
section+section{border-top:1px solid var(--line);margin-top:48px}
"""

def page(title, bn, en):
    return f"""<!doctype html>
<html lang="bn">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>{html.escape(title)}</title>
<style>{CSS}</style>
</head>
<body>
<main>
<nav><a href="#bn">বাংলা</a><a href="#en" lang="en">English</a></nav>
<section id="bn" lang="bn">
{to_html(bn)}
</section>
<section id="en" lang="en">
{to_html(en)}
</section>
</main>
</body>
</html>
"""

read = lambda n: (D / n).read_text(encoding="utf-8")
bn, en = blocks(read("privacy-policy.bn.md")), blocks(read("privacy-policy.en.md"))
(D / "privacy-policy.html").write_text(page("Privacy policy – Daily News for BCS Preparation", bn, en), encoding="utf-8")
contact = read("contact-and-sources.md")
cut = contact.index("# Contact and news sources")
cbn, cen = blocks(contact[:cut]), blocks(contact[cut:])
(D / "contact-and-sources.html").write_text(page("Contact and news sources – Daily News for BCS Preparation", cbn, cen), encoding="utf-8")
(D.parent / "assets" / "legal.json").write_text(json.dumps({
    "privacy": {"version": "1.0", "date": "2026-12-22", "bn": bn, "en": en},
    "contact": {"bn": cbn, "en": cen},
}, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")

# Both languages must say the same things in the same order.
shape = lambda b: [x["t"] for x in b]
links = lambda b: [s["u"] for x in b for s in x["s"] if "u" in s]
for name, a, b in (("privacy", bn, en), ("contact", cbn, cen)):
    print(name, "same structure:", shape(a) == shape(b), "| same links:", links(a) == links(b), "|", len(a), "blocks,", len(links(a)), "links")
    if shape(a) != shape(b):
        for i, (x, y) in enumerate(zip(shape(a), shape(b))):
            if x != y:
                print(i, x, y, a[i]["s"][0]["x"][:50], "|", b[i]["s"][0]["x"][:50]); break
