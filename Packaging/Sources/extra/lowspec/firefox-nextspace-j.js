// NEXTSPACE-J: Firefox defaults for every machine (nextspace-j-ja).
// Defaults only: about:config can still change each one (but the two locked
// ones at the end).  The settings for slow machines are in
// nextspace-j-lowspec.js (nextspace-lowspec on).

// --- background work nobody sees ---
pref("toolkit.telemetry.enabled", false);
pref("toolkit.telemetry.unified", false);
pref("toolkit.telemetry.archive.enabled", false);
pref("datareporting.policy.dataSubmissionEnabled", false);
pref("app.shield.optoutstudies.enabled", false);
pref("app.normandy.enabled", false);
pref("browser.ping-centre.telemetry", false);
pref("browser.discovery.enabled", false);
pref("extensions.pocket.enabled", false);
pref("browser.newtabpage.activity-stream.feeds.telemetry", false);
pref("browser.newtabpage.activity-stream.telemetry", false);
pref("browser.newtabpage.activity-stream.feeds.topsites", false);
pref("browser.newtabpage.activity-stream.feeds.section.topstories", false);
pref("browser.newtabpage.activity-stream.feeds.snippets", false);
pref("browser.newtabpage.activity-stream.showSponsored", false);
pref("browser.newtabpage.activity-stream.showSponsoredTopSites", false);
pref("browser.newtabpage.activity-stream.feeds.weatherfeed", false);
pref("browser.newtabpage.activity-stream.showWeather", false);
pref("browser.newtab.preload", false);
pref("browser.startup.homepage_override.mstone", "ignore");
pref("startup.homepage_welcome_url", "");
pref("startup.homepage_welcome_url.additional", "");
pref("browser.aboutwelcome.enabled", false);
pref("browser.urlbar.quicksuggest.enabled", false);
pref("browser.urlbar.suggest.quicksuggest.sponsored", false);
pref("browser.urlbar.suggest.trending", false);
pref("browser.ml.enable", false);
pref("browser.ml.chat.enabled", false);
pref("browser.translations.enable", false);
pref("extensions.htmlaboutaddons.recommendations.enabled", false);
pref("extensions.getAddons.showPane", false);
pref("browser.contentanalysis.enabled", false);
pref("browser.safebrowsing.downloads.remote.enabled", false);
pref("dom.security.unexpected_system_load_telemetry_enabled", false);
pref("network.connectivity-service.enabled", false);
pref("browser.region.update.enabled", false);

// --- add-ons installed with apt (webext-ublock-origin-firefox in
//     /usr/share/mozilla/extensions) are ignored unless the system scope is
//     on; locked: Firefox writes enabledScopes=5 into prefs.js on its first
//     start ---
pref("extensions.enabledScopes", 15, locked);
pref("extensions.autoDisableScopes", 0, locked);
