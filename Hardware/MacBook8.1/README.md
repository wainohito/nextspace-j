# MacBook8,1（12インチ, Early 2015）対応

NextSpace-J（Debian 13, カーネル 6.12）を MacBook8,1 で使うための設定とドライバ一式です。

| 対象 | 内容 |
|---|---|
| 無線LAN | `firmware-brcm80211`（BCM4350）と、NetworkManager がユーザーの接続を許可するための `polkitd` |
| 内蔵スピーカー | パッチを当てた HDA ドライバ 3 つ（`snd-hda-intel` / `snd-hda-codec-generic` / `snd-hda-codec-cirrus`） |
| EQ | スピーカー用の LADSPA プラグイン（`eq/mb81_eq.c`） |
| ヘッドホン | ジャックの抜き差しで PulseAudio の出力を自動で切り替え |
| スリープ | 復帰後もキーボード／トラックパッドとスピーカーが使えるようにする |
| Bluetooth | UART 接続のチップ（BCM2E7C）を使えるようにする `../apple-bt-serdev`（DKMS）と BlueZ |

## 使い方

```sh
sudo ./install.sh
```

必要なパッケージの導入、ドライバのビルド（一般ユーザー権限）、インストールまでを行います。
終わったら **電源を切ってから入れ直してください**（通常の再起動では音が出ません。下記参照）。

- 確認: `./check.sh`
- 元に戻す: `sudo ./install.sh -r`（そのあと電源を切ってから入れ直す）
- カーネルを更新すると `/etc/kernel/postinst.d/zz-macbook81-audio` が自動でビルドし直します（ログ: `/var/log/macbook81-audio.log`）

## 使うときの注意

- **音が出なくなったら、電源を切ってから入れ直す。** スピーカーのアンプは EFI が電源投入時に一度だけ設定します。
  通常の再起動やドライバの付け直しでは戻りません。
- **スリープは s2idle を使います**（S3 より待機中の電池の減りが多い）。

## 仕組み

### スピーカー
CS4208 コーデックの内蔵スピーカーは、通常のアナログ出力ではなく、変換器 0x0a → ピン 0x1d の
4ch TDM（44.1kHz）で外部の class-D アンプにつながっています（PCM デバイス 2）。

- `patches/apply.py` が kernel.org の 6.12 のソース（`sound/pci/hda`）に変更を当てます。
  - `hda_intel.c`: EFI が動かしているリンクにリセットなしで接続する（リセットするとコーデックのクロックが異常状態で固まる）
  - `hda_generic.c`: CS4208 では入力経路と `init_digital` の初期化を行わない（同じくクロック異常の原因）
  - `patch_cirrus.c` + `patch_cirrus_mb81.h`: MacBook8,1 の fixup、EFI と同じ係数の書き込み、TDM スピーカー用 PCM
  - スリープ時の電源管理からコントローラーとコーデックを外す（`dev_pm_syscore_device`）。D3 やリンクのリセットでアンプの設定が失われるため
  - TDM の再生準備のとき、ヘッドホン用変換器 0x02 に残ったストリーム番号を消す（同じ番号だとスピーカーが無音になる）
- `conf/macbook81-audio.conf`: `single_cmd=1 power_save=0`、cirrus を先に読み込む softdep
- PulseAudio:
  - 内蔵カードは自動検出から外します（`89-macbook81-pulse-ignore.rules`）。自動検出がデバイス 1（SPDIF）を開くと、同じ変換器 0x0a を使うスピーカーが壊れるため
  - `mb81_speaker_raw`（`asound.conf` の `mb81_speaker` = `lfloat` → `hw:PCH,2`、4ch float）、
    その上に EQ 付きの `mb81_speaker`（既定）、`mb81_headphones` / `mb81_mic`（`hw:PCH,0`）
- `conf/mb81-jack-switch`: ヘッドホンのジャックを見て出力を切り替えるユーザーサービス。使っていない側のシンクは suspend して PCM を閉じます

### スリープ
- S3（deep）では LPSS の電源が切れ、キーボード／トラックパッドの SPI（00:15.4）がリセットされたまま戻らないため、
  `mem_sleep_default=s2idle` にします（`/etc/default/grub.d/mb81-s2idle.cfg`）
- SPI の DMA がタイムアウトするので `dw_dmac_pci` を読み込まず PIO で動かします（`resume/mb81-lpss.conf`）
- `resume/mb81-spi-sleep`（systemd の system-sleep フック）: スリープ前に applespi と SPI を外し、復帰後に付け直します

### Bluetooth
カーネルは Apple のダミーデバイス（SSDC）に UART を渡してしまい、Bluetooth のチップが現れません。
`../apple-bt-serdev` のモジュールがチップをつなぎ直します（詳しくは `../apple-bt-serdev/README.md`）。
カーネルを更新すると DKMS が作り直します。設定は 環境設定 > Bluetooth、状態は Dock のトレイに出ます。

## 出典
- スピーカーの解析と変更内容:
  [thomas-shirley/macbook8.1-speaker-driver](https://github.com/thomas-shirley/macbook8.1-speaker-driver)（6.17 以降用）を 6.12 に移植したもの
- SPI の問題: Shih-Yuan Lee による spi-pxa2xx の MacBook8,1 向けパッチ（LKML, 2026年7月）、
  [matthiasjg の回避スクリプト](https://gist.github.com/matthiasjg/78aaf7802146f0b89be3da9e4feb111f)
