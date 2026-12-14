# Project Roadmap
  - [ ] Planned/ indev change
  - [x] Implemented change
  - `~version` Upstream version of this change
  - `version` Downstream version of this change

---
## Phase 1 `Alpha Foundation` 3/3
 - [x] **Core TDLib Channel Indexing** `0.0.3`
    - Analyze recent channel messages, resolve repost connections, and cache discovered channel metadata and icons
 - [x] **Basic Relations Map & Statistics** `0.0.3`
    - Render indexed channel graphs and display overall and per-channel indexing statistics
 - [x] **JSON Dataset Export** `0.0.3`
    - Export indexed channels and connection lists in `JSON` format

---
## Phase 2 `m3x Overhaul & Background Indexing` 6/6
 - [x] **`m3x` Ecosystem Adoption & Toolchain Upgrade** `0.1.0`
    - Adopted `m3x_ui`, `m3x_dict`, `m3x_core`, `m3x_storage`, and `m3x_gh` from `pub.dev`, and upgraded to Dart `^3.0.0`, Gradle `8.14`, AGP `8.11.1`, Kotlin `2.2.20`, and `compileSdk 36`
 - [x] **Material 3 Expressive 13-Screen Migration** `0.1.0`
    - Rebuilt all 13 split screens using `AdaptiveNavScaffold`, `SliverPageScaffold`, `CardGroup`, `SettingsBentoHeader`, `ThemeModeSwitchCard`, `SyncStatusCard`, `TelemetrySparklineCard`, and `LogViewerList`
 - [x] **Relations Map Framed Workspace & Live Inspector** `0.1.0`
    - Upgraded the graph canvas to the 3-state Framed Workspace & Live Inspector pattern for responsive exploration
 - [x] **Subscribed Channels Discovery & Indexing Queue** `0.1.0`
    - Added one-tap indexing of subscribed Telegram channels and a sequential channel indexing queue
 - [x] **Hive Storage Migration & Background Foreground Service** `0.1.0`
    - Migrated persistence from `SharedPreferences` to Hive and added an Android foreground background indexing service with progress and completion notifications
 - [x] **TDLib & Stability Fixes** `0.1.0`
    - Switched to bundled `libtdjson.so` (removing ~93 MB of unused `libtdjsonandroid.so` binaries), added permanent AGP 8 `tdlib` namespace handling, and fixed empty `FileImage` path and `RenderAnimatedSize` `Duration.zero` crashes

---
## Phase 3 `Crowdsourcing & Platform Polish` 3/6
 - [ ] **Crowdsource Backend API**
    - Build and integrate the anonymous crowdsourcing API so opted-in users can upload channel analysis results and browse the shared community channel map
 - [x] **TDLib `@extra` Request Router** `0.3.0`
    - Implemented a deterministic `@extra`-keyed request/response router for TDLib calls and a 3-stage concurrent crawler pipeline to replace ad-hoc stream matching and improve indexing reliability
 - [ ] **Android 16 Native `ProgressStyle` Notifications**
    - Adopt Android 16's native `ProgressStyle` live-update notifications for rich, segmented background indexing progress in the status bar and lock screen
 - [x] **Advanced Relations Graph Filtering & OSINT Analytics** `0.3.0`
    - Upgraded to the standalone `m3x_graph` ForceAtlas2 + Barnes-Hut GPU Canvas engine with Louvain community auto-coloring, PageRank/Subscriber/Authority/Aggregator sizing, in-map search with animated fly-to, 2-node shortest-path lookup, multi-node common neighbors comparison, and camera center-lock
 - [x] **Autonomous Scheduled Background Indexing** `0.3.0`
    - Added auto-queueing of newly discovered channels (`maxAutoQueueSize: 500`), configurable schedule windows (`HH:MM–HH:MM` with overnight wrap-around), charging-only guard with auto-resume, native Android `PARTIAL_WAKE_LOCK` and Battery Optimization exemption prompt, Android 15+ 6-hour FGS limit protection, lifecycle `saveAll()` flushes, and transient network backoff
 - [ ] **Community Localization Expansion**
    - Expand community-maintained JSON language packs and surface contributor credits directly inside the app
