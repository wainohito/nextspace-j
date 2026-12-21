# nextspace-j-bootsplash

NeXT のコンピュータの起動のように、3 段階の画面を出す起動画面です
(マークは NEXTSPACE-J のもので、NeXT のロゴは使っていません)。

| 画面 | いつ | 何が出す |
|---|---|---|
| Testing system... | GRUB からカーネルの起動中 | GRUB の背景 (`bootsplash-grub`) |
| Loading from disk... | 画面のドライバ (`/dev/fb0`) が使えてから | `bootsplash.service` |
| NEXTSPACE とプログレスバー | `basic.target` の後 (`bootsplash-next.service`) からログイン画面まで | 同上 |
| Shutting down... | 電源を切る・再起動するとき、ログイン画面が終わってから | `bootsplash-shutdown.service` |

バーは前の起動でかかった時間 (`/var/lib/bootsplash/duration`) で満ちるように
伸び、ログイン画面 (`loginwindow.service` の `ExecStartPre`) で満タンになって
終わります。その絵は X サーバーがそのまま引き継ぎます。

- initramfs のファイルシステムの検査の報告 (`/dev/sda1: clean, ...`) は、
  quiet でも画面に出ます。initramfs のフック
  (`/usr/share/initramfs-tools/hooks/nextspace-j-bootsplash`) が、`bootsplash`
  があるときは `/run/initramfs/fsck.log` にだけ書くようにします。
- `bootsplash-grub` は `loglevel=3` も加えます (quiet でも出るカーネルのエラーの
  メッセージを画面に出さず、ジャーナルにだけ残します)。
- カーネルのコマンドラインに `bootsplash` があるときだけ動きます
  （`splash` ではありません。`splash` は plymouth を動かします）。plymouth が
  動いているときは動きません。plymouth が入っていると、`bootsplash-grub` は
  `plymouth.enable=0` も加えて plymouth を止めます。ただし暗号化したディスク
  (`/etc/crypttab`) があるときは、パスフレーズを尋ねる plymouth を残します
  (このときは起動画面は出ません)。
- 画素の形式は 16 / 24 / 32 ビットのどれでも、画面の大きさに合わせて中央に
  (縦 2000 ピクセル以上では 2 倍以上に) 描きます。efifb や simpledrm から
  本来のドライバに替わったときは描き直します。
- 90 秒たってもログイン画面が来なければ、テキストのコンソールに戻します。

## GRUB

パッケージを入れると `bootsplash-grub` が、画面の大きさ (つながっている画面の
推奨モード) の絵を `/boot/grub/nextspace-j-bootsplash.tga` に作り、
`/etc/default/grub.d/nextspace-j-bootsplash.cfg` に設定を書いて `update-grub`
します。GRUB のメニューは、ほかの OS がないときだけ隠れます (表示中に Esc で
出ます)。ほかの OS があるときは、絵の上にメニューが出ます。画面を替えたら
`sudo bootsplash-grub` をもう一度実行してください。

カーネルが `CONFIG_FRAMEBUFFER_CONSOLE_DEFERRED_TAKEOVER` なしで作られていると
(Debian 12 の標準カーネルなど)、コンソールが画面を取った時点で GRUB の絵は
消え、`Loading from disk...` までは黒い画面になります。

GRUB を使わない機種 (U-Boot、Raspberry Pi) では `Loading from disk...` から
始まります。

## やめるには

`sudo apt remove nextspace-j-bootsplash` で GRUB の設定も元に戻ります。一時的に
やめるときは GRUB のメニューで `e` を押し、`bootsplash` を消して起動します。

## 絵を変えるには

`make-art.py` (python3-pil と fonts-urw-base35 が要ります) が `data/` を作り
直します。`bootsplash test 1920x1080 32 out.ppm` で、画面なしに描いた結果を
確かめられます (`SHARE` を `data/` にしてビルドしたもの)。
