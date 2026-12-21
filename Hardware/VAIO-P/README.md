# VAIO type P（VPCP11・VGN-P）対応

NEXTSPACE-J の Debian 12 i386 版を、Sony VAIO type P（Atom Z5xx、GMA500）で
速く起動させるための専用カーネルと設定です。apt リポジトリの bookworm i386 に
置いて、`apt upgrade` で更新できるようにします。

| パッケージ | 内容 |
|---|---|
| `linux-image-vaiop` | 専用カーネル（いまは `linux-image-6.1.195-vaiop`）。新しく作ったカーネルに依存が移るので、`apt upgrade` で更新されます |
| `linux-headers-vaiop` | そのヘッダ（DKMS を使うときだけ） |
| `vaiop-tuning` | GMA500 の機種だけの設定（下記）。ほかの機種では何もしません |

## 専用カーネル (kernel/)

```
kernel/build.sh OUT_DIR                          # パッケージを作る
kernel/build.sh config /boot/config-6.1.0-NN-686 # vaiop.config を作り直す
```

どの x86 の Debian でも作れます（amd64 では ARCH=i386 で作ります）。ソースは
kernel.org から取り、`patches/` を当てます。新しい版にするときは `build.sh` の
`V` を変え、同じ版を作り直すときは `REV` を 1 つ上げてください。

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

- X サーバーを modesetting ドライバで、アクセラレーションなし・GLX なしで動かす
  （GMA500 では OpenGL は使えず、GLX を読むだけで 100 MB 以上のライブラリを
  読み込んでいました）
- 画面のドライバ（gma500_gfx）を起動の早い段階で読み込み、ログイン画面を早く出す
- GRUB の最初の項目を、専用カーネルを initramfs なしで起動するものにする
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
  `revert` で元に戻します

また SanDisk pSSD-P2 の書き込みキャッシュを切ります（有効だと書いたはずの
データが失われることがあります）。

## VAIO 用のインストーラ ISO

i386 の ISO に、専用カーネルと vaiop-tuning を加えたものです。

```
ISO_VARIANT=vaiop Packaging/iso/build-iso.sh bookworm DEB_DIR [OUTPUT_DIR]
```

`DEB_DIR` には、ふだんの i386 のパッケージに加えて、`kernel/build.sh` と
`vaiop-tuning/build.sh` が作った `.deb` を置きます。できるのは
`nextspace-j-DATE-i386-vaiop.iso` です。Debian の 686 カーネルも入るので、
専用カーネルで起動できないときはそちらで起動できます。
