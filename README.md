# NEXTSPACE 日本語版 (Debian 13)

[NEXTSPACE](https://github.com/trunkmaster/nextspace) は、Linux 上で
[NeXTSTEP](https://ja.wikipedia.org/wiki/NEXTSTEP) の見た目と操作感を再現する
デスクトップ環境です。このリポジトリはその個人用フォークで、**日本語で快適に使える
こと**と **Debian 13 (trixie) への導入**を目的に機能を追加しています。

本家の説明 (英語) は [README.en.md](README.en.md) にあります。

![NEXTSPACE](Documentation/NEXTSPACE_Screenshot.png)

## このフォークで追加したもの

- **日本語化**: Workspace (ウインドウマネージャのメニューを含む)、Preferences、
  Terminal、TextEdit、Review、OpenUp、TimeMon、GNUstep 本体、追加アプリ。
  環境設定の「言語」で Japanese を選べます。
- **日本語のインライン入力**: 変換中の文字を入力欄の中に表示し、変換候補も入力位置に
  出ます (GNUstep アプリ、Terminal とも)。amd64 は NEXTSPACE-J の入力メソッド
  NBInputMethod (fcitx5 なし) で、GNUstep・GTK 3/4・Qt 5/6・XIM (xterm、Dockapps など) の
  アプリで使えます。変換エンジンは
  Mozc 3.33 と Mozlumi (ローマ字の打ち間違いを直す Mozc) から選べ、入力中の予測の候補と、
  Mozlumi の説明書どおりの打ち間違いの補正 (入力中の「補正」の印、変換後の「補正：…」の札、
  ローマ字が残ったままの Return) が使えます。環境設定の「日本語入力」で
  キーや単語登録、予測と補正を設定します。i386 と arm64 は fcitx5 + Mozc です。
- **Dock の入力モード・音量・ネットワーク・Bluetooth の表示**: wmsystemtray のトレイ。
  クリックで入力モードを切り替え、音量のパネル (音量・消音・出力先) やネットワーク・
  Bluetooth の設定を開けます。
- **追加アプリ** (`Applications/Extra`): [GNUstep Desktop](https://github.com/onflapp/gs-desktop)
  のアプリを移植し、日本語化しました。住所録、付箋、電卓、辞書、PDF ビューア、
  音楽・動画プレーヤー、スクリーンショット、ドローなどです。
- **Dock アプリ** (`/Applications/Dockapps`): Window Maker の dockapp (時計、CPU・
  メモリ・ネットワークの表示、ミキサーなど 44 個) を .app にしてあります。Dock に
  ドラッグして置き、ログイン時の自動起動は Workspace の環境設定の Dock で設定します。
  終了はメニューの「終了」か、リサイクラーへのドラッグ (Dock からも外れます) です。
- **WebBrowser.app**: NeXT 風のウインドウで Chromium を使うブラウザ。
  Firefox.app と Chromium.app も `/Applications` から起動できます。
- **VirtManager.app**: Debian の仮想マシンマネージャー (virt-manager) を
  `/Applications` や Dock から使うラッパー。入っていなければ、開いたときに
  システム更新がインストールを提案します (libvirt・QEMU も一緒に入ります)。
- **システム更新**: Workspace の「情報」→「システム更新...」で、NEXTSPACE-J だけ、
  または Debian も含めてすべてを、パスワードなしで更新できます (sudo グループの
  ユーザー)。更新があると、Dock の一番上 (Workspace のアイコン) に赤い数字が出ます。
- **使っているアプリを優先**: アクティブなウインドウのアプリ (子プロセスも) の
  優先度を上げ、裏で動くサービスの優先度を下げます (`nextspace-focusboost`)。
  メモリの回収には MGLRU を使います。
- **遅いマシン向けの設定** (`nextspace-lowspec`): メモリが 3.5 GB 未満のマシンでは
  自動で有効になります。圧縮メモリのスワップ (zram)、Firefox と Chromium の軽量設定、
  起動時にネットワークを待たない、などです。`sudo nextspace-lowspec on` / `off` で
  切り替え、`nextspace-lowspec status` で状態を見られます。
- **WhiteGate**: パーソナルファイアウォール [WhiteGate](https://github.com/wainohito/whitegate)
  を入れてあります。Dock の盾 (WG stat) で保護の状態を見て、モードの切り替えや
  接続の一覧を開けます。
- **Inspectan** (Debian 13): 改ざん検知 [Inspectan](https://github.com/wainohito/inspectan)
  を入れてあります。apt を通さずに書き換わったファイルやパッケージ外のファイル
  (ClamAV で検査) を見つけます。初めてログインしたときに初回検査の案内が出ます。
  結果の確認と対処は `/Applications/Inspectan.app` で行います。
- **Qt アプリの見た目**: Qt のアプリ (WhiteGate のウインドウなど) も、NEXTSPACE と
  同じ灰色の画面・立体的な枠・フォントで表示します。
- **不具合修正**: TIFF 読み込みで Workspace が落ちる問題、Terminal の全角文字幅、
  全画面ウインドウの上にメニューが残る問題など。

## インストール

方法は 3 通りあります。どれも Debian 13 (amd64、arm64) と Debian 12 (i386, 32 ビット
x86) に対応しています。arm64 は Apple Silicon Mac の仮想マシンや ARM の PC・サーバ
向けで、ISO はまだ試験版です。

### 1. インストーラ ISO (おすすめ)

Debian と NEXTSPACE-J をまとめてインストールする ISO です。
[Releases](https://github.com/wainohito/nextspace-j/releases) から、使う PC に
合わせてダウンロードし、USB メモリや DVD に書き込んで (仮想マシンならそのまま)
起動します。

- `nextspace-j-YYYYMMDD-amd64.iso`: Debian 13、64 ビット PC
- `nextspace-j-YYYYMMDD-i386.iso`: Debian 12、32 ビット PC
- `nextspace-j-YYYYMMDD-arm64.iso`: Debian 13、arm64 (UEFI で起動。試験版)

インストーラは Debian 公式のもの (debian-installer) をそのまま使っているので、画面は
通常の Debian のインストールと同じです。NEXTSPACE-J はその途中で Debian と一緒に
インストールされます。インストーラは日本語で始まり、言語・キーボード・タイムゾーンは
日本向けに設定済みです。ネットワーク・ホスト名・ユーザー・ディスクの分け方はいつもどおり聞かれます。
Debian のデスクトップ環境の代わりに NEXTSPACE-J が入り、再起動するとログイン画面が
出ます。初めてログインしたときに日本語の環境 (フォント、Dock、日本語入力) が整います。
ネットワークにつながっていれば Debian のミラー (ftp.jp.debian.org) とセキュリティ
更新も設定されます。ISO だけでもインストールは完了します。

### 2. apt でインストール

Debian 13 amd64 / arm64、Debian 12 i386 をデスクトップ環境なしでインストール済みなら、
[apt リポジトリ](https://wainohito.github.io/nextspace-j-apt/) から入れられます。

```
wget -qO- https://wainohito.github.io/nextspace-j-apt/nextspace-j-archive-key.asc | sudo gpg --dearmor -o /usr/share/keyrings/nextspace-j-archive-keyring.gpg
. /etc/os-release
printf 'Types: deb\nURIs: https://wainohito.github.io/nextspace-j-apt/\nSuites: %s\nComponents: main\nSigned-By: /usr/share/keyrings/nextspace-j-archive-keyring.gpg\n' "$VERSION_CODENAME" | sudo tee /etc/apt/sources.list.d/nextspace-j.sources
sudo apt update
sudo apt install nextspace-j-desktop
```

ISO と apt のどちらで入れた場合も、更新は Workspace の「情報」→「システム更新...」
(または `sudo apt update && sudo apt upgrade`) です。

### 3. ソースからビルド (install.sh)

ソースからビルドしてインストールします (30 分〜1 時間)。Debian をデスクトップ
環境なし (CLI のみ) でインストールし、sudo を使える一般ユーザーで次を実行します。

```
sudo apt install git
git clone https://github.com/wainohito/nextspace-j.git nextspace
cd nextspace/Packaging/Debian13
./install.sh
```

Debian 12 i386 では `Packaging/Debian13` の代わりに `Packaging/Debian12_x86` で
`./install.sh` を実行します。インストール後の更新は `git pull` してから
`./install.sh --update` です (設定はそのまま残ります)。下の手順でパッケージ版に
移行すると、「システム更新」で更新できるようになります。詳しくは
[Packaging/Debian13/README.md](Packaging/Debian13/README.md)
([Debian 12 i386 版](Packaging/Debian12_x86/README.md)) を見てください。

#### install.sh で入れた環境をパッケージ (deb) に移行する

install.sh でインストールした環境は、次の手順で ISO と同じパッケージ版に切り替え
られます。切り替えると「システム更新」で更新できるようになります。フォント・Dock・
キーボードなどの設定はそのまま残ります。対象は Debian 13 (64 ビット) と
Debian 12 (32 ビット) です。

**1. Terminal を開きます**

NEXTSPACE-J にログインして、`/Applications` の Terminal を起動します。

**2. ソースを最新にします**

install.sh を実行したときに `git clone` したフォルダ (上の手順どおりならホームの
`nextspace`) に移って、最新の内容を取り込みます。

```
cd ~/nextspace
git pull
```

フォルダを消してしまった場合は、取り直します。

```
git clone https://github.com/wainohito/nextspace-j.git ~/nextspace
cd ~/nextspace
```

**3. 移行のスクリプトを実行します**

```
Packaging/deb/migrate-to-apt.sh
```

途中で sudo のパスワード (ログインのパスワード) を聞かれます。パッケージを
ダウンロードするので、ネットワークの速さによって数分から十数分かかります。
スクリプトは次のことをします。

- NEXTSPACE-J の apt リポジトリを登録して、パッケージ版をインストールします
  (install.sh が入れたファイルは、パッケージのものに置き換わります)。
- install.sh だけが使っていたファイル (`/usr/local/bin` の一部など) を片付けます。
- 実行したユーザーのログインの設定を、パッケージ版のものに切り替えます
  (前の設定は `~/Library/Preferences/.NextSpace/Login.install-sh` に残します)。

最後に `==== Done` と `Log out and log in again ...` と出れば完了です。

**4. 再起動します**

ログアウトして、ログイン画面の「再起動」でコンピュータを再起動します。
ログインすると、パッケージ版の NEXTSPACE-J になっています。Workspace のメニューの
「情報」に「システム更新...」があれば移行できています。
WhiteGate (Dock の盾) も入ります。最初は「普通モード」で、通信を記録するだけです。
Debian 13 では Inspectan (改ざん検知) も入り、次のログインで初回検査の案内が出ます。

**ほかのユーザーがいる場合**

同じコンピュータを使うほかのユーザーは、そのユーザーでログインして、手順 1・2 の
あと、次を実行してからログインし直してください (パッケージはもう入っているので、
ログインの設定だけを切り替えます)。

```
Packaging/deb/migrate-to-apt.sh --user-only
```

**移行したあと**

更新は「システム更新」で行います。`install.sh --update` は使わないでください
(パッケージ版と混ざります)。手順 2 のソースのフォルダは、もう要らないので消しても
かまいません。

#### パッケージと ISO の作り方

パッケージと ISO の作り方は [Packaging/deb/README.md](Packaging/deb/README.md) に
あります。

ISO と install.sh は、まっさらな Debian 13 amd64 と Debian 12 i386 (仮想マシン) への
インストールで、ログインと日本語の環境まで確認しています (パッケージは Debian 13 に
ローカルの deb を `apt install` して確認)。

## ブランチ

- `japanese` (既定): このフォークの変更をすべて含むブランチ
- `master`: 本家 [trunkmaster/nextspace](https://github.com/trunkmaster/nextspace) と同じ内容

## ライセンス

本家 NEXTSPACE と同じです ([LICENSE](LICENSE))。`Applications/Extra` の追加アプリの
ライセンスは [Applications/Extra/README.md](Applications/Extra/README.md) を見てください。
