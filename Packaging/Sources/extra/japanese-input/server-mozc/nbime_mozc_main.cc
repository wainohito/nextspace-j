// nbime-mozc: an NBInputMethod engine server (PROTOCOL.md) built on Mozc's
// session layer, in process (no mozc_server). The same source builds in
// google/mozc (nbime-mozc) and in Mozlumi (nbime-mozlumi).
//
// Each request replays the keys into a fresh session: the romaji as typed
// when the client gives it (NEXTSPACE-J protocol v3, so that Mozlumi's
// romaji typo fixes work), else the kana. The left context goes to the
// session as the preceding text.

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

 private:
  void Eval(Input::CommandType type) {
    Command c;
    c.mutable_input()->set_type(type);
    handler_.EvalCommand(&c);
  }

  mozc::SessionHandler handler_;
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

std::string Handle(MozcEngine &engine, const std::string &name,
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
bool Serve(MozcEngine &engine, const std::string &name,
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
    const std::string reply = Handle(engine, name, userdict, line);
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
          !Serve(mozc_engine, name, userdict, fds[i].fd, buffers[fds[i].fd])) {
        gone.push_back(fds[i].fd);
      }
      unsaved = true;
    }
    for (int g : gone) {
      close(g);
      buffers.erase(g);
      std::erase_if(fds, [g](const pollfd &p) { return p.fd == g; });
    }
    if (fds[0].revents & POLLIN) {
      const int client = accept(fd, nullptr, nullptr);
      if (client >= 0) {
        // A client that stops reading must not hang the server.
        struct timeval tv = {2, 0};
        setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
        fds.push_back({client, POLLIN, 0});
      }
    }
  }
}
