# TubeView

YouTube の動画を探して見るアプリです (NEXTSPACE-J)。Firefox では重い Atom の
ノート PC (VAIO type P など) でも、動画を GPU で再生します。

- 左に検索欄と結果 (サムネイル、タイトル、チャンネル、長さ)、右に動画。
  検索欄に動画の URL を貼ると、そのまま再生します。
- 検索は [yt-dlp](https://github.com/yt-dlp/yt-dlp) (`ytsearch30:`)、サムネイルは
  curl で `~/.cache/TubeView/thumbs` に取ります。
- 再生は mpv をウィンドウの中に埋め込みます (`--wid`: VideoView の X の子ウィンドウ。
  全画面ではその view ごと枠のないウィンドウに移ります)。形式は H.264 (avc1) で、
  選んだ高さ (360p / 480p / 720p) まで、30 fps を先に選びます。VA-API
  (`--hwdec=vaapi`) があれば GPU で、なければ CPU でデコードします。
- 一時停止・±10 秒・全画面・停止は mpv の JSON IPC (`--input-ipc-server`, MPVClient)
  で送ります。動画の上で: クリックで一時停止、ダブルクリックで全画面、Esc で戻る、
  スペース・F・←→。
- Debian の yt-dlp は古く YouTube に使えないので、GitHub の最新版を
  `~/.local/bin/yt-dlp` に入れ、1 週間ごとに取り直します (メニュー
  「ビデオ」→「yt-dlp を更新」でも)。止めるには
  `defaults write TubeView UpdateYtDlp NO`。
- mpv のメッセージは `~/.cache/TubeView/mpv.log` (最後の動画の分)。
- `TubeView -Search 言葉` で起動すると、すぐに検索します。

必要なもの: mpv, curl, python3 (yt-dlp)。
