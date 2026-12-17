#!/usr/bin/env python3
"""Build a NeXT-style Help directory (TableOfContents.rtf, Index.rtfd,
<page>.rtfd/TXT.rtf) for NXTHelpPanel from translated XLP chapters.

usage: xlp2nxhelp.py <help-dir-with-xlp-and-maps> <english-Help-dir> <out-dir>

The maps (WS-map-*.json) list, for every XLP section, the original pages
it replaces: [{"file":..., "section":..., "pages":[...]}].  Each section
becomes one article, saved under the path of its first page so the
original layout (Tasks/<Group>/<Page>.rtfd) is kept.  The table of
contents follows the order of the English TableOfContents.rtf.
"""
import glob, html.parser, json, os, re, shutil, sys

SRC, EN, OUT = sys.argv[1:4]

GROUP_TITLES = {
    "GettingStarted": "はじめに", "Basics": "基本操作",
    "WorkingWithApps": "アプリケーションを使う",
    "WorkingWithFiles": "ファイルとフォルダを扱う",
    "InspectingFiles": "ファイルとフォルダを調べる",
    "WorkingText": "テキストを扱う", "WorkingWithDisks": "ディスクを扱う",
    "CustomizingWorkspace": "ワークスペースをカスタマイズする",
    "KeyboardShortcuts": "キーボードで操作する", "PowerKeys": "キーボードで操作する",
    "TipsWorkspace": "ワークスペースのヒント", "AndDidYouKnow": "知っておくと便利なこと",
    "Reference": "リファレンス", "Menus": "メニュー", "Panels": "ウインドウとパネル",
}

def rtf_text(s):
    out = []
    for ch in s:
        o = ord(ch)
        if ch in "\\{}":
            out.append("\\" + ch)
        elif ch == "\t":
            out.append("\\tab ")
        elif o < 128:
            out.append(ch)
        elif o < 0x10000:
            out.append("\\u%d " % (o if o < 32768 else o - 65536))
        else:  # outside the BMP: surrogate pair
            o -= 0x10000
            for u in (0xD800 + (o >> 10), 0xDC00 + (o & 0x3FF)):
                out.append("\\u%d " % (u - 65536))
    return "".join(out)

HEAD = ("{\\rtf1\\ansi\\uc0{\\fonttbl\\f0\\fswiss NotoSansCJKjp-Regular;\\f1\\fmodern Keith-Medium;}\n"
        "{\\colortbl;\\red0\\green0\\blue0;\\red31\\green65\\blue116;}\n")

def link(path, n):
    return ("{{\\NeXTHelpLink%d \\markername ;\\linkFilename %s;\\linkMarkername ;}\n\xac}"
            % (n, path))

class Body(html.parser.HTMLParser):
    """XLP body -> RTF paragraphs."""
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.out = []          # finished RTF
        self.cur = []          # current paragraph text (RTF)
        self.lists = []        # stack of ["ul"|"ol", counter]
        self.box = None        # note/caution/information/listing
    def para(self, indent=None):
        txt = "".join(self.cur)
        # no leading/trailing blanks or line breaks (they would add
        # empty lines or a stray backslash)
        while True:
            t = txt.strip(" ")
            if t.startswith("\\\n"): t = t[2:]
            elif t.endswith("\\\n"): t = t[:-2]
            if t == txt: break
            txt = t
        self.cur = []
        if not txt:
            return
        if indent is None:
            indent = "\\fi0\\li360"
        self.out.append("\\pard" + indent + "\\fs24 " + txt + "\\\n\\\n")
    def handle_starttag(self, tag, attrs):
        if tag == "b": self.cur.append("{\\b ")
        elif tag == "i": self.cur.append("{\\i ")
        elif tag in ("code", "url"): self.cur.append("{\\f1 ")
        elif tag == "br": self.cur.append("\\\n")
        elif tag in ("ul", "ol"):
            self.para(); self.lists.append([tag, 0])
        elif tag == "li":
            self.para(self.li_indent())
            kind = self.lists[-1] if self.lists else ["ul", 0]
            kind[1] += 1
            self.cur.append(("%d.\\tab " % kind[1]) if kind[0] == "ol" else "\\u8226 \\tab ")
        elif tag in ("note", "caution", "information", "listing"):
            self.para(); self.box = tag
            label = {"note": "注", "caution": "注意", "information": "参考", "listing": "例"}[tag]
            self.cur.append("{\\b " + rtf_text(label) + ":} ")
    def li_indent(self):
        depth = max(len(self.lists), 1)
        return "\\fi-360\\li%d\\tx%d" % (360 + 360 * depth, 360 + 360 * depth)
    def handle_endtag(self, tag):
        if tag in ("b", "i", "code", "url"): self.cur.append("}")
        elif tag == "li": self.para(self.li_indent())
        elif tag in ("ul", "ol"):
            self.para(self.li_indent())
            if self.lists: self.lists.pop()
        elif tag in ("note", "caution", "information", "listing"):
            self.para("\\fi0\\li720"); self.box = None
    def handle_data(self, data):
        data = re.sub(r"\s+", " ", data.replace("\n", " "))
        if not "".join(self.cur).strip() and not self.cur:
            data = data.lstrip()
        self.cur.append(rtf_text(data))
    def result(self):
        self.para()
        return "".join(self.out)

def article(title, body_xlp):
    b = Body(); b.feed(body_xlp); b.close()
    return (HEAD + "\\pard\\li360\\f0\\b\\fs36 " + rtf_text(title) + "\\b0\\\n\\\n"
            + b.result() + "}\n")

def sections(path):
    s = open(path, encoding="utf-8").read()
    return {m.group(1): m.group(2) for m in
            re.finditer(r'<section name="([^"]*)">(.*?)</section>', s, re.S)}

# English TOC order: list of page paths
en_toc = open(os.path.join(EN, "TableOfContents.rtf"), encoding="latin-1").read()
order = re.findall(r"\\linkFilename ([^;]+);", en_toc)
rank = {p: i for i, p in enumerate(order)}

entries = []   # (rank, group, title, page)
for mp in sorted(glob.glob(os.path.join(SRC, "WS-map-*.json"))):
    prev_rank, prev_dir, extra = -1, None, 0
    for e in json.load(open(mp, encoding="utf-8")):
        secs = sections(os.path.join(SRC, e["file"]))
        if e["section"] not in secs:
            print("missing section:", e["file"], e["section"], file=sys.stderr)
            continue
        if e["pages"]:
            page = e["pages"][0]
            if not page.endswith(".rtfd"):
                page += ".rtfd"
        else:
            # A page written for NEXTSPACE-J: put it next to the previous one.
            extra += 1
            page = "%s/NSJ%d.rtfd" % (prev_dir, extra)
        dst = os.path.join(OUT, page)
        os.makedirs(dst, exist_ok=True)
        open(os.path.join(dst, "TXT.rtf"), "w", encoding="latin-1").write(
            article(e["section"], secs[e["section"]]))
        parts = page.split("/")
        group = parts[1] if parts[0] == "Tasks" else parts[1] if parts[1] in ("Menus", "Panels") else parts[1]
        known = [rank[q] for q in (p if p.endswith(".rtfd") else p + ".rtfd" for p in e["pages"])
                 if q in rank]
        if known:
            r = min(known)
        else:
            # NSJn or a named page written for NEXTSPACE-J: after the previous one
            r = prev_rank + 0.01
        prev_rank, prev_dir = r, os.path.dirname(page)
        entries.append((r, group, e["section"], page))

entries.sort(key=lambda x: x[0])

# Objects prolog: the panel jumps here in help mode
prolog = "Objects/Prolog.rtfd"
if not any(p == prolog for *_, p in entries):
    os.makedirs(os.path.join(OUT, prolog), exist_ok=True)
    open(os.path.join(OUT, prolog, "TXT.rtf"), "w", encoding="latin-1").write(article(
        "メニューとパネル",
        "ここからは、ワークスペースのメニューの各コマンドと、ウインドウやパネルを一つずつ説明します。"
        "左の目次から項目を選んでください。"))
    first_obj = next((i for i, e in enumerate(entries) if e[3].startswith("Objects/")), len(entries))
    entries.insert(first_obj, (-1, "Prolog", "メニューとパネル", prolog))

toc = [HEAD, "\\pard\\tx360\\tx720\\f0\\fs24\n"]
n, last = 0, None
for _, group, title, page in entries:
    gt = GROUP_TITLES.get(group)
    if group != "Prolog" and gt and gt != last:
        toc.append("{" + link(page, n) + "\\b \\tab " + rtf_text(gt) + "\\b0 \\\n}\n"); n += 1
        last = gt
        if os.path.basename(page).startswith("Intro"):
            continue   # the group heading opens the introduction
    if group == "Prolog":
        toc.append("{" + link(page, n) + "\\b \\tab " + rtf_text(title) + "\\b0 \\\n}\n"); n += 1
        last = None
        continue
    toc.append("{" + link(page, n) + "\\tab \\tab " + rtf_text(title) + "\\\n}\n"); n += 1
toc.append("{" + link("Index.rtfd", n) + "\\b \\tab " + rtf_text("索引") + "\\b0 \\\n}\n"); n += 1
toc.append("}\n")
open(os.path.join(OUT, "TableOfContents.rtf"), "w", encoding="latin-1").write("".join(toc))

# Index: every article title, sorted
idx = [HEAD, "\\pard\\f0\\fs24\n"]
for i, (_, _, title, page) in enumerate(sorted(entries, key=lambda e: e[2])):
    idx.append(link(page, i) + rtf_text(title) + "\\\n")
idx.append("}\n")
os.makedirs(os.path.join(OUT, "Index.rtfd"), exist_ok=True)
open(os.path.join(OUT, "Index.rtfd", "TXT.rtf"), "w", encoding="latin-1").write("".join(idx))
print("articles:", len(entries))
