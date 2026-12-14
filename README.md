<div align="center">

# TGCrawl
### Project for Indexing of Telegram Channel Connections

![Play Store Screenshots](assets/bundle_android.jpg)

[![PlayStore](assets/PlayStoreButton.png)](https://play.google.com/store/apps/details?id=page.puzzak.tgcrawl)[![GitHub](assets/GHButton.png)](https://github.com/Puzzaks/tgcrawl/releases)

![Version](https://img.shields.io/badge/version-0.4.0-blue?style=flat-square)
![Dart](https://img.shields.io/badge/Dart-%5E3.0.0-0175C2?style=flat-square&logo=dart&logoColor=white)
![m3x](https://img.shields.io/badge/UI-m3x%20Material%203%20Expressive-6750A4?style=flat-square)
![Android SDK](https://img.shields.io/badge/compileSdk-36-3DDC84?style=flat-square&logo=android&logoColor=white)

</div>

---

### Features
 - **Material 3 Expressive UI (`m3x`)**: Built on the `m3x` ecosystem (`m3x_ui`, `m3x_dict`, `m3x_core`, `m3x_storage`, `m3x_gh`) across 13 modular screens with adaptive navigation, bento headers, theme controls, telemetry sparklines, and an integrated log viewer.
 - **3-Stage Concurrent Crawler & Queueing**: Analyze Telegram channels via TDLib in batches of up to 100 messages per call with a 4-worker metadata pool, 2-worker avatar queue, virtualized reorderable Indexing Queue, and `JSON` export.
 - **Subscribed Channels Discovery**: Browse your subscribed Telegram channels and queue them for one-tap indexing.
 - **Autonomous Background Indexing**: Android foreground service with auto-queueing of newly discovered channels, configurable allowed schedule windows, charging-only guard with auto-resume, wake lock management, clean swipe-away teardown, and live progress notifications.
 - **Relations Map (`m3x_graph`)**: GPU-accelerated ForceAtlas2 + Barnes-Hut ($O(N \log N)$) interactive graph visualization inside the 3-state **Framed Workspace & Live Inspector** with OSINT analytics—Louvain community detection, PageRank/metric sizing, 2-node shortest path, multi-node common neighbors, in-map search, and macro-zoom `drawRawPoints` batching.
 - **Local Hive Storage**: Fast, structured on-device storage migrated from `SharedPreferences` to Hive.
 - **Statistics & Telemetry**: Overall and per-channel metrics for messages, reposts, connections, and discovered channels.
 - **Multilinguality**: Community-translatable interface powered by `m3x_dict` and JSON language packs.
 - **[WiP] Crowdsourcing**: Planned anonymous sharing of indexed channel graphs with no ads for contributors.
 - **Security**: Local-only Telegram session handling via TDLib with zero credential collection.

### Architecture Overview
TGCrawl `0.4.0` (`0.4.0+26121406`) runs on Dart `^3.0.0` with a modernized Android build toolchain (Gradle `9.3.1`, AGP `9.1.0`, Kotlin `2.4.0`, `compileSdk 36`):
 - **UI & Localization**: `m3x` (`m3x_ui`, `m3x_dict`, `m3x_core`, `m3x_storage`, `m3x_gh`) driving 13 split screens (`AdaptiveNavScaffold`, `SliverPageScaffold`, `CardGroup`, `SettingsBentoHeader`, `ThemeModeSwitchCard`, `SyncStatusCard`, `TelemetrySparklineCard`, `LogViewerList`).
 - **Telegram Engine**: Native TDLib bindings via `tdlib 1.8.71+1` (`ffi` + native hook with 16 KB page-size alignment).
 - **Persistence & Background Work**: Local `hive` / `hive_flutter` boxes, `flutter_background_service` foreground worker with autonomous scheduling/charging guards and clean `stopWithTask` teardown, and `flutter_local_notifications`.
 - **Graph Visualization & OSINT Analytics**: Standalone `m3x_graph` ForceAtlas2 + Barnes-Hut GPU Canvas engine embedded inside the 3-state Framed Workspace & Live Inspector Relations Map.

### [WiP] Crowdsourcing
This app is made with crowdsourcing in mind. This means that after we finish our backend and iron it out, all users will be able not only to participate in indexing the full map of Telegram channels but also to view data collected by other users.

### Indexing
This app helps you analyze what connections channels have through a 3-stage concurrent crawling pipeline that continuously analyzes messages and resolves repost connections.
When you index a channel, the crawler fetches batches of up to 100 messages per TDLib call starting from the latest message and scans them for reposts from other channels. Whenever a repost is found, a 4-worker metadata pool resolves newly discovered channels (including Fragment/collectible usernames) while a 2-worker background queue fetches channel avatars—or increments the connection weight if the channel is already known.
You can manage pending targets in the virtualized, reorderable **Indexing Queue**, pick directly from your **Subscribed Channels Discovery** list, or enable **Autonomous Background Indexing** to automatically queue discovered channels under charging-only and configurable schedule-window guards. Users can export indexed channel data in `JSON` format.

### Relations map
After indexing, the app renders your channel network with the standalone `m3x_graph` ForceAtlas2 + Barnes-Hut GPU Canvas engine inside a 3-state **Framed Workspace & Live Inspector** layout. Wide-circle inward-collapse initialization, `ui.Picture` layer caching, and macro-zoom `drawRawPoints` batching keep large graphs smooth and responsive.
Built-in OSINT analytics let you uncover structure at a glance: automatic **Louvain community** coloring, **PageRank** / subscriber / authority / aggregator node sizing, **2-node shortest path** tracing, **multi-node common neighbors** comparison, in-map search with animated fly-to, and camera center-lock.

### Multilinguality
This app aims to be available in all possible languages. You can see the list of languages in [languages.json](assets/config/languages.json). We thank our contributors for their support. The only two languages maintained by the developers are English and Ukrainian; for all other languages, we ask our community for help. Please create a fork of the repo, add the translated language as JSON in the [config folder](assets/config/), and then create a pull request to finish this. You will be added to contributors automatically and the app displays thanks for our contributors.

### Community-orientation
This app is being developed by a single person with a backend and overall project idea coming from @hampta. We encourage anyone to open new issues and report bugs, crashes, translation errors, bad UX, and incorrect UI and submit any proposal you might have. We will read it and react to it, and this app won't be possible without the help from you, the community members. Thank you.

### Statistics
You can see stats for what you have indexed, like the total amount of messages, reposts, connections, and channels. These stats are available both overall per your work and per each channel.

### No ads for contributors
By enabling analysis sharing you automatically remove all ads from the app. For the project's sake, we want to encourage everyone to share indexed data to create a crowdsourced map of Telegram channels, but if you don't want to participate, it is your decision. But you may see ads appear in the app if you are viewing our data without contributing :)

### Security
We take security very seriously. There are no jokes, as this app requires your Telegram account to even function. While we can't guarantee that your account won't be banned for using this app, it is true that that did not happen to anyone yet.
Your Telegram session is always local, we are not receiving and the app is not sending any of your data anywhere, EXCEPT for what Telegram Library (TDLib) does. We are not responsible for TDLib's data handling, but the app itself does not send or save any of your login credentials, session keys, or any of your information.
Crowdsourcing is always anonymous: if you opt in to share analyzed data, the only info the app will send is the analysis results for the channels you have indexed and known channels that were discovered. No other data will be sent. PERIOD.

### Resources
 - [Full history](changelog.md)
 - [Future plans](ROADMAP.md)

---

### Credits
 - Project idea & backend concept by `@hampta`
 - Built with [Google Antigravity](https://antigravity.google/)
 - And to Armed forces of Ukraine for keeping me safe. [Stand with Ukraine](https://war.ukraine.ua/support-ukraine/)!
