# NeXTSpirit icons

NEXTSPACE-J uses icons from the **NeXTSpirit** icon sets by
**Gaël Élégoët (Galgot)**: folders, home, recycler, Terminal, Preferences
and others (see `icons.map`). Each icon is a TIFF with a 1x page and a
2x page for HiDPI screens (GSScaleFactor).

- NeXTSpirit (2014): http://galgot.free.fr/wordpress/?p=1380
- NeXTSpirit Set 2 (2014): http://galgot.free.fr/wordpress/?p=1410
- The author offered the icons to NEXTSPACE, "for using free as you like,
  that can be modified as you like":
  https://github.com/trunkmaster/nextspace/discussions/385
- The author's 48x48 versions are part of the GNUstep "Heritage" theme
  (gnustep/themes, Heritage.theme, GSThemeAuthors "Gaël Élégoët,
  Riccardo Mottola", GSThemeLicense "GPL v2+").

The icons are inspired by the original NeXTSTEP icons of Keith Ohlfs and
Susan Kare. NeXT logos are not used.

## Rebuilding

`make-icons.py` writes the icons listed in `icons.map` into the source
tree, from:

1. the 1024x1024 PNGs of the RETINA sets (`NeXTSpirit-RETINA.dmg`,
   `NeXTSpirit-Set2-RETINA.dmg` on the pages above; extract with `7z x`
   and convert the `.icns` files with Pillow), named after the `.icns`
   without `-RETINA`;
2. the author's 48x48 TIFFs (`NextSpiritForGnustep.tar.zip` in the
   discussion above, or `Heritage_Artwork` in gnustep/themes).

```
python3 make-icons.py <png-dir> <heritage-48-dir> <nextspace-source-root>
```

The 48x48 versions are used for the 1x page; the hi-res originals are
toned (gamma per icon in `icons.map`) to match them.

## Mail

Mail's icon and the pictures of its buttons are made from NeXTSpirit's
Mail (only in the 512 set, `NeXTSpirit-512.dmg`; the addresses and the
stamp are redrawn, with no NeXT or Apple names), Recycler and FileManager,
with arrows, a pencil, a magnifying glass and a paper clip drawn in the
same manner: `Applications/Extra/Mail/Icons/make-mail-icons.py`
(`make icons PNG=<png-dir>` in Applications/Extra/Mail).

## Facets

Facets' icons (the app: a worksheet drawn as a cube of cells, with a
pencil; the document: a page with the cube) are drawn in the same manner
with Mail's helpers and its pencil; no NeXTSpirit picture is used:
`Applications/Extra/Facets/Icons/make-facets-icons.py` (`make icons` in
Applications/Extra/Facets).

## WriteMDOL

WriteMDOL's icons (a page with a Markdown heading and an outline; the app
has a pencil) are drawn in the same manner, with no NeXTSpirit picture:
`Applications/Extra/WriteMDOL/Icons/make-writemdol-icons.py` (`make icons`
in Applications/Extra/WriteMDOL).

---

NEXTSPACE-J のフォルダ・ホーム・ごみ箱・ターミナル・環境設定などのアイコンは、
Gaël Élégoët (Galgot) さんの NeXTSpirit アイコンセットを使っています。
作者が NEXTSPACE に自由な利用・改変を認めて提供したもの（上記 discussions #385）で、
48x48 版は GNUstep の Heritage テーマに GPL v2+ で収録されています。
各アイコンは等倍と2倍のページを持つ TIFF で、HiDPI（GSScaleFactor）で2倍のページが使われます。
