# nextspace-j-macbook12

12 インチの MacBook（A1534）で NEXTSPACE-J を使うためのパッケージです。
`Packaging/deb/build-macbook12.sh` が作り、MacBook 12 インチ用の Live ISO
（`Packaging/iso/build-live-macbook12.sh`）に入ります。

| 機種 | 状態 |
|---|---|
| MacBook8,1（2015） | 対応済み。`../MacBook8.1` のスピーカー、イヤホンの切り替え、スリープ、Bluetooth |
| MacBook10,1（2017） | 実機で確認。スピーカー（`audio/`）、Bluetooth（`../apple-bt-serdev`） |
| MacBook9,1（2016） | 2017 年モデルと同じドライバを使う。**実機では未確認** |

機種は起動のたびに見分け、2015 年モデル用の設定はその機種だけで効きます
（`setup`、置き場所は `/run`）。1 本の USB メモリで 3 機種とも起動できます。

- `macbook12-check`: 各部が動いているかを表示し、くわしい記録を保存します。
  Live USB では USB メモリの `NSJ-REPORT` という区画に保存するので、ほかの
  PC でも読めます。シリアル番号、Wi-Fi の名前、MAC アドレスは記録しません。
- 2016・2017 年モデルのスピーカーは `audio/patch_cirrus_a1534.c`（`snd-hda-codec-cirrus-a1534`）で
  鳴らします。[leifliddy/macbook12-audio-driver](https://github.com/leifliddy/macbook12-audio-driver)
  （07c58ed、davidjo/snd_hda_macbookpro が元、GPL-2.0-or-later）を、2015 年モデル用のドライバと
  一緒に入れられるように名前だけ変えたものです。どちらを使うかは `setup` が機種で決めます。
  音量は PulseAudio が変えます（`audio/nsj-a1534*.conf`）。
- 2016・2017 年モデルの SSD は、スリープ（S3）中に電源が切れると復帰後に読み書きできなくなり、
  アプリが落ちます。`89-nextspace-j-macbook12-nvme.rules` で電源を残します（2017 年モデルで確認）。
- 起動用のイメージ（initramfs）から、ネットワークカードとほかのメーカーの GPU の
  ドライバ・ファームウェアを抜きます（112 MB → 50 MB）。起動後のシステムには
  すべて残ります（`initramfs-hook`）。
- カメラは Linux のドライバがありません（Broadcom 1570、3 機種とも）。
- 音声ドライバは、パッケージを作ったときのカーネル用が
  入っています。カーネルが更新されると、その機種では自動で作り直します
  （ログ: `/var/log/nextspace-j-macbook12.log`、ネットワークが必要）。
- `../MacBook8.1/install.sh` で入れた環境には、先に `install.sh -r` で
  外してから入れてください。
