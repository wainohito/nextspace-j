/* nbime-qt.cpp: NBInputMethod for Qt 5 and Qt 6 applications.
 *
 * A platform input context (QT_IM_MODULE=nbime): the conversion is
 * core/nbcore.c, as in the GTK applications (gtk/im-nbime.c), with the
 * keys, engine servers, settings and learning of the GNUstep applications.
 * Here: the preedit (QInputMethodEvent, drawn by the application) and the
 * candidates in a window of their own.
 *
 * One source for both: the Makefile builds it against Qt 5 and Qt 6.
 */
#include <QtGui/qpa/qplatforminputcontext.h>
#include <QtGui/qpa/qplatforminputcontextplugin_p.h>

#include <QCoreApplication>
#include <QFontMetrics>
#include <QGuiApplication>
#include <QInputMethod>
#include <QInputMethodEvent>
#include <QInputMethodQueryEvent>
#include <QKeyEvent>
#include <QPainter>
#include <QPalette>
#include <QPointer>
#include <QRasterWindow>
#include <QScreen>
#include <QSocketNotifier>
#include <QTextCharFormat>

#include "nbcore.h"

#define MAX_SHOWN 9

/* ------------------------------------------------------------------ */
/* The candidate window                                                 */

class CandidateWindow : public QRasterWindow
{
public:
  CandidateWindow()
  {
    setFlags(Qt::ToolTip | Qt::FramelessWindowHint | Qt::WindowDoesNotAcceptFocus
	     | Qt::WindowStaysOnTopHint);
    setObjectName(QStringLiteral("nbime-candidates"));
  }

  /* preedit: shown above the list when the application has none (may be
     empty); caret: in screen coordinates. */
  /* notes: for each candidate ("補正"..., or empty); badge: Mozlumi's,
     may be empty; suggestions: while typing (no numbers, Tab chooses,
     selected -1 when none is). */
  void showAt(const QString &preedit, const QStringList &cands, int selected, const QRect &caret,
	      const QStringList &notes = QStringList(), const QString &badge = QString(),
	      bool suggestions = false)
  {
    _preedit = preedit;
    _cands = cands;
    _selected = selected;
    _notes = notes;
    _badge = badge;
    _suggestions = suggestions;
    _font = QGuiApplication::font();
    _font.setPointSizeF(11);
    QFontMetrics fm(_font);
    _line = fm.height() + 2;

    int w = 0, rows = 0;
    if (!_preedit.isEmpty())
      {
	w = qMax(w, textWidth(fm, _preedit));
	rows++;
      }
    if (!_badge.isEmpty())
      {
	w = qMax(w, textWidth(fm, _badge) + 8);
	rows++;
      }
    int first = this->first();
    QFont small = noteFont();
    QFontMetrics sfm(small);
    for (int i = 0; i < MAX_SHOWN && first + i < _cands.size(); i++)
      {
	int nw = note(first + i).isEmpty() ? 0 : textWidth(sfm, note(first + i)) + 12;
	w = qMax(w, textWidth(fm, row(first + i)) + nw);
	rows++;
      }
    if (hasPage())
      {
	w = qMax(w, textWidth(fm, page()));
	rows++;
      }
    QSize size(w + 2 * (PAD + 6), rows * _line + 2 * PAD + (hasSeparator() ? 3 : 0));

    /* The top at the caret's bottom, kept on the screen. */
    QScreen *screen = QGuiApplication::screenAt(caret.center());
    QRect area = screen ? screen->availableGeometry() : QRect(0, 0, 10000, 10000);
    int x = caret.x(), y = caret.bottom() + 3;
    if (y + size.height() > area.bottom())
      y = caret.top() - size.height() - 2;
    if (x + size.width() > area.right())
      x = area.right() - size.width();
    if (x < area.left())
      x = area.left();
    setGeometry(QRect(QPoint(x, y), size));
    if (!isVisible())
      show();
    update();
  }

protected:
  void paintEvent(QPaintEvent *) override
  {
    QPainter p(this);
    QPalette pal = QGuiApplication::palette();
    p.fillRect(QRect(QPoint(0, 0), size()), pal.color(QPalette::Base));
    p.setPen(pal.color(QPalette::Mid));
    p.drawRect(0, 0, width() - 1, height() - 1);
    p.setFont(_font);
    int y = PAD;
    QFontMetrics fm(_font);
    if (!_preedit.isEmpty())
      {
	QFont u = _font;
	u.setUnderline(true);
	p.setFont(u);
	p.setPen(pal.color(QPalette::Text));
	p.drawText(PAD + 6, y + fm.ascent() + 1, _preedit);
	p.setFont(_font);
	y += _line;
	if (hasSeparator() && _badge.isEmpty())
	  {
	    p.setPen(pal.color(QPalette::Mid));
	    p.drawLine(PAD, y + 1, width() - PAD, y + 1);
	    y += 3;
	  }
      }
    if (!_badge.isEmpty())
      {
	/* Mozlumi's badge: white on its colour */
	p.fillRect(QRect(PAD + 4, y + 1, textWidth(fm, _badge) + 8, _line - 2),
		   QColor(QStringLiteral(NB_TYPO_COLOR)));
	p.setPen(Qt::white);
	p.drawText(PAD + 8, y + fm.ascent() + 1, _badge);
	y += _line;
	if (!_cands.isEmpty())
	  {
	    p.setPen(pal.color(QPalette::Mid));
	    p.drawLine(PAD, y + 1, width() - PAD, y + 1);
	    y += 3;
	  }
      }
    int first = this->first();
    QFont small = noteFont();
    for (int i = 0; i < MAX_SHOWN && first + i < _cands.size(); i++)
      {
	bool sel = first + i == _selected;
	if (sel)
	  p.fillRect(QRect(PAD, y, width() - 2 * PAD, _line), pal.color(QPalette::Highlight));
	p.setPen(pal.color(sel ? QPalette::HighlightedText : QPalette::Text));
	p.drawText(PAD + 6, y + fm.ascent() + 1, row(first + i));
	QString n = note(first + i);
	if (!n.isEmpty())
	  {
	    bool typo = n == QStringLiteral("補正");
	    p.setFont(small);
	    p.setPen(typo ? (sel ? QColor(0xea, 0xdc, 0xff) : QColor(QStringLiteral(NB_TYPO_COLOR)))
		     : sel ? pal.color(QPalette::HighlightedText)
		     : pal.color(QPalette::Disabled, QPalette::Text));
	    p.drawText(PAD + 6 + textWidth(fm, row(first + i)) + 12, y + fm.ascent() + 1, n);
	    p.setFont(_font);
	  }
	y += _line;
      }
    if (hasPage())
      {
	p.setPen(pal.color(QPalette::Disabled, QPalette::Text));
	p.drawText(PAD + 6, y + fm.ascent() + 1, page());
      }
  }

private:
  enum { PAD = 3 };
  QString _preedit;
  QStringList _cands;
  QStringList _notes;
  QString _badge;
  bool _suggestions = false;
  int _selected = 0;
  QFont _font;
  int _line = 16;

  bool hasSeparator() const { return !_preedit.isEmpty() && (!_cands.isEmpty() || !_badge.isEmpty()); }
  int first() const { return _selected < 0 ? 0 : (_selected / MAX_SHOWN) * MAX_SHOWN; }
  QString row(int i) const
  {
    return _suggestions ? _cands[i] : QStringLiteral("%1  %2").arg(i % MAX_SHOWN + 1).arg(_cands[i]);
  }
  QString note(int i) const { return i < _notes.size() ? _notes[i] : QString(); }
  QFont noteFont() const
  {
    QFont f = _font;
    f.setPointSizeF(_font.pointSizeF() * 0.85);
    return f;
  }
  bool hasPage() const { return (_suggestions && !_cands.isEmpty()) || _cands.size() > MAX_SHOWN; }
  QString page() const
  {
    if (_suggestions)
      return QStringLiteral("Tab で選択");
    return QStringLiteral("%1 / %2").arg(_selected + 1).arg(_cands.size());
  }
  static int textWidth(const QFontMetrics &fm, const QString &s)
  {
#if QT_VERSION >= QT_VERSION_CHECK(5, 11, 0)
    return fm.horizontalAdvance(s);
#else
    return fm.width(s);
#endif
  }
};

/* One for the application, gone while the application ends: the input
   context goes later, after the connection to the X server. */
static CandidateWindow *panel;

static void
delete_panel()
{
  delete panel;
  panel = nullptr;
}

static CandidateWindow *
the_panel()
{
  if (panel == nullptr)
    {
      panel = new CandidateWindow;
      qAddPostRoutine(delete_panel);
    }
  return panel;
}

/* ------------------------------------------------------------------ */
/* The input context                                                    */

/* UTF-16 units in the first `bytes` bytes of text. */
static int
utf16_length(const char *text, int bytes)
{
  return QString::fromUtf8(text, bytes).length();
}

class NBInputContext : public QPlatformInputContext
{
public:
  NBInputContext()
  {
    static const NBCoreHost ops = { hostPreedit, hostCommit, hostPanel, hostTextBeforeCaret,
				    hostPanelFull };
    _core = nb_core_new(&ops, this);
  }

  ~NBInputContext() override
  {
    nb_core_free(_core);
  }

  bool isValid() const override { return true; }

  void setFocusObject(QObject *object) override
  {
    if (object == _focus)
      return;
    if (_focus)
      nb_core_focus_out(_core);	/* what was typed goes to the old one */
    _focus = object;
    if (object && inputMethodAccepted())
      {
	nb_core_set_app_name(QGuiApplication::applicationDisplayName().toUtf8().constData());
	int fd = nb_core_open_control("qt");
	if (fd >= 0)
	  {
	    QSocketNotifier *n = new QSocketNotifier(fd, QSocketNotifier::Read);
	    QObject::connect(n, &QSocketNotifier::activated, [fd]() { nb_core_control_input(fd); });
	  }
	nb_core_focus_in(_core);
      }
  }

  bool filterEvent(const QEvent *event) override
  {
    if (event->type() != QEvent::KeyPress && event->type() != QEvent::KeyRelease)
      return false;
    if (!_focus)
      return false;
    const QKeyEvent *e = static_cast<const QKeyEvent *>(event);
    NBKey k;
    k.keysym = keysymOf(e);
    if (k.keysym == 0)
      return false;
    Qt::KeyboardModifiers m = e->modifiers();
    k.mods = ((m & Qt::ShiftModifier) ? NB_SHIFT : 0) | ((m & Qt::ControlModifier) ? NB_CONTROL : 0)
      | ((m & Qt::AltModifier) ? NB_ALT : 0) | ((m & Qt::MetaModifier) ? NB_COMMAND : 0);
    k.time = e->timestamp();
    k.press = event->type() == QEvent::KeyPress;
    k.is_modifier = isModifier(e, k.keysym);
    return nb_core_key(_core, &k) == NB_KEY_USED;
  }

  /* The application moved the caret or ended the composition (a click):
     what was typed goes in, as on a Mac. */
  void reset() override { nb_core_commit_all(_core); }
  void commit() override { nb_core_commit_all(_core); }
  void invokeAction(QInputMethod::Action action, int) override
  {
    if (action == QInputMethod::Click)
      nb_core_commit_all(_core);
  }

private:
  NBCore *_core;
  QPointer<QObject> _focus;

  void send(QInputMethodEvent *e)
  {
    if (_focus)
      QCoreApplication::sendEvent(_focus, e);
  }

  static void hostPreedit(void *host, const char *text, const NBSpan *spans, int n, int caret)
  {
    NBInputContext *self = static_cast<NBInputContext *>(host);
    QList<QInputMethodEvent::Attribute> attrs;
    QPalette pal = QGuiApplication::palette();
    for (int i = 0; i < n; i++)
      {
	QTextCharFormat f;
	f.setUnderlineStyle(QTextCharFormat::SingleUnderline);
	if (spans[i].focused)
	  {
	    f.setBackground(pal.color(QPalette::Highlight));
	    f.setForeground(pal.color(QPalette::HighlightedText));
	  }
	int start = utf16_length(text, spans[i].start);
	int end = utf16_length(text, spans[i].end);
	attrs << QInputMethodEvent::Attribute(QInputMethodEvent::TextFormat, start, end - start, f);
      }
    const char *at = g_utf8_offset_to_pointer(text, caret);
    attrs << QInputMethodEvent::Attribute(QInputMethodEvent::Cursor, utf16_length(text, at - text),
					  1, QVariant());
    QInputMethodEvent e(QString::fromUtf8(text), attrs);
    self->send(&e);
  }

  static void hostCommit(void *host, const char *text)
  {
    QInputMethodEvent e;
    e.setCommitString(QString::fromUtf8(text));
    static_cast<NBInputContext *>(host)->send(&e);
  }

  static void hostPanel(void *, const char *preedit, GPtrArray *cands, int selected)
  {
    if ((preedit == nullptr || !*preedit) && cands == nullptr)
      {
	if (panel)
	  panel->hide();
	return;
      }
    QStringList list;
    for (guint i = 0; cands && i < cands->len; i++)
      list << QString::fromUtf8(static_cast<const char *>(g_ptr_array_index(cands, i)));
    the_panel()->showAt(QString::fromUtf8(preedit ? preedit : ""), list, selected, caretOnScreen());
  }

  static void hostPanelFull(void *, const NBPanel *p)
  {
    if ((p->preedit == nullptr || !*p->preedit) && p->cands == nullptr && p->badge == nullptr)
      {
	if (panel)
	  panel->hide();
	return;
      }
    QStringList list, notes;
    for (guint i = 0; p->cands && i < p->cands->len; i++)
      {
	list << QString::fromUtf8(static_cast<const char *>(g_ptr_array_index(p->cands, i)));
	notes << QString::fromUtf8(p->notes && i < p->notes->len
				   ? static_cast<const char *>(g_ptr_array_index(p->notes, i)) : "");
      }
    the_panel()->showAt(QString::fromUtf8(p->preedit ? p->preedit : ""), list, p->selected,
			caretOnScreen(), notes, QString::fromUtf8(p->badge ? p->badge : ""),
			p->suggestions);
  }

  static QRect caretOnScreen()
  {
    QRectF r = QGuiApplication::inputMethod()->cursorRectangle();
    QWindow *w = QGuiApplication::focusWindow();
    QPoint top = r.topLeft().toPoint();
    if (w)
      top = w->mapToGlobal(top);
    return QRect(top, QSize(qMax(1, int(r.width())), qMax(16, int(r.height()))));
  }

  static char *hostTextBeforeCaret(void *host)
  {
    NBInputContext *self = static_cast<NBInputContext *>(host);
    if (!self->_focus)
      return nullptr;
    QInputMethodQueryEvent q(Qt::ImTextBeforeCursor);
    QCoreApplication::sendEvent(self->_focus, &q);
    QString s = q.value(Qt::ImTextBeforeCursor).toString();
    if (s.isEmpty())
      {
	QInputMethodQueryEvent q2(Qt::ImSurroundingText | Qt::ImCursorPosition);
	QCoreApplication::sendEvent(self->_focus, &q2);
	s = q2.value(Qt::ImSurroundingText).toString().left(q2.value(Qt::ImCursorPosition).toInt());
      }
    return s.isEmpty() ? nullptr : g_strdup(s.toUtf8().constData());
  }

  /* The X keysym (xcb gives it); else from the Qt key, for what is
     typed here. */
  static guint keysymOf(const QKeyEvent *e)
  {
    if (e->nativeVirtualKey() != 0)
      return e->nativeVirtualKey();
    switch (e->key())
      {
      case Qt::Key_Return: return 0xff0d;
      case Qt::Key_Enter: return 0xff8d;
      case Qt::Key_Escape: return 0xff1b;
      case Qt::Key_Backspace: return 0xff08;
      case Qt::Key_Tab: return 0xff09;
      case Qt::Key_Backtab: return 0xfe20;
      case Qt::Key_Left: return 0xff51;
      case Qt::Key_Up: return 0xff52;
      case Qt::Key_Right: return 0xff53;
      case Qt::Key_Down: return 0xff54;
      case Qt::Key_F6: return 0xffc3;
      case Qt::Key_F7: return 0xffc4;
      case Qt::Key_F8: return 0xffc5;
      case Qt::Key_F9: return 0xffc6;
      case Qt::Key_F10: return 0xffc7;
      case Qt::Key_Shift: return 0xffe1;
      case Qt::Key_Control: return 0xffe3;
      case Qt::Key_Alt: return 0xffe9;
      case Qt::Key_Meta: return 0xffeb;
      default:
	break;
      }
    QString t = e->text();
    if (t.size() == 1 && t[0].unicode() >= 0x20)
      {
	uint c = t[0].unicode();
	return c < 0x100 ? c : 0x01000000 | c;
      }
    return 0;
  }

  static bool isModifier(const QKeyEvent *e, guint keysym)
  {
    switch (e->key())
      {
      case Qt::Key_Shift: case Qt::Key_Control: case Qt::Key_Meta: case Qt::Key_Alt:
      case Qt::Key_AltGr: case Qt::Key_Super_L: case Qt::Key_Super_R: case Qt::Key_CapsLock:
      case Qt::Key_Hyper_L: case Qt::Key_Hyper_R:
	return true;
      default:
	return (keysym >= 0xffe1 && keysym <= 0xffee) || (keysym >= 0xfe01 && keysym <= 0xfe0f);
      }
  }
};

/* ------------------------------------------------------------------ */

class NBInputContextPlugin : public QPlatformInputContextPlugin
{
  Q_OBJECT
  Q_PLUGIN_METADATA(IID QPlatformInputContextFactoryInterface_iid FILE "nbime.json")

public:
  QPlatformInputContext *create(const QString &key, const QStringList &) override
  {
    if (key.compare(QLatin1String("nbime"), Qt::CaseInsensitive) == 0)
      return new NBInputContext;
    return nullptr;
  }
};

#include "nbime-qt.moc"
