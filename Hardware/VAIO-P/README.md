# VAIO type P（VPCP11・VGN-P）対応

NEXTSPACE-J の Debian 12 i386 版を、Sony VAIO type P（Atom Z5xx、GMA500）で
速く起動させ、GPU で描画と動画の再生をさせるための専用カーネルと設定です。
apt リポジトリの bookworm i386 に置いて、`apt upgrade` で更新できるようにします。

| パッケージ | 内容 |
|---|---|
| `linux-image-vaiop` | 専用カーネル（いまは `linux-image-6.1.195-vaiop-pb`）。新しく作ったカーネルに依存が移るので、`apt upgrade` で更新されます。`vaiop-poulsback` にも依存するので、元のドライバのカーネルから更新すると GPU のドライバも入ります |
| `linux-headers-vaiop` | そのヘッダ（DKMS を使うときだけ） |
| `vaiop-tuning` | GMA500 の機種だけの設定（下記）。ほかの機種では何もしません |
| `vaiop-poulsback` | Poulsback の OpenGL・VA-API・X ドライバと、その apt リポジトリ（下記） |

## 専用カーネル (kernel/)

```
kernel/build.sh OUT_DIR                          # パッケージを作る
kernel/build.sh config /boot/config-6.1.0-NN-686 # vaiop.config を作り直す
```

どの x86 の Debian でも作れます（amd64 では ARCH=i386 で作ります）。ソースは
kernel.org から取り、`patches/` を当てます。新しい版にするときは `build.sh` の
`V` を変え、同じ版を作り直すときは `REV` を 1 つ上げてください。メタパッケージ
（`linux-image-vaiop`・`linux-headers-vaiop`）の依存だけを変えるときは `MREV` を上げて
`kernel/build.sh meta OUT_DIR` で作ります（版は `$V-$REV$MREV~deb12`）。

GMA500 のドライバは [Poulsback](https://poulsback.in)（MIT /
GPL-2.0）のものです。リリースのカーネルの corresponding-source（`build.sh` の
`PB_TAG`・`PB_ID`・`PB_SHA` で固定）から `gma500.patch` とモジュールのソースを
取り、`drivers/gpu/drm/gma500` が `gma500_gfx.ko` の代わりに `poulsback.ko`
（KMS、SGX535 の 3D・2D、MSVDX の動画デコード）を作るようにします
（Poulsback の `tools/build-kernel.py` の `prepare_sources` と同じ手順）。
Poulsback は自前の 6.1.193 を使いますが、gma500・DRM スケジューラ・DRM の
ヘッダは 6.1.195 と同じなので、こちらの版に当てています。イメージは
`poulsback-kernel-uapi (= PB_UAPI)` を Provides するので、Poulsback の Mesa・
VA-API・X ドライバ（`vaiop-poulsback`）がそのまま入ります。Poulsback を新しく
するときは `PB_*` を変えます（uapi が上がったら `PB_UAPI` も）。カーネルの
名前は `6.1.195-vaiop-pb` で、前の `6.1.195-vaiop` は消えずに予備で残ります。

`vaiop.config` は Debian の 686 カーネルの設定から:

- VPCP11 の `lsmod`（`lsmod.vaiop`）にあるもので、起動に要るもの（PATA、ext4、
  USB、入力など）は組み込みにして、initramfs なしで起動します。
- ファームウェアが要るもの、いつもは使わないものはモジュールのままにします。
  VGN-P のハードウェア（Atheros の無線 LAN、Gobi の WWAN）と、よく使う USB
  機器（無線 LAN、シリアル、プリンタ、カードリーダ、CD）もモジュールで入れて
  あります。モジュールは機器があるときだけ読まれるので、起動は遅くなりません。
- 起動を遅くするもの（IMA、モジュール署名、デバッグ情報、休止状態）と、この
  機種にない GPU のドライバを外します。カーネルの圧縮は展開の速い LZ4 です。
- コンソールは書くことがあるときだけ画面を取ります
  (`FRAMEBUFFER_CONSOLE_DEFERRED_TAKEOVER`)。GRUB の起動画面が消えません。

`patches/0001-ehci-skip-bios-handoff-vaio-p.patch` は、この機種の BIOS が USB
（EHCI）を手放すのを待つ時間を省きます。

## vaiop-tuning

```
vaiop-tuning/build.sh OUT_DIR
```

GMA500（PCI 8086:8108 / 8109）があるときだけ、インストール時に次を入れます
（`vaiop-tuning status` で確認、`revert` / `apply` で外す・入れる）。

- 元の画面のドライバ（`gma500_gfx`、DRM ドライバ名 `gma500`）のときは、X サーバーを
  modesetting ドライバでアクセラレーションなしで動かす（`20-gma500.conf` は
  `MatchDriver "gma500"` の OutputClass なので、Poulsback のカーネルでは
  Poulsback の X ドライバが選ばれます）
- Poulsback の OpenGL（`poulsback-mesa`）がないときは GLX を読まない
  （元のドライバでは OpenGL は使えず、GLX を読むだけで 100 MB 以上のライブラリを
  読み込んでいました）。`poulsback-mesa` が入る・外れると dpkg のトリガで設定し直します
- 画面のドライバ（`poulsback`、なければ `gma500_gfx`）を起動の早い段階で読み込み、
  ログイン画面を早く出す
- GRUB の最初の項目を、専用カーネル（`linux-image-vaiop` が依存しているもの）を
  initramfs なしで起動するものにする
  （`/etc/grub.d/09_vaiop-fast`。ルートのパーティションを PARTUUID で探します）。
  / が普通のパーティション（`/dev/sdX`）の ext4 のときだけで、LVM や暗号化
  では作りません。続けて 2 回起動できなかったとき（カーネルが止まると
  `panic=10` で 10 秒後に再起動します）は、GRUB がこの項目を外し、次の
  Debian の項目（同じカーネルを initramfs で）が起動します。うまく起動すると
  `vaiop-fast-ok.service` が数えなおします。外れた項目は
  `sudo vaiop-tuning apply` で戻ります
- 起動を待たせるサービスを、起動時には動かさない: 辞書サーバの `dictd` と、
  ifupdown にループバックのほかに何もないときの `networking.service`
  （ネットワークは NetworkManager が受け持ちます）。止めたものは覚えておき、
  `revert` で元に戻します。ただし `dictd` は、NEXTSPACE-J のソケット
  （`nextspace-j-dictd.socket`、接続のたびに起動）があればそちらを使い、
  `revert` でもソケットのままにします

また SanDisk pSSD-P2 の書き込みキャッシュを切ります（有効だと書いたはずの
データが失われることがあります）。インストーラ ISO でも、パーティショナが
ディスクに書き込む前に同じディスクのキャッシュを切ります
（`Packaging/iso/profiles/default.preseed` の `partman/early_command`）。

## vaiop-poulsback

```
vaiop-poulsback/build.sh OUT_DIR
```

Poulsback のユーザー空間に依存するパッケージです: `poulsback-mesa`（OpenGL 2.1 /
OpenGL ES 2.0）、`poulsback-vaapi`（MSVDX で H.264・MPEG-2・MPEG-4・VC-1 を
デコード）、`xserver-xorg-video-poulsback`、それに `mpv`（`mpv --hwdec=vaapi`）。
Poulsback の apt リポジトリ（`/etc/apt/sources.list.d/vaiop-poulsback.sources`、
鍵は `/usr/share/keyrings/poulsback.gpg`、指紋 5D32 4F9C 4429 47D0 C8BD 7222
C1BA 28AA 9F16 F465）を入れて更新できるようにし、Poulsback 自身のカーネルと
それを引き込むメタパッケージ（`poulsback`、`poulsback-xorg` など）は
`/etc/apt/preferences.d/vaiop-poulsback` で入らないようにします。Poulsback の
uapi が上がった版は、専用カーネルを作り直すまで apt が保留します。

VPCP11 で（2026-12-23、Poulsback v0.1.0+beta）: OpenGL 2.1 が GPU で動き、
`mpv --hwdec=vaapi` で H.264 720p30 を CPU 29%（ソフトウェアでは 92%）で再生、
1080p30 も 34%。画面に出せるのは 30 fps ほどまでで、720p60 は半分のコマを
落とします。MPEG-4 ASP は VA-API で失敗します（ソフトウェアで十分速い）。
YouTube は TubeView（Applications/Extra/TubeView）で見られます。

## VAIO 用のインストーラ ISO

i386 の ISO に、専用カーネル・vaiop-tuning・vaiop-poulsback を加えたものです。

```
ISO_VARIANT=vaiop Packaging/iso/build-iso.sh bookworm DEB_DIR [OUTPUT_DIR]
```

`DEB_DIR` には、ふだんの i386 のパッケージに加えて、`kernel/build.sh`・
`vaiop-tuning/build.sh`・`vaiop-poulsback/build.sh` が作った `.deb` と、Poulsback の
`poulsback-mesa`・`poulsback-vaapi`・`xserver-xorg-video-poulsback` の `.deb`
（https://repo.poulsback.in/debian/bookworm から）を置きます。できるのは
`nextspace-j-DATE-i386-vaiop.iso` です。Debian の 686 カーネルも入るので、
専用カーネルで起動できないときはそちらで起動できます。
