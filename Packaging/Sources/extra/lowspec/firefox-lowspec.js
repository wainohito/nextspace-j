// NEXTSPACE-J: Firefox on a slow, low-memory machine (Atom, 1-3 GB RAM, no
// usable GPU).  Linked into /etc/firefox-esr by "nextspace-lowspec on".
// Defaults only: about:config can still change each one.

// --- processes and memory ---
pref("fission.autostart", false);              // no per-site processes
pref("fission.webContentIsolationStrategy", 0);
pref("dom.ipc.processCount", 2);
pref("dom.ipc.processCount.webIsolated", 1);
pref("dom.ipc.processPrelaunch.enabled", false);
pref("dom.ipc.keepProcessesAlive.web", 0);
pref("browser.tabs.unloadOnLowMemory", true);
pref("browser.low_commit_space_threshold_mb", 400);
pref("browser.sessionhistory.max_total_viewers", 0);
pref("browser.sessionstore.interval", 60000);
pref("browser.sessionstore.max_tabs_undo", 5);
pref("network.http.speculative-parallel-limit", 0);
pref("network.prefetch-next", false);
pref("network.dns.disablePrefetch", true);
pref("network.predictor.enabled", false);
pref("browser.places.speculativeConnect.enabled", false);
pref("browser.urlbar.speculativeConnect.enabled", false);

// --- drawing: software WebRender, fewer frames, no animation ---
pref("gfx.webrender.software", true);
pref("gfx.canvas.accelerated", false);
pref("layout.frame_rate", 30);
pref("general.smoothScroll", false);
pref("ui.prefersReducedMotion", 1);
pref("toolkit.cosmeticAnimations.enabled", false);
pref("browser.tabs.animate", false);
pref("image.mem.decode_bytes_at_a_time", 65536);
pref("layout.css.backdrop-filter.enabled", false);
pref("accessibility.force_disabled", 1);

// --- video: H.264 (cheapest to decode on the CPU) instead of VP9/AV1 ---
pref("media.av1.enabled", false);
pref("media.mediasource.vp9.enabled", false);
pref("media.mediasource.webm.enabled", false);
pref("media.autoplay.default", 5);
pref("media.autoplay.blocking_policy", 2);

// --- disk: old disks are slow, keep the cache in RAM ---
pref("browser.cache.disk.enable", false);
pref("browser.cache.memory.enable", true);
pref("browser.cache.memory.capacity", 65536);
pref("browser.cache.offline.enable", false);

// --- network: QUIC/HTTP3 runs in user space and costs more CPU than TCP ---
pref("network.http.http3.enable", false);
