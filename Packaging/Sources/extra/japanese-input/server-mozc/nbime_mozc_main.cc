// nbime-mozc: an NBInputMethod engine server (PROTOCOL.md) built on Mozc's
// session layer, in process (no mozc_server). The same source builds in
// google/mozc (nbime-mozc) and in Mozlumi (nbime-mozlumi).
//
// SEGMENT and CANDIDATES replay the keys into a fresh session: the romaji
// as typed when the client gives it (NEXTSPACE-J protocol v3), else the
// kana. TYPE, SPACE, ENTER and COMMIT (v4) use the session of the
// connection, kept as an IME keeps it (class Live), so that Mozlumi's
// romaji typo fixes work as in Mozlumi itself: the suggestions while
// typing, the fixes after Space and Enter, the learning when committed.
// The left context goes to the session as the preceding text.

#include <poll.h>
#include <signal.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>

#include <algorithm>
#include <csignal>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <map>
#include <memory>
#include <string>
#include <vector>

#include "absl/flags/flag.h"
#include "absl/strings/match.h"
#include "absl/strings/numbers.h"
#include "absl/strings/str_cat.h"
#include "absl/strings/str_join.h"
#include "absl/strings/str_split.h"
#include "absl/strings/string_view.h"
#include "base/file_util.h"
#include "base/init_mozc.h"
#include "base/system_util.h"
#include "base/util.h"
#include "dictionary/user_dictionary_storage.h"
#include "engine/engine_factory.h"
#include "protocol/commands.pb.h"
#include "protocol/config.pb.h"
#include "protocol/user_dictionary_storage.pb.h"
#include "session/session_handler.h"

ABSL_FLAG(std::string, engine_name, "mozc",
          "Name of this engine: the socket is /tmp/nbime-<uid>/<name>.sock");
ABSL_FLAG(std::string, socket, "", "Socket path (default from engine_name)");
ABSL_FLAG(std::string, profile, "",
          "Mozc profile directory (default ~/Library/NBIME/<name>)");

namespace {

using ::mozc::commands::Command;
using ::mozc::commands::Input;
using ::mozc::commands::KeyEvent;
using ::mozc::commands::Output;
using ::mozc::commands::SessionCommand;

constexpr int kMaxResizeSteps = 64;

class MozcEngine {
 public:
  explicit MozcEngine(std::unique_ptr<mozc::EngineInterface> engine)
      : handler_(std::move(engine)) {
    // MS-IME keys: Shift+Left/Right resize the focused segment, Left/Right
    // move the focus, Space converts and opens the list.
    Command get;
    get.mutable_input()->set_type(Input::GET_CONFIG);
    handler_.EvalCommand(&get);
    mozc::config::Config config = get.output().config();
    config.set_session_keymap(mozc::config::Config::MSIME);
    config.set_preedit_method(mozc::config::Config::ROMAN);
    Command set;
    set.mutable_input()->set_type(Input::SET_CONFIG);
    *set.mutable_input()->mutable_config() = config;
    handler_.EvalCommand(&set);
  }

  // Mozc's learning (user history) to the profile directory.
  void Sync() { Eval(Input::SYNC_DATA); }

  // The dictionaries again (the user dictionary written by ApplyUserDict),
  // before the next request.
  void Reload() { Eval(Input::RELOAD_AND_WAIT); }

  // Mozc's own learning forgotten (the IME's, learning.plist, is the
  // client's).
  void Forget() {
    Eval(Input::CLEAR_USER_HISTORY);
    Eval(Input::CLEAR_USER_PREDICTION);
    Sync();
  }

  // One conversion: a session that types `romaji` (or `kana`) and converts.
  class Conversion {
   public:
    Conversion(mozc::SessionHandler *handler,
               absl::string_view context)
        : handler_(handler), context_(context) {
      Command c;
      c.mutable_input()->set_type(Input::CREATE_SESSION);
      handler_->EvalCommand(&c);
      id_ = c.output().id();
      SessionCommand on;
      on.set_type(SessionCommand::TURN_ON_IME);
      on.set_composition_mode(mozc::commands::HIRAGANA);
      Send(on);
    }
    ~Conversion() {
      SessionCommand revert;
      revert.set_type(SessionCommand::REVERT);
      Send(revert);
      Command c;
      c.mutable_input()->set_type(Input::DELETE_SESSION);
      c.mutable_input()->set_id(id_);
      handler_->EvalCommand(&c);
    }

    void TypeRomaji(absl::string_view romaji) {
      for (char ch : romaji) {
        KeyEvent key;
        key.set_key_code(static_cast<unsigned char>(ch));
        Key(key);
      }
    }
    void TypeKana(absl::string_view kana) {
      for (const std::string &ch : mozc::Util::SplitStringToUtf8Chars(kana)) {
        KeyEvent key;
        key.set_key_string(ch);
        Key(key);
      }
    }
    const Output &Special(KeyEvent::SpecialKey special, bool shift = false) {
      KeyEvent key;
      key.set_special_key(special);
      if (shift) key.add_modifier_keys(KeyEvent::SHIFT);
      return Key(key);
    }

    // The segments of the conversion: (reading, value).
    std::vector<std::pair<std::string, std::string>> Segments() const {
      std::vector<std::pair<std::string, std::string>> segments;
      for (const auto &seg : last_.preedit().segment()) {
        segments.emplace_back(seg.has_key() ? seg.key() : seg.value(),
                              seg.value());
      }
      return segments;
    }
    int Focus() const {
      // The focused (highlighted) segment.
      int i = 0;
      for (const auto &seg : last_.preedit().segment()) {
        if (seg.annotation() == mozc::commands::Preedit::Segment::HIGHLIGHT) return i;
        ++i;
      }
      return 0;
    }
    std::vector<std::string> Candidates() const {
      std::vector<std::string> values;
      for (const auto &c : last_.all_candidate_words().candidates()) {
        if (std::find(values.begin(), values.end(), c.value()) ==
            values.end()) {
          values.push_back(c.value());
        }
      }
      return values;
    }
    bool Converting() const {
      return last_.preedit().segment_size() > 0 &&
             last_.preedit().has_highlighted_position();
    }

   private:
    const Output &Key(const KeyEvent &key) {
      Command c;
      c.mutable_input()->set_type(Input::SEND_KEY);
      c.mutable_input()->set_id(id_);
      *c.mutable_input()->mutable_key() = key;
      c.mutable_input()->mutable_context()->set_preceding_text(context_);
      handler_->EvalCommand(&c);
      last_ = c.output();
      return last_;
    }
    void Send(const SessionCommand &command) {
      Command c;
      c.mutable_input()->set_type(Input::SEND_COMMAND);
      c.mutable_input()->set_id(id_);
      *c.mutable_input()->mutable_command() = command;
      c.mutable_input()->mutable_context()->set_preceding_text(context_);
      handler_->EvalCommand(&c);
    }

    mozc::SessionHandler *handler_;
    std::string context_;
    uint64_t id_ = 0;
    Output last_;
  };

  // SEGMENT: lines "reading \t best".
  std::vector<std::string> Segment(absl::string_view context,
                                   absl::string_view kana,
                                   const std::vector<int> &fixed,
                                   absl::string_view romaji) {
    Conversion conv(&handler_, context);
    if (!romaji.empty()) {
      conv.TypeRomaji(romaji);
    } else {
      conv.TypeKana(kana);
    }
    conv.Special(KeyEvent::SPACE);
    for (size_t i = 0; i < fixed.size() && conv.Converting(); ++i) {
      for (int step = 0; step < kMaxResizeSteps; ++step) {
        const auto segments = conv.Segments();
        const int focus = conv.Focus();
        if (focus >= static_cast<int>(segments.size())) break;
        const int len = mozc::Util::CharsLen(segments[focus].first);
        if (len == fixed[i]) break;
        conv.Special(len > fixed[i] ? KeyEvent::LEFT : KeyEvent::RIGHT, true);
        if (conv.Segments() == segments) break;  // can't resize further
      }
      if (i + 1 < fixed.size()) conv.Special(KeyEvent::RIGHT);
    }
    std::vector<std::string> lines;
    for (const auto &[reading, value] : conv.Segments()) {
      lines.push_back(absl::StrCat(reading, "\t", value));
    }
    return lines;
  }

  // CANDIDATES / CONVERT: every candidate for the reading as one segment.
  std::vector<std::string> Candidates(absl::string_view context,
                                      absl::string_view kana,
                                      absl::string_view romaji) {
    Conversion conv(&handler_, context);
    if (!romaji.empty()) {
      conv.TypeRomaji(romaji);
    } else {
      conv.TypeKana(kana);
    }
    conv.Special(KeyEvent::SPACE);
    for (int step = 0; step < kMaxResizeSteps && conv.Segments().size() > 1;
         ++step) {
      const auto segments = conv.Segments();
      conv.Special(KeyEvent::RIGHT, true);
      if (conv.Segments() == segments) break;
    }
    conv.Special(KeyEvent::SPACE);  // opens the list
    std::vector<std::string> values = conv.Candidates();
    if (values.empty()) {
      for (const auto &seg : conv.Segments()) values.push_back(seg.second);
      if (!values.empty()) values = {absl::StrJoin(values, "")};
    }
    return values;
  }

  mozc::SessionHandler *handler() { return &handler_; }

  // OPTIONS (PROTOCOL.md v4): the settings of the IME that Mozc (Mozlumi)
  // applies. A field this tree's Config does not have (google/mozc has no
  // typo settings) is left out. Returns the names set.
  std::vector<std::string> SetOptions(
      const std::vector<std::pair<std::string, std::string>> &options) {
    Command get;
    get.mutable_input()->set_type(Input::GET_CONFIG);
    handler_.EvalCommand(&get);
    mozc::config::Config config = get.output().config();
    const auto *desc = config.GetDescriptor();
    const auto *refl = config.GetReflection();
    std::vector<std::string> done;
    auto set = [&](const char *field, int value) {
      const auto *f = desc->FindFieldByName(field);
      if (f == nullptr) return;
      switch (f->cpp_type()) {
        case google::protobuf::FieldDescriptor::CPPTYPE_BOOL:
          refl->SetBool(&config, f, value != 0);
          break;
        case google::protobuf::FieldDescriptor::CPPTYPE_ENUM: {
          const auto *v = f->enum_type()->FindValueByNumber(value);
          if (v == nullptr) return;
          refl->SetEnum(&config, f, v);
          break;
        }
        case google::protobuf::FieldDescriptor::CPPTYPE_UINT32:
          refl->SetUInt32(&config, f, value);
          break;
        case google::protobuf::FieldDescriptor::CPPTYPE_INT32:
          refl->SetInt32(&config, f, value);
          break;
        default:
          return;
      }
      done.push_back(field);
    };
    for (const auto &[key, text] : options) {
      int v = 0;
      if (!absl::SimpleAtoi(text, &v)) continue;
      if (key == "typo") set("use_typing_correction", v);
      else if (key == "typo_suggest") set("use_typo_correction_suggestion", v);
      else if (key == "typo_convert") set("use_typo_correction_conversion", v);
      else if (key == "typo_enter") set("use_typo_correction_enter", v);
      else if (key == "typo_learn") set("use_typo_correction_learning", v);
      // 0 normal, 1 strong, 2 weak (Config.TypoCorrectionStrength)
      else if (key == "typo_strength") set("typo_correction_strength", v);
      else if (key == "suggest") {
        // 0: no suggestions while typing
        set("use_history_suggest", v > 0);
        set("use_dictionary_suggest", v > 0);
        set("use_realtime_conversion", v > 0);
        if (v > 0) set("suggestions_size", std::min(v, 9));
      }
      // the IME's "learn what I choose": Mozc learns or only reads
      else if (key == "learn") set("history_learning_level", v ? 0 : 1);
    }
    Command s;
    s.mutable_input()->set_type(Input::SET_CONFIG);
    *s.mutable_input()->mutable_config() = config;
    handler_.EvalCommand(&s);
    return done;
  }

 private:
  void Eval(Input::CommandType type) {
    Command c;
    c.mutable_input()->set_type(type);
    handler_.EvalCommand(&c);
  }

  mozc::SessionHandler handler_;
};

// The session of one connection (PROTOCOL.md v4), kept from one request to
// the next as the session of an IME is: Mozlumi offers its typo fixes for
// the keys typed, and learns when what was typed is committed (the fixes
// chosen, the keys typed again after a conversion). The keys go in as the
// client says they are now: the new ones are typed on, else the input is
// reverted and typed again (Mozlumi keeps what it converted before, for
// the learning of what is typed again).
class Live {
 public:
  explicit Live(mozc::SessionHandler *handler) : handler_(handler) {}
  ~Live() {
    if (id_ != 0) {
      Command c;
      c.mutable_input()->set_type(Input::DELETE_SESSION);
      c.mutable_input()->set_id(id_);
      handler_->EvalCommand(&c);
    }
  }

  // The composition of `romaji`, the client's context before it; with
  // `keep`, its conversion stays when it is of the same keys (COMMIT).
  void Sync(absl::string_view context, absl::string_view romaji,
            bool keep = false) {
    context_ = std::string(context);
    Open();
    if (keep && converting_ && romaji == typed_ && !committed_) return;
    if (converting_) {
      Special(KeyEvent::ESCAPE);  // back to the composition
      converting_ = false;
    }
    if (absl::StartsWith(romaji, typed_) && !committed_) {
      for (char ch : romaji.substr(typed_.size())) TypeChar(ch);
    } else {
      Revert();
      for (char ch : romaji) TypeChar(ch);
    }
    committed_ = false;
    typed_ = std::string(romaji);
  }

  // The suggestions shown while typing: "value <TAB> note".
  std::vector<std::string> Suggestions() {
    suggestion_ids_.clear();
    std::vector<std::string> lines;
    const auto &words = last_.all_candidate_words();
    if (words.category() != mozc::commands::SUGGESTION &&
        words.category() != mozc::commands::PREDICTION) {
      return lines;
    }
    for (const auto &c : words.candidates()) {
      suggestion_ids_.push_back(c.id());
      lines.push_back(absl::StrCat(Clean(c.value()), "\t", Note(c)));
    }
    return lines;
  }

  // Space: the conversion (PROTOCOL.md v4, SPACE).
  std::vector<std::string> Convert() {
    Special(KeyEvent::SPACE);
    converting_ = Converting();
    return ConversionLines();
  }

  // Enter: committed (R), else what Mozlumi offers instead (as SPACE).
  std::vector<std::string> Enter() {
    Special(KeyEvent::ENTER);
    if (last_.has_result() || !Converting()) {
      Done();
      return {absl::StrCat("R\t", Clean(last_.result().value()))};
    }
    converting_ = true;
    return ConversionLines();
  }

  // COMMIT: what the client committed, so that Mozc learns as it would.
  //   C <i>                 candidate i of the first segment (SPACE's C)
  //   S <lengths> <values>  the segments as committed
  //   P <i>                 suggestion i (TYPE's)
  //   K                     the composition as it is
  // Returns what Mozc committed.
  std::string Commit(absl::string_view how, absl::string_view arg,
                     const std::vector<absl::string_view> &values) {
    if (how == "P") {
      int i = -1;
      if (converting_ || !absl::SimpleAtoi(arg, &i) || i < 0 ||
          i >= static_cast<int>(suggestion_ids_.size())) {
        return Cancel();
      }
      SessionCommand c;
      c.set_type(SessionCommand::SUBMIT_CANDIDATE);
      c.set_id(suggestion_ids_[i]);
      Send(c);
    } else if (how == "K") {
      if (converting_) Special(KeyEvent::ESCAPE);
      SessionCommand c;
      c.set_type(SessionCommand::SUBMIT);
      Send(c);
    } else {
      if (!converting_) {
        Special(KeyEvent::SPACE);
        converting_ = Converting();
        ConversionLines();
      }
      if (!converting_) return Cancel();
      if (how == "C") {
        int i = -1;
        if (!absl::SimpleAtoi(arg, &i) || i < 0 ||
            i >= static_cast<int>(candidate_ids_.size()) || !AtFirst()) {
          return Cancel();
        }
        SessionCommand c;
        c.set_type(SessionCommand::SELECT_CANDIDATE);
        c.set_id(candidate_ids_[i]);
        Send(c);
      } else if (how == "S") {
        if (!Choose(arg, values)) return Cancel();
      } else {
        return Cancel();
      }
      SessionCommand c;
      c.set_type(SessionCommand::SUBMIT);
      Send(c);
    }
    const std::string result = last_.result().value();
    Done();
    return result;
  }

  std::string Cancel() {
    if (id_ != 0) Revert();
    typed_.clear();
    converting_ = false;
    return "";
  }

 private:
  void Open() {
    if (id_ != 0) return;
    Command c;
    c.mutable_input()->set_type(Input::CREATE_SESSION);
    handler_->EvalCommand(&c);
    id_ = c.output().id();
    SessionCommand on;
    on.set_type(SessionCommand::TURN_ON_IME);
    on.set_composition_mode(mozc::commands::HIRAGANA);
    Send(on);
    typed_.clear();
    converting_ = false;
  }
  void Done() {
    typed_.clear();
    converting_ = false;
    committed_ = true;
  }
  void Revert() {
    SessionCommand revert;
    revert.set_type(SessionCommand::REVERT);
    Send(revert);
  }
  bool Converting() const {
    return last_.preedit().segment_size() > 0 &&
           last_.preedit().has_highlighted_position();
  }
  // The focus on the first segment.
  bool AtFirst() const {
    return last_.preedit().segment_size() > 0 &&
           last_.preedit().segment(0).annotation() ==
               mozc::commands::Preedit::Segment::HIGHLIGHT;
  }
  int Focus() const {
    int i = 0;
    for (const auto &seg : last_.preedit().segment()) {
      if (seg.annotation() == mozc::commands::Preedit::Segment::HIGHLIGHT) {
        return i;
      }
      ++i;
    }
    return 0;
  }

  // What the client shows by a candidate: Mozlumi's 補正 (a typo fix),
  // 入力のまま (the input as typed, beside the fixes), Mozc's <もしかして...>.
  static std::string Note(const mozc::commands::CandidateWord &c) {
    const std::string &d = c.annotation().description();
    bool typo = false, spelling = false;
    for (int a : c.attributes()) {
      typo |= a == mozc::commands::TYPING_CORRECTION;
      spelling |= a == mozc::commands::SPELLING_CORRECTION;
    }
    if (typo) return "補正";
    if (d == "補正" || d == "入力のまま") return d;
    if (spelling || absl::StartsWith(d, "<もしかして")) return Clean(d);
    return "";
  }

  // SPACE's lines:
  //   S <reading> <value>                    every segment
  //   C <value> <segments> <note> <reading>  the first one's candidates:
  //                                          <segments> it takes the place
  //                                          of, <reading> when not the
  //                                          first segment's
  //   H <text>                               Mozlumi's badge (補正：...)
  std::vector<std::string> ConversionLines() {
    std::vector<std::string> lines;
    candidate_ids_.clear();
    if (!Converting()) return lines;
    for (const auto &seg : last_.preedit().segment()) {
      lines.push_back(absl::StrCat("S\t",
                                   Clean(seg.has_key() ? seg.key()
                                                       : seg.value()),
                                   "\t", Clean(seg.value())));
    }
    if (AtFirst()) {
      for (const auto &c : last_.all_candidate_words().candidates()) {
        candidate_ids_.push_back(c.id());
        // Mozlumi's fixes (and the input as typed beside them) are of the
        // whole input: they take the place of every segment.
        const std::string note = Note(c);
        const int span = (note == "補正" || note == "入力のまま")
                             ? last_.preedit().segment_size()
                             : std::max(1, c.num_segments_in_candidate());
        lines.push_back(absl::StrCat("C\t", Clean(c.value()), "\t", span,
                                     "\t", note, "\t", Clean(c.key())));
      }
    }
    const auto *f =
        last_.GetDescriptor()->FindFieldByName("typing_correction_hint");
    if (f != nullptr) {
      const std::string hint = last_.GetReflection()->GetString(last_, f);
      if (!hint.empty()) lines.push_back(absl::StrCat("H\t", Clean(hint)));
    }
    return lines;
  }

  // The segments as the client has them: `lengths` (characters, comma
  // separated), a value for each.
  bool Choose(absl::string_view lengths,
              const std::vector<absl::string_view> &values) {
    std::vector<int> lens;
    for (absl::string_view n : absl::StrSplit(lengths, ',', absl::SkipEmpty())) {
      int v = 0;
      if (!absl::SimpleAtoi(n, &v) || v <= 0) return false;
      lens.push_back(v);
    }
    if (lens.empty() || lens.size() != values.size()) return false;
    // To the first segment.
    for (int step = 0; step < kMaxResizeSteps && Focus() > 0; ++step) {
      Special(KeyEvent::LEFT);
    }
    for (size_t i = 0; i < lens.size(); ++i) {
      for (int step = 0; step < kMaxResizeSteps; ++step) {
        const int focus = Focus();
        if (focus >= last_.preedit().segment_size()) return false;
        const auto &seg = last_.preedit().segment(focus);
        const int len = mozc::Util::CharsLen(seg.has_key() ? seg.key()
                                                           : seg.value());
        if (len == lens[i]) break;
        const std::string before = last_.preedit().DebugString();
        Special(len > lens[i] ? KeyEvent::LEFT : KeyEvent::RIGHT, true);
        if (last_.preedit().DebugString() == before) return false;
      }
      for (const auto &c : last_.all_candidate_words().candidates()) {
        if (c.value() == values[i]) {
          SessionCommand h;
          h.set_type(SessionCommand::HIGHLIGHT_CANDIDATE);
          h.set_id(c.id());
          Send(h);
          break;
        }
      }
      if (i + 1 < lens.size()) Special(KeyEvent::RIGHT);
    }
    return static_cast<int>(lens.size()) == last_.preedit().segment_size();
  }

  void TypeChar(char ch) {
    KeyEvent key;
    key.set_key_code(static_cast<unsigned char>(ch));
    Key(key);
  }
  const Output &Special(KeyEvent::SpecialKey special, bool shift = false) {
    KeyEvent key;
    key.set_special_key(special);
    if (shift) key.add_modifier_keys(KeyEvent::SHIFT);
    return Key(key);
  }
  const Output &Key(const KeyEvent &key) {
    Command c;
    c.mutable_input()->set_type(Input::SEND_KEY);
    c.mutable_input()->set_id(id_);
    *c.mutable_input()->mutable_key() = key;
    c.mutable_input()->mutable_context()->set_preceding_text(context_);
    handler_->EvalCommand(&c);
    last_ = c.output();
    Lost();
    return last_;
  }
  void Send(const SessionCommand &command) {
    Command c;
    c.mutable_input()->set_type(Input::SEND_COMMAND);
    c.mutable_input()->set_id(id_);
    *c.mutable_input()->mutable_command() = command;
    c.mutable_input()->mutable_context()->set_preceding_text(context_);
    handler_->EvalCommand(&c);
    last_ = c.output();
    Lost();
  }
  // The session handler let the session go (more sessions than it keeps):
  // the next request opens another.
  void Lost() {
    if (last_.error_code() == Output::SESSION_FAILURE) {
      id_ = 0;
      typed_.clear();
      converting_ = false;
    }
  }

  static std::string Clean(absl::string_view s) {
    std::string out(s);
    for (char &c : out) {
      if (c == '\t' || c == '\n' || c == '\r') c = ' ';
    }
    return out;
  }

  mozc::SessionHandler *handler_;
  uint64_t id_ = 0;
  std::string context_;
  std::string typed_;  // the keys in the composition
  bool converting_ = false;
  bool committed_ = false;  // the last request committed
  Output last_;
  std::vector<int> candidate_ids_;
  std::vector<int> suggestion_ids_;
};

// The user dictionary (PROTOCOL.md USERDICT): ~/Library/NBIME/userdict.tsv,
// "reading <TAB> word <TAB> kind" (名詞, 人名 or 地名), shared by the
// engines, is written into this engine's Mozc user dictionary
// (user_dictionary.db in its profile) as one dictionary of its own; the
// others there are kept.  Returns the words taken, or -1.
constexpr absl::string_view kUserDictName = "NBInputMethod";

int ApplyUserDict(const std::string &tsv) {
  using mozc::user_dictionary::UserDictionary;
  mozc::UserDictionaryStorage storage;
  storage.Load().IgnoreError();  // none yet: empty
  auto &proto = storage.GetProto();
  uint64_t id = 0;
  for (int i = 0; i < proto.dictionaries_size(); ++i) {
    if (proto.dictionaries(i).name() == kUserDictName) {
      id = proto.dictionaries(i).id();
      proto.mutable_dictionaries()->DeleteSubrange(i, 1);
      break;
    }
  }
  UserDictionary *dict = proto.add_dictionaries();
  dict->set_id(id != 0 ? id : 0x4e42494d45ULL);  // "NBIME"
  dict->set_name(std::string(kUserDictName));
  int n = 0;
  std::ifstream in(tsv);
  std::string line;
  while (std::getline(in, line)) {
    if (!line.empty() && line.back() == '\r') line.pop_back();
    if (line.empty() || line[0] == '#') continue;
    std::vector<std::string> f = absl::StrSplit(line, '\t');
    if (f.size() < 2 || f[0].empty() || f[1].empty()) continue;
    UserDictionary::Entry *e = dict->add_entries();
    e->set_key(f[0]);
    e->set_value(f[1]);
    const std::string kind = f.size() > 2 ? f[2] : "";
    e->set_pos(kind == "人名"   ? UserDictionary::PERSONAL_NAME
               : kind == "地名" ? UserDictionary::PLACE_NAME
                                : UserDictionary::NOUN);
    ++n;
  }
  if (!storage.Lock()) return -1;
  const bool saved = storage.Save().ok();
  storage.UnLock();
  return saved ? n : -1;
}

std::string Clean(absl::string_view s) {
  std::string out(s);
  for (char &c : out) {
    if (c == '\t' || c == '\n' || c == '\r') c = ' ';
  }
  return out;
}

std::string Reply(const std::vector<std::string> &lines) {
  std::string reply = absl::StrCat("OK\t", lines.size(), "\n");
  for (const std::string &line : lines) absl::StrAppend(&reply, line, "\n");
  return reply;
}

std::string Handle(MozcEngine &engine, Live &live, const std::string &name,
                   const std::string &userdict, absl::string_view line) {
  std::vector<absl::string_view> f = absl::StrSplit(line, '\t');
  const absl::string_view cmd = f[0];
  auto field = [&](size_t i) -> absl::string_view {
    return i < f.size() ? f[i] : absl::string_view();
  };
  if (cmd == "PING") return absl::StrCat("OK\t", name, "\n");
  if (cmd == "USERDICT") {
    const int n = ApplyUserDict(userdict);
    if (n < 0) return "ERR\tcan't write the user dictionary\n";
    engine.Reload();
    return absl::StrCat("OK\t", n, "\n");
  }
  if (cmd == "FORGET") {
    engine.Forget();
    return "OK\n";
  }
  if (cmd == "STATUS") return "OK\tzenzai=none\n";
  if (cmd == "CONVERT" || cmd == "CANDIDATES") {
    // CONVERT/CANDIDATES <ctx> <kana> [<romaji>]
    std::vector<std::string> values =
        engine.Candidates(field(1), field(2), field(3));
    for (std::string &v : values) v = Clean(v);
    return Reply(values);
  }
  if (cmd == "SEGMENT") {
    // SEGMENT <ctx> <kana> <fixed> [<romaji>]
    std::vector<int> fixed;
    for (absl::string_view n :
         absl::StrSplit(field(3), ',', absl::SkipEmpty())) {
      int v = 0;
      if (absl::SimpleAtoi(n, &v) && v > 0) fixed.push_back(v);
    }
    return Reply(engine.Segment(field(1), field(2), fixed, field(4)));
  }
  // v4: the session of this connection (class Live).
  if (cmd == "TYPE") {
    // TYPE <ctx> <keys>: the suggestions while typing
    live.Sync(field(1), field(2));
    return Reply(live.Suggestions());
  }
  if (cmd == "SPACE") {
    // SPACE <ctx> <keys>
    live.Sync(field(1), field(2));
    return Reply(live.Convert());
  }
  if (cmd == "ENTER") {
    // ENTER <ctx> <keys>
    live.Sync(field(1), field(2));
    return Reply(live.Enter());
  }
  if (cmd == "COMMIT") {
    // COMMIT <ctx> <keys> <how> [<arg> [<value> ...]]
    live.Sync(field(1), field(2), /*keep=*/true);
    std::vector<absl::string_view> values;
    for (size_t i = 5; i < f.size(); ++i) values.push_back(f[i]);
    return Reply({Clean(live.Commit(field(3), field(4), values))});
  }
  if (cmd == "CANCEL") {
    live.Cancel();
    return "OK\t0\n";
  }
  if (cmd == "OPTIONS") {
    // OPTIONS <key>=<value> ...: the names of Mozc's settings applied
    std::vector<std::pair<std::string, std::string>> options;
    for (size_t i = 1; i < f.size(); ++i) {
      std::pair<std::string, std::string> kv =
          absl::StrSplit(f[i], absl::MaxSplits('=', 1));
      options.push_back(kv);
    }
    return Reply(engine.SetOptions(options));
  }
  return "ERR\tunknown command\n";
}

int Listen(const std::string &path) {
  const int fd = socket(AF_UNIX, SOCK_STREAM, 0);
  if (fd < 0) return -1;
  sockaddr_un addr = {};
  addr.sun_family = AF_UNIX;
  if (path.size() >= sizeof(addr.sun_path)) return -1;
  std::strcpy(addr.sun_path, path.c_str());
  unlink(path.c_str());
  if (bind(fd, reinterpret_cast<sockaddr *>(&addr), sizeof(addr)) < 0 ||
      listen(fd, 8) < 0) {
    close(fd);
    return -1;
  }
  chmod(path.c_str(), 0600);
  return fd;
}

// Reads what `client` sent and answers every whole line; false when the
// client went away.
bool Serve(MozcEngine &engine, Live &live, const std::string &name,
           const std::string &userdict, int client, std::string &buffer) {
  char chunk[4096];
  const ssize_t n = read(client, chunk, sizeof(chunk));
  if (n <= 0) return false;
  buffer.append(chunk, n);
  if (buffer.size() > (1 << 20)) return false;  // no newline in 1 MB
  size_t nl;
  while ((nl = buffer.find('\n')) != std::string::npos) {
    std::string line = buffer.substr(0, nl);
    buffer.erase(0, nl + 1);
    if (!line.empty() && line.back() == '\r') line.pop_back();
    const std::string reply = Handle(engine, live, name, userdict, line);
    if (send(client, reply.data(), reply.size(), MSG_NOSIGNAL) < 0) {
      return false;
    }
  }
  return true;
}

volatile std::sig_atomic_t stopping = 0;
void Stop(int) { stopping = 1; }

}  // namespace

int main(int argc, char **argv) {
  mozc::InitMozc(argv[0], &argc, &argv);
  std::signal(SIGPIPE, SIG_IGN);
  // SIGTERM (nbime-start.sh stop, at logout): the learning is saved first.
  // Without SA_RESTART: poll() returns.
  struct sigaction stop = {};
  stop.sa_handler = Stop;
  sigaction(SIGTERM, &stop, nullptr);
  sigaction(SIGINT, &stop, nullptr);
  const std::string name = absl::GetFlag(FLAGS_engine_name);

  std::string profile = absl::GetFlag(FLAGS_profile);
  if (profile.empty()) {
    const char *home = getenv("HOME");
    profile = absl::StrCat(home ? home : "/tmp", "/Library/NBIME/", name);
  }
  mkdir(mozc::FileUtil::Dirname(profile).c_str(), 0700);
  mkdir(profile.c_str(), 0700);
  mozc::SystemUtil::SetUserProfileDirectory(profile);

  std::string path = absl::GetFlag(FLAGS_socket);
  if (path.empty()) {
    const std::string dir = absl::StrCat("/tmp/nbime-", getuid());
    mkdir(dir.c_str(), 0700);
    chmod(dir.c_str(), 0700);
    path = absl::StrCat(dir, "/", name, ".sock");
  }

  auto engine = mozc::EngineFactory::Create();
  if (!engine.ok()) {
    fprintf(stderr, "nbime-%s: engine init failed\n", name.c_str());
    return 1;
  }
  MozcEngine mozc_engine(*std::move(engine));
  // The user dictionary as it is now (changed while the server was not
  // running).
  const std::string userdict =
      absl::StrCat(mozc::FileUtil::Dirname(profile), "/userdict.tsv");
  if (ApplyUserDict(userdict) > 0) mozc_engine.Reload();

  const int fd = Listen(path);
  if (fd < 0) {
    perror(path.c_str());
    return 1;
  }
  fprintf(stderr, "nbime-%s: listening on %s\n", name.c_str(), path.c_str());
  // Every app keeps its connection open: serve them all, one request at
  // a time (the engine is not shared between threads).
  std::vector<pollfd> fds = {{fd, POLLIN, 0}};
  std::map<int, std::string> buffers;
  std::map<int, std::unique_ptr<Live>> lives;
  bool unsaved = false;  // conversions since the learning was saved
  for (;;) {
    // Saved after a minute without requests, as mozc_server does.
    const int ready = poll(fds.data(), fds.size(), unsaved ? 60 * 1000 : -1);
    if (stopping) {
      mozc_engine.Sync();
      unlink(path.c_str());
      return 0;
    }
    if (ready < 0) continue;
    if (ready == 0) {
      mozc_engine.Sync();
      unsaved = false;
      continue;
    }
    std::vector<int> gone;
    for (size_t i = 1; i < fds.size(); ++i) {
      if (fds[i].revents == 0) continue;
      if ((fds[i].revents & POLLIN) == 0 ||
          !Serve(mozc_engine, *lives[fds[i].fd], name, userdict, fds[i].fd,
                 buffers[fds[i].fd])) {
        gone.push_back(fds[i].fd);
      }
      unsaved = true;
    }
    for (int g : gone) {
      close(g);
      buffers.erase(g);
      lives.erase(g);
      std::erase_if(fds, [g](const pollfd &p) { return p.fd == g; });
    }
    if (fds[0].revents & POLLIN) {
      const int client = accept(fd, nullptr, nullptr);
      if (client >= 0) {
        // A client that stops reading must not hang the server.
        struct timeval tv = {2, 0};
        setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
        fds.push_back({client, POLLIN, 0});
        lives[client] = std::make_unique<Live>(mozc_engine.handler());
      }
    }
  }
}
