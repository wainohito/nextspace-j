# apple-bt-serdev（Intel Mac の UART 接続 Bluetooth）

MacBook8,1（12インチ, Early 2015）など、Bluetooth チップ（Broadcom, ACPI `BCM2E7C`）が
UART につながっている Intel Mac で、Bluetooth を使えるようにするカーネルモジュールです。
DKMS でビルドされ、カーネルを更新すると作り直されます。

## 使い方

```sh
sudo ./install.sh      # 導入してすぐ読み込む
sudo ./install.sh -r   # 取り除く
```

パッケージ版は `nextspace-j-apple-bt-dkms` です（NEXTSPACE-J の ISO は、Apple 製で
`BCM2E7C` があるマシンにだけ入れます）。どちらも Apple 以外のマシンでは何もしません。

確認: `dmesg | grep apple-bt-serdev`、`bluetoothctl show`

## 仕組み

カーネル 6.12 で Bluetooth が現れない原因は 3 つあり、モジュールがそれぞれに対処します。

1. **UART の子デバイスが 2 つある。** DSDT の `\_SB.PCI0.URT0` の下に、ダミーの `SSDC`
   （`_CID "apple-uart-ssdc"`）と Bluetooth の `BLTH`（`BCM2E7C`）があります。serdev は
   Apple 機では `baud` プロパティを持つ子を UART の相手とみなしますが、相手は 1 つしか
   持てないため、先に見つかった SSDC がコントローラーを取り、Bluetooth は
   `serial serial0-0: controller busy` で登録されません。
   → SSDC（ドライバーなし）を外して BCM2E7C を serdev として登録し直します。
   `hci_uart`（`hci_bcm`）が Apple の ACPI メソッド（BTPU/BTPD/BTLP）でつなぎます。
2. **BT_WAKE の順番。** `hci_bcm` は電源を切るときに `BTLP(1)`（BT_WAKE = GPIO 54 を
   Low 出力）を呼び、電源を入れるとき（`BTPU`）は `BTLP(0)` をその後で呼びます。
   BT_WAKE が Low のまま電源が入るとチップは応答しません。
   → `BTLP(0)` で入力（起きた状態）にしてから、`BTLP` を何もしないメソッドに置き換えます
   （`acpi_install_method`）。ホスト側の起床は SMC が扱うので影響はありません。
3. **UART の切り替え。** UART は SSD のデバッグポートと共用で、PCH の GPIO 36 で切り替わり
   ます（High が Bluetooth）。起動時は Bluetooth 側ですが、念のため High にします
   （MacBook8,1 のみ）。

MacBook10,1（2017）では SSDC が別の UART（URT2）にあり、1 は起きません。カーネルがチップを
見つけますが、2 のために応答しません（`command 0xfc18 tx timeout`）。`BTLP` を置き換えてから
`hci_uart` をつなぎ直します。`apple-bt-serdev.conf` の softdep で `hci_uart` より先に
読み込むので、起動時は最初から応答します（2026年12月に実機で確認）。

チップの速度は ACPI の `baud`（3,000,000 bps）のまま使います（速度変更コマンドはエラー
0x0c になりますが、その速度で動きます）。パッチファイル `brcm/BCM.hcd` はなくても、
チップの ROM のファームウェアで動きます。

## 出典
- Lukas Wunner, "Bluetooth: hci_bcm: Support Apple GPIO handling"（2017年12月、
  linux-bluetooth）: MacBook8,1 では DSDT から SSDC を消す必要があること、GPIO 36 の切り替え
- MacBook8,1 の実機（DSDT の逆アセンブル、UART の直接の試験）で 2026年12月に確認
