#!/usr/bin/env python3
# Writes English.lproj and Japanese.lproj/Localizable.strings of the
# Japanese Input module (escaped as the other modules' files: \UXXXX), and
# checks that every string of JapaneseInput.m has a Japanese one.
#   python3 make-strings.py      (in this directory)
import os, re, sys

JA = {
"Japanese Input Preferences": "日本語入力",
"Engine:": "変換エンジン:",
"Restart": "再起動",
"Start the engine again (when conversions stop)": "変換エンジンを起動し直します (変換できなくなったとき)",
"Running": "動作中", "Not running": "停止中", "Starting...": "起動しています...",
"Mozc 3.33, the open source edition of Google Japanese Input.": "Google 日本語入力のオープンソース版 (3.33) です。",
"Mozc that fixes romaji typos as it converts.": "Mozc 版で、ローマ字の打ち間違いも直します。",
"Mozlumi converts nihonngp as 日本語 (a typo of nihongo)": "Mozlumi は nihonngp (nihongo の打ち間違い) も「日本語」に変換します",
"Typing": "入力", "Punctuation:": "句読点:", "Space:": "スペース:",
"Full width": "全角", "Half width": "半角",
"The Space key while Japanese input is on, with nothing to convert": "日本語入力がオンで、変換するものがないときのスペース",
"Learn my choices": "変換を学習する",
"The candidates chosen come first the next time (in every application)": "選んだ候補を覚えて、次から先に出します (どのアプリケーションでも共通)",
"Switching": "切り替え", "Key:": "キー:",
"Control-Space": "Control+スペース", "Control-Shift-Space": "Control+Shift+スペース", "Alt-`": "Alt+`", "None": "なし",
"The key that turns Japanese input on and off": "日本語入力のオンとオフを切り替えるキー",
"Command keys alone": "Command キーで切替",
"The right Command key pressed alone turns Japanese input on, the left one off": "右の Command キーだけを押して離すと日本語入力オン、左でオフ",
"Start in Japanese": "起動時から日本語入力",
"Applications opened from now on start with Japanese input on": "これから開くアプリケーションを、日本語入力オンで始めます",
"Words...": "単語登録...", "Forget Learning...": "学習を消す...", "Applications...": "除外アプリ...", "Keys...": "キー一覧...",
"The keys while typing Japanese": "日本語を入力するときのキー",
"Applications use the changes from their next key.": "変更は、各アプリケーションの次のキー入力から使われます。",
"Forget Learning": "学習を消す",
"Forget every choice of candidates learned so far?  The words of the dictionary stay.": "これまでに覚えた候補の選び方をすべて消しますか? 登録した単語は残ります。",
"Forget": "消す", "Cancel": "キャンセル", "OK": "OK",
"Words": "単語登録", "The dictionary could not be saved.": "辞書を保存できませんでした。",
"%lu words. Type the reading in hiragana.": "登録 %lu 語。よみはひらがなで入力します。",
"Add": "追加", "Remove": "削除", "Reading:": "よみ:", "Word:": "単語:", "Reading": "よみ", "Word": "単語", "Kind": "品詞",
"Applications Left Out": "日本語入力を使わないアプリケーション",
"Choose...": "選ぶ...", "Defaults": "標準に戻す",
"Japanese input stays off in these applications (by the name of the program).": "これらのアプリケーションでは日本語入力を使いません (プログラムの名前で指定します)。",
"Application": "アプリケーション", "Choose an Application": "アプリケーションを選ぶ",
"Keys": "キー一覧",
"Japanese input on and off": "日本語入力のオンとオフ",
"Right Command alone": "右 Command だけ", "Japanese input on (when set)": "日本語入力オン (設定したとき)",
"Left Command alone": "左 Command だけ", "Japanese input off (when set)": "日本語入力オフ (設定したとき)",
"Zenkaku/Hankaku, Kanji": "半角/全角、漢字", "Japanese input on and off (JIS keyboards)": "日本語入力のオンとオフ (JIS キーボード)",
"Henkan, Hiragana, Kana": "変換、ひらがな、かな", "Japanese input on (Henkan converts while typing)": "日本語入力オン (入力中の「変換」はスペースと同じ)",
"Muhenkan, Eisu": "無変換、英数", "Japanese input off": "日本語入力オフ",
"Convert; the next candidate (from the second press, in the list)": "変換、次の候補 (2 回目からは候補の一覧で)",
"Shift-Space, Up": "Shift+スペース、↑", "The previous candidate": "前の候補",
"Left, Right": "←、→", "Move between the segments": "文節を移る",
"Shift-Left, Shift-Right": "Shift+←、Shift+→", "Shrink, grow the segment": "文節を縮める・伸ばす",
"1 - 9": "1〜9", "Choose from the list": "候補の一覧から選ぶ",
"Return": "Return", "Commit": "確定",
"Escape": "Esc", "Close the list; back to the reading (while typing: erase the reading)": "一覧を閉じる、読みに戻す (読みの入力中は読みを消す)",
"Backspace": "BackSpace", "Back to the reading (while typing: erase a letter)": "読みに戻す (読みの入力中は 1 文字消す)",
"Shift-Space": "Shift+スペース", "With nothing to convert: a space of the other width": "変換するものがないとき: 設定と反対の幅のスペース",
"F6, Control-U": "F6、Control+U", "Hiragana": "ひらがな",
"F7, Control-I": "F7、Control+I", "Katakana": "カタカナ",
"F8, Control-O": "F8、Control+O", "Half-width katakana": "半角カタカナ",
"F9, Control-P": "F9、Control+P", "Full-width letters (again: capitals, a capital first)": "全角英字 (押すたびに大文字・先頭だけ大文字)",
"F10, Control-T": "F10、Control+T", "Half-width letters (again: the same)": "半角英字 (同上)",
"名詞": "名詞", "人名": "人名", "地名": "地名",
"Space": "スペース",
"Tab, Down": "Tab、↓", "While typing: choose a suggestion (Return commits it); converting: as Space": "入力中: 予測の候補を選ぶ (Return で確定)。変換中: スペースと同じ",
"Suggestions...": "予測と補正...",
"The suggestions while typing, and Mozlumi's typo fixes": "入力中の予測の候補と、Mozlumi の打ち間違いの補正",
"Suggestions and Typo Fixes": "予測と補正",
"Suggestions while typing:": "入力中の予測の候補:",
"3": "3 個", "5": "5 個", "9": "9 個",
"Words for what is typed so far: Tab chooses one, Return commits it": "打った読みから予測した候補: Tab で選んで Return で確定します",
"Typo fixes (Mozlumi)": "打ち間違いの補正 (Mozlumi)",
"Fix romaji typos": "ローマ字の打ち間違いを直す",
"Mozlumi offers what the keys were meant to be": "打とうとしたはずの読みを Mozlumi が候補に出します",
"In the suggestions while typing": "入力中の予測の候補に出す",
"toukyiu: 東京, marked 補正": "toukyiu と打つと「東京」が「補正」の印付きで出ます",
"In the conversion": "変換の候補に出す",
"Space: the fix second in the list, a badge shows it": "スペースで変換したとき、直した候補を 2 番目に出し、紫の「補正」の札で知らせます",
"Return with romaji left over": "ローマ字が残ったまま Return で直す",
"だkら and Return: the fixes (だから); Return again commits": "「だkら」で Return を押すと直した候補 (だから) を出し、もう一度の Return で確定します",
"Learn my typing habits": "打ち癖を覚える",
"The fixes chosen, and the words typed again, come first": "選んだ補正や、打ち直した言葉を覚えて、次から先に出します",
"Strength:": "強さ:", "Fewer": "控えめ", "Normal": "標準", "More": "強め",
"How many fixes Mozlumi offers, how far from what was typed": "どこまで離れた読みまで補正の候補に出すか",
"Mozc has the suggestions only; the typo fixes are Mozlumi's.": "打ち間違いの補正は Mozlumi だけの機能です (Mozc は予測のみ)。",
}
EN = {"名詞": "Noun", "人名": "Person", "地名": "Place",
      "Japanese Input Preferences": "Japanese Input"}

def esc(s):
    out = []
    for ch in s:
        if ch == '"': out.append('\\"')
        elif ch == '\\': out.append('\\\\')
        elif ord(ch) < 128: out.append(ch)
        else: out.append('\\U%04X' % ord(ch))
    return ''.join(out)

def write(path, table):
    with open(path, "w") as f:
        f.write("/* Generated by make-strings.py -- edit it instead */\n")
        for k in sorted(table):
            f.write('"%s" = "%s";\n' % (esc(k), esc(table[k])))

here = os.path.dirname(os.path.abspath(__file__))
write(os.path.join(here, "Japanese.lproj/Localizable.strings"), JA)
write(os.path.join(here, "English.lproj/Localizable.strings"), EN)

src = open(os.path.join(here, "JapaneseInput.m")).read()
lit = r'@"((?:[^"\\]|\\.)*)"'
keys = set(re.findall(r'_\(' + lit + r'\)', src))
for row in re.findall(r'\{(' + lit + r'(?:, ' + lit + r')*)\}', src):
    keys |= set(re.findall(lit, row[0])[1:])     # the names and texts, not the settings
missing = sorted(k for k in keys if k and k not in JA and k not in ("Mozc", "Mozlumi", "、。", "，．", "，。", "、．"))
if missing:
    sys.exit("no Japanese for: %s" % missing)
