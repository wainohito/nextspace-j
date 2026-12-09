# 2x pages for HiDPI (waifu2x)

NEXTSPACE's images were drawn for 72 dpi (scale factor 1.0). For scale
factors above 1 (Preferences > Scale, `GSScaleFactor`), the TIFF files
listed in `images.list` have a second page at twice the size (144 dpi):

- GNUstep (`NSImage`) chooses the page by the screen resolution, so at
  1.0 nothing changes and above 1 the 2x page is scaled down instead of
  the 1x page being scaled up.
- Workspace's window manager uses the largest page of a TIFF at a scale
  factor above 1.

The 2x pages are made by `make-2x.py` with
[waifu2x-ncnn-vulkan](https://github.com/nihui/waifu2x-ncnn-vulkan)
(MIT license) and its `models-cunet` model, which keeps the edges of
pixel art sharp. The first page is the original image (for old NeXT
images with a gray and a color page of one size, the color one).

```sh
# waifu2x-ncnn-vulkan from its release archive (needs Vulkan; Mesa's
# lavapipe works without a GPU)
Graphics/HiDPI/make-2x.py /path/to/waifu2x-ncnn-vulkan .            # all
Graphics/HiDPI/make-2x.py /path/to/waifu2x-ncnn-vulkan . path/to/image.tiff
```

A file whose pages already have two sizes is left as it is, so the script
can be run again after adding files to `images.list`. Not listed: help
documents and screenshots, test programs, cursors (see
`Frameworks/DesktopKit/Resources/Cursors/make-hidpi-cursors.py`) and the
icons made from NeXTSpirit (`Graphics/NeXTSpirit`).

## 日本語

拡大率 (環境設定 > 拡大率) が 1 より大きいとき用に、`images.list` の TIFF に
2 倍の大きさ (144 dpi) のページを足しています。2 倍のページは waifu2x
(models-cunet) で元の画像から作りました。1 ページ目は元の画像のままなので、
拡大率 1.0 の表示は変わりません。
