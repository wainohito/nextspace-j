# NBInputMethod engine protocol (v4, NEXTSPACE-J)

Each conversion engine runs as its own server process and listens on a UNIX
stream socket:

    /tmp/nbime-<uid>/<engine>.sock        (directory mode 0700)

e.g. `/tmp/nbime-5000/anthy.sock`, `/tmp/nbime-5000/azookey.sock`.

Requests and replies are UTF-8 lines ending in `\n`. Fields are separated by
`\t`; clients replace tabs and newlines inside fields with spaces. A client
may send several requests on one connection.

## PING

    PING
    -> OK <TAB> <engine-name>

## CONVERT

    CONVERT <TAB> <left-context> <TAB> <hiragana>
    -> OK <TAB> <n>
       <candidate 1>
       ...
       <candidate n>

`left-context` is the text before the caret (up to ~40 characters, may be
empty). Engines that cannot use it ignore it (anthy); azooKey passes it to
Zenzai. Candidates are whole-reading conversions, best first.

## SEGMENT (v1)

    SEGMENT <TAB> <left-context> <TAB> <hiragana> <TAB> <fixed>
    -> OK <TAB> <n>
       <reading 1> <TAB> <candidate> [<TAB> <candidate> ...]
       ...

Splits the reading into bunsetsu. `fixed` is a comma-separated list of
lengths (characters) the first segments must have, possibly empty; the
engine splits the rest. Each line gives the segment's reading (hiragana)
and its candidates, best first. An engine may give only the best one
(azooKey); the client then asks CANDIDATES when the user wants the list.

## CANDIDATES (v1)

    CANDIDATES <TAB> <left-context> <TAB> <hiragana>
    -> OK <TAB> <n>
       <candidate 1>
       ...

Every candidate for the reading taken as one segment. The client passes
the text before the segment (the committed text plus the segments before
it) as the left context.

## STATUS, ZENZAI (azooKey only)

    STATUS              -> OK <TAB> zenzai=on|off|none
    ZENZAI <TAB> on|off -> OK <TAB> zenzai=on|off

Zenzai can be switched while the server runs (the model stays loaded);
`none` means no model was given (`--zenz`). The Dock extra uses these.

## USERDICT (v2)

    USERDICT -> OK [<TAB> <n>]

Reads the user dictionary again: `~/Library/NBIME/userdict.tsv`, one word
a line, `reading <TAB> word <TAB> kind` (kind: 名詞, 人名 or 地名; `#`
starts a comment). Servers also read it when they start. azooKey takes
the words as its dynamic user dictionary (and prefers a conversion that
has one over Zenzai's choice when Zenzai left it out); anthy puts them in
its private dictionary, and takes out the ones it put there before
(listed in `~/Library/NBIME/anthy-userdict.applied`). nbime-mozc and
nbime-mozlumi put them in a dictionary named NBInputMethod of Mozc's
user dictionary (`user_dictionary.db` in their profile; the kinds become
名詞, 人名 and 地名), replacing it whole, and reload it: `<n>` is the
number of words. Preferences (Japanese Input, Words...) writes the file
and sends USERDICT to both engines.

## FORGET (NEXTSPACE-J)

    FORGET -> OK

Clears the engine's own learning (Mozc: its user history and
predictions). The IME's learning (`~/Library/NBIME/learning.plist`) is
the client's: Preferences removes it and sends FORGET to both engines.

## Errors

    -> ERR <TAB> <message>

## Romaji (v3, NEXTSPACE-J)

    SEGMENT <TAB> <left-context> <TAB> <hiragana> <TAB> <fixed> [<TAB> <romaji>]
    CANDIDATES <TAB> <left-context> <TAB> <hiragana> [<TAB> <romaji>]

The keys as typed, when the client has them (the whole reading, no fixed
lengths) and they are plain romaji (`a`-`z` and `-`). nbime-mozc and
nbime-mozlumi type them into a Mozc session, so that Mozlumi can fix
romaji typos ("nihonngp" -> にほんご 日本語); without them they type the
hiragana. The readings of the segments may then differ from `<hiragana>`:
the client takes them as the reading, unless only the width of letters
differs (Mozc gives letters left in a reading half width).

## The session (v4, NEXTSPACE-J)

nbime-mozc and nbime-mozlumi keep a Mozc session for each connection, as
an IME keeps one, so that Mozlumi's typo fixes work as in Mozlumi itself
(its manual: the suggestions while typing, the fixes after Space and
Enter, the learning when committed). `<keys>` is the romaji as typed
(`a`-`z`, `A`-`Z`, `0`-`9`, `-`; `,` and `.` with the punctuation 、。);
the client sends the whole of it each time, and the server types only
what was added when it can. An engine without a session answers
`ERR <TAB> unknown command` to these: the client keeps to SEGMENT
(v1-v3) for that connection.

    TYPE <TAB> <left-context> <TAB> <keys>
    -> OK <TAB> <n>
       <value> <TAB> <note>          (the suggestions, best first)

After each key typed or deleted. `<note>` is `補正` for Mozlumi's typo
fixes, else empty. The client shows the suggestions under the reading
(Tab or Down chooses one, Return commits it, typing on commits it too).

    SPACE <TAB> <left-context> <TAB> <keys>
    ENTER <TAB> <left-context> <TAB> <keys>
    -> OK <TAB> <n>
       S <TAB> <reading> <TAB> <value>                 (each segment)
       C <TAB> <value> <TAB> <span> <TAB> <note> <TAB> <key>
                                                        (segment 1's list)
       H <TAB> <hint>                                  (Mozlumi's badge)
    -> OK <TAB> 1
       R <TAB> <text>                (ENTER: committed, nothing to fix)

SPACE converts. Segment 1's list is the C lines, the one shown first;
a Mozlumi fix (`<note>` `補正`, or `入力のまま` for the keys as typed)
may take the place of `<span>` segments, its reading being `<key>`. The
client shows `補正：<hint>` while such a fix is offered and not chosen.
ENTER is Return with romaji left in the reading ("dakra"): Mozlumi's
fixes as a conversion, or R when it commits as it is (Mozc; a reading
without romaji left).

    COMMIT <TAB> <left-context> <TAB> <keys> <TAB> <how> [<TAB> <arg> [<TAB> <value> ...]]
    -> OK <TAB> 1
       <text committed>

What the client committed, so that Mozc learns it and Mozlumi the fixes
chosen and the typing habits (sent after the client has put the text in):
`P <n>` the suggestion n (from 0), `K` the reading as it is, `C <n>`
segment 1's candidate n (one segment), `S <lengths> <values>` the
segments of these lengths (characters of their readings, `,` between)
with these values. A conversion of the same keys stays in the session.

    CANCEL               -> OK <TAB> 0          (the composition thrown away)
    OPTIONS <TAB> <key>=<value> ...
    -> OK <TAB> <n>
       <the settings of Mozc's set>

The IME's settings, sent once on each connection and again when they
change: `typo`, `typo_suggest`, `typo_convert`, `typo_enter`,
`typo_learn` (0/1; Mozlumi's typo fixes, in the suggestions, in the
conversion, at Enter, learning), `typo_strength` (0 normal, 1 strong, 2
weak), `suggest` (the suggestions while typing, 0 none) and `learn`
(0/1). Mozc's settings the engine lacks are left out of the reply.

## Engines (NEXTSPACE-J)

    mozc        nbime-mozc     Mozc 3.33 (google/mozc), in process
    mozlumi     nbime-mozlumi  Mozlumi (Mozc with romaji typo fixes)

One source (server-mozc/), built in each tree. A server answers several
connections (every app keeps one open). Only the engine chosen runs:
nbime-start.sh starts it when an app can't reach it, `only ENGINE` when
the tray or Preferences switches. STATUS answers `zenzai=none`.

## The tray and the applications (NEXTSPACE-J)

No distributed notifications: datagrams on UNIX sockets in
/tmp/nbime-<uid>/.

    menu.sock               (the tray)   STATE <TAB> pid <TAB> enabled <TAB> active <TAB> name [<TAB> engine]
    gnustep-<pid>.sock      (an app)     ENABLE <TAB> 0|1,  QUERY
    gtk-<pid>.sock          (an app)     the same
    qt-<pid>.sock           (an app)     the same
    xim-<pid>.sock          (nbime-xim-conv, for an XIM app)  the same

The tray, when it starts, sends QUERY to every app socket (the app in
front answers with STATE) and removes those no one reads.

## XIM applications (NEXTSPACE-J)

xterm, Emacs, Tk, Java, GTK 2, SDL and the dockapps know only XIM
(XMODIFIERS=@im=nbime). Two programs (xim/):

    nbime-xim       the desk: the XIM server, for the whole session.
                    Small (no conversion, no window, no GLib): the
                    applications look for the server when they start,
                    and many don't come back to it later.
    nbime-xim-conv  core/nbcore.c and the candidate window (GTK 3). The
                    desk starts it when an XIM application takes the
                    focus or a key; it ends when no XIM application is
                    left, or after 10 minutes without a key from one.

The desk tells an application by the pid of its window (_NET_WM_PID,
else the X server's X-Resource), so each has its own mode and tray
socket. GNUstep applications open XIM too (libs-back): their keys go
back to them untouched, NBInputMethod.bundle converts there. The talk
of the two programs is described at the top of xim/nbime-xim.c.
The reading is drawn in the candidate window at the caret
(over-the-spot); NBIME_XIM_ONTHESPOT=1 offers the applications to draw
it themselves (preedit callbacks).

The engine is the Engine setting (~/Library/Preferences/
org.nextbsd.NBInputMethod.plist): the input methods read the file again
at the next key when it has changed (its time in nanoseconds and its
inode), so a change in Preferences or the tray acts at once.
