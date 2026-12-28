# NEXTSPACE-J のパッケージ、apt リポジトリ、インストーラ ISO の作り方

Debian 12 i386 用と Debian 13 amd64 / arm64 用を、それぞれの Debian の上で作ります。

## 1. パッケージ (build-debs.sh)

ビルドする Debian に、同じコミットの NEXTSPACE-J のライブラリが入っている必要が
あります (install.sh でインストールした環境か、パッケージを入れてから
`install.sh deps` でビルド用パッケージを足した環境)。そのユーザーで:

```
Packaging/deb/build-debs.sh --clean ~/debs-out
```

`nextspace-j-core`, `nextspace-j`, `nextspace-j-ja`, `nextspace-j-extra`,
`nextspace-j-dockapps`, `nextspace-j-desktop` (全部と Firefox・Chromium) ができます。
バージョンはコミットの日時とハッシュに `~deb12` / `~deb13` を付けたものです。
途中で止まったときは `--clean` なしで実行すると、終わった部分を飛ばして続けます。

WhiteGate・Olaireky・Inspectan は別のリポジトリなので、その checkout を渡したときだけ作ります
(`nextspace-j-desktop` はどれにも依存するので、リポジトリに無ければ作ってください):

```
WHITEGATE_SRC=~/src/whitegate OLAIREKY_SRC=~/src/olaireky INSPECTAN_SRC=~/src/inspectan \
  Packaging/deb/build-debs.sh --clean ~/debs-out
```

Inspectan (Debian 13 のみ。rustc 1.85 以降と crates.io への接続が要ります) は
`build-inspectan.sh` で次の 2 つを作ります。

- `inspectan` (版 `X~deb13`): 検査サービス・エージェント・CLI。Recommends の GTK 版
  GUI を `inspectan-gnustep | inspectan-gui` に変えてあり、GTK 版は入りません。
- `inspectan-gnustep` (版 `X+gsABI~deb13`): `/Applications/Inspectan.app`。インストール
  されている NEXTSPACE-J の GNUstep にリンクします。ABI は libgnustep-base の soname
  の版 (例 `1.31`) で、`nextspace-j-core` が `nextspace-j-gnustep-base-ABI` を Provides
  し、`inspectan-gnustep` はそれに依存します。**NEXTSPACE-J の GNUstep の ABI が
  変わったら、`INSPECTAN_SRC` を付けて作り直してください** (版の ABI の部分が上がる
  ので apt で更新されます。作り直さないと、古い `inspectan-gnustep` は新しい
  `nextspace-j-core` と両立しないため、apt は `nextspace-j-core` の更新を保留します)。

## 2. apt リポジトリ (make-repo.sh, publish-repo.sh)

```
Packaging/deb/publish-repo.sh DEB12_DIR/*.deb DEB13_DIR/*.deb
```

署名 (NEXTSPACE-J Archive Signing Key, `nextspace-j-archive-key.asc`) をして
https://github.com/wainohito/nextspace-j-apt に push し、GitHub Pages
(https://wainohito.github.io/nextspace-j-apt/) で公開します。秘密鍵は作業する
PC の `~/.gnupg` にあります (控えは別に保管)。リポジトリは履歴を持たず、
パッケージごとに新しい 2 版だけを残します。

`nextspace-j-ja` が `/etc/apt/sources.list.d/nextspace-j.sources` と公開鍵を入れるので、
インストールした環境は `apt upgrade` で更新できます。

## 3. インストーラ ISO (../iso/build-iso.sh)

simple-cdd (`sudo apt install simple-cdd`) で、Debian のミラーとパッケージから作ります
(どの Debian / アーキテクチャの PC でも作れます。数 GB の作業領域を使います)。

```
Packaging/iso/build-iso.sh trixie   DEB13_DIR ~/nextspace-iso   # nextspace-j-YYYYMMDD-amd64.iso
Packaging/iso/build-iso.sh bookworm DEB12_DIR ~/nextspace-iso   # nextspace-j-YYYYMMDD-i386.iso
ISO_ARCH=arm64 Packaging/iso/build-iso.sh trixie DEB13_ARM64_DIR ~/nextspace-iso   # nextspace-j-YYYYMMDD-arm64.iso
```

arm64 版は UEFI だけで起動します (x86 用の grub-pc・syslinux などの代わりに
grub-efi-arm64 を入れます)。

### Olaireky

`OLAIREKY_SRC` に [Olaireky](https://github.com/wainohito/olaireky) の checkout を渡すと、
`build-olaireky.sh` で `olaireky-nextspace` (版 `X+gsABI~debNN`、`/Applications/Olaireky.app`)
を作ります。アプリごとの通信量を見るアプリで、記録は WhiteGate 0.3.0 以降の whitegated が
取ります (`whitegate (>= 0.3.0~)` に依存)。Inspectan.app と同じく、インストールしてある
NEXTSPACE-J の GNUstep でリンクするので、**GNUstep の ABI が変わったら作り直してください**。
上流の `debian/` ではパッケージ名が `olaireky-gnustep` ですが、NEXTSPACE-J の apt の設定
(`*-gnustep*` を入れない) に当たるので、`olaireky-nextspace` に変えて作ります
(20261219 の `olaireky-gnustep` を置き換えます)。
`nextspace-j-desktop` は `olaireky-nextspace` と `whitegate (>= 0.3.0~)` に依存します。

### WhiteGate

`nextspace-j-desktop` は `whitegate` に依存するので、どのアーキテクチャでも `whitegate`
の deb が要ります。`WHITEGATE_SRC` を付けると、WhiteGate のビルドプロファイル
`pkg.whitegate.nowmaker` で `whitegate` だけを作ります (WhiteGate 0.2.2 以降)。
Window Maker 用の `whitegate-wmaker` は Debian の GNUstep が要り、NEXTSPACE-J の環境では
apt の pin で入れられないためです (NEXTSPACE の WhiteGate.app は `nextspace-j-extra`
に入っています)。WhiteGate 0.2.1 までは、まっさらな Debian の chroot で作っていました。

インストーラの設定は `Packaging/iso/profiles/` にあります (`default.preseed`: 日本語・
日本のミラー・Debian のタスクなし、`nextspace-j.packages`: nextspace-j-desktop、
`default.downloads`: インストーラ自身が使うパッケージ)。

## 4. install.sh で入れた環境の移行 (migrate-to-apt.sh)

install.sh で入れた NEXTSPACE-J を、apt リポジトリのパッケージに切り替えます。
NEXTSPACE-J を使う一般ユーザーで実行します (必要なところで sudo を使います)。

```
Packaging/deb/migrate-to-apt.sh
```

- apt リポジトリ (鍵と `nextspace-j.sources`) を登録し、`nextspace-j-desktop` を
  入れます。install.sh が置いたファイルは、パッケージのものに置き換わります。
- install.sh だけが使っていたファイル (`/usr/local/bin` の nextspace-fonts と
  dockapp、`/var/lib/nextspace-j`) を消します。
- 実行したユーザーのセッションを、システムの既定 (`/usr/NextSpace/bin` の
  スクリプト) に切り替えます。フォントや Dock などの設定はそのまま残ります。
  ほかのユーザーは、それぞれ `--user-only` を付けて実行します。

終わったら、ログアウトしてログインし直します。以後の更新は「システム更新」です。

## 5. システム更新のしくみ

- `nextspace-update-check` (root 不要): 更新できるパッケージを
  `nextspace|debian パッケージ 今の版 新しい版` の形で出します。
- `nextspace-update-helper` (root、`/etc/sudoers.d/nextspace-update` で sudo
  グループはパスワードなし): `refresh` (apt-get update)、`upgrade-nextspace`
  (NEXTSPACE-J と WhiteGate だけ)、`upgrade-all` (Debian も)。パッケージを削除せず、
  変更された設定ファイルは残します。進み具合を `progress 割合 説明` で出します。
- SystemUpdate.app がこの2つを使い、Workspace は起動の1分後と6時間ごとに確認して、
  Dock の一番上に更新の数を出します。
- nextspace-j-core の更新では、GNUstep のサービス (gdomap, gdnc, gpbs) を
  再起動しません (ログイン中のアプリが固まるため)。NEXTSPACE-J を更新したら、
  コンピュータを再起動します。

## 6. MacBook 12 インチ用の Live ISO (../iso/build-live-macbook12.sh)

USB メモリから起動して動作を確かめ、そのままディスクにも入れられる ISO です
(MacBook8,1・9,1・10,1。`Hardware/MacBook12/README.md`)。Debian 13 amd64 で、
音声ドライバを作るカーネルのヘッダーが入っている PC で作ります。

```
Packaging/deb/build-macbook12.sh DEB13_DIR        # nextspace-j-macbook12
Packaging/iso/build-live-macbook12.sh DEB13_DIR OUT
```

Debian の最新のカーネルが、`build-macbook12.sh` を動かしたときのカーネルより
新しいと、2015 年モデルのスピーカーのドライバが合いません (スクリプトが止まって
知らせます)。先にこの PC のカーネルを更新してください。USB メモリには
`dd` や balenaEtcher で書き込みます。

## 7. セキュリティの初期設定 (環境設定の「セキュリティ」)

新しく入れたときは次の状態で始まり、各ユーザーの初回ログインで「セキュリティパネルで
設定してください」という案内を 1 回だけ出します (Live では出しません)。

| | 新しく入れたとき | 目印のファイル |
|---|---|---|
| WhiteGate (0.4.0 以降) | `inbound`: 外からの接続は止め、内からは止めない | `whitegate-50-nextspace-j.json` |
| Inspectan | 初回の情報取得を走らせる | `/etc/nextspace-j/inspectan-off` があると止まる |
| ClamAV | 止めておく | `/etc/nextspace-j/clamav-on` があると動く |

- パネルのない版からの更新では `clamav-on` を作り、それまでの動作を変えません。
  新しく入れたときは `/var/lib/nextspace-j/security-fresh` を作ります (案内を出す目印)。
- 変更は `nextspace-security-helper` が sudo で行い、毎回ログインパスワードを聞きます。
  ほかのプログラムが保護を黙って切れないように、NOPASSWD にはしません。
  `sudo` グループに入っていないユーザーは、見るだけになります。
