## Update 0.4.0 [26121406] (Dec 14, 2026)
#### Changes
- Added **Wide-Circle Inward-Collapse** graph initialization in `m3x_graph` for faster, cleaner cluster formation
- Added **Macro-Zoom GPU Batching** (`drawRawPoints`) and smoother continuous live ForceAtlas2 motion in the Relations Map
- Added login back-navigation with a `Change phone number` action and system back gesture support on code and 2FA screens
- Added on-demand **Queue discovered channels now** action alongside improved auto-index discovery
- Upgraded Indexing Queue to a virtualized `SliverReorderableList` and Indexed Channels to `SliverList.builder` for smooth 500+ item scrolling
- Added 1-second rolling-window smoothed throughput and a collision-free sparkline card on the Dashboard

#### Fixes
- Fixed auto-index discovery to properly pick up already-known and re-indexed channels as well as Fragment/collectible usernames
- Fixed background service teardown on swipe-away (`stopWithTask="true"` + `td_api.Close()`), eliminating frozen notifications and relaunch locks

#### Miscellaneous
- Upgraded native TDLib bindings to `tdlib 1.8.71+1` (native hook / 16 KB page-size alignment) and `shared_preferences` to `2.5.6` (security fix)
- Upgraded Android build toolchain to Gradle `9.3.1`, AGP `9.1.0`, and Kotlin `2.4.0`

## Update 0.3.0 [26121401] (Dec 14, 2026)
#### Changes
- Added **Autonomous Background Indexing**: automatic queueing of newly discovered channels (`maxAutoQueueSize: 500`), configurable allowed schedule window (`HH:MM–HH:MM` with overnight wrap-around), charging-only guard with auto-resume, native Android `PARTIAL_WAKE_LOCK` + Battery Optimization exemption prompt, Android 15+ 6-hour foreground service limit protection, lifecycle `saveAll()` flushes, and transient network backoff
- Upgraded Relations Map to standalone `m3x_graph` ForceAtlas2 + Barnes-Hut ($O(N \log N)$) GPU Canvas engine with `ui.Picture` 120 FPS static layer caching, Louvain community auto-coloring, PageRank/Subscriber/Authority/Aggregator sizing, persisted Icon Scale & Forces sliders, In-Map Search with animated fly-to, 2-Node Shortest Path, Multi-Node Common Neighbors comparison, and Camera Center-Lock
- Rebuilt crawler into a 3-stage concurrent pipeline with 100-message batches, 4-worker metadata pool, 2-worker background avatar queue, adaptive FloodWait backoff, `400: Chat not found` auto-recovery, persisted reorderable Indexing Queue, and virtualized `IndexPage` for 1,000+ reposts

## Update 0.1.0 [26120201] (Dec 2, 2026)
#### Changes
- Adopted the `m3x` ecosystem from `pub.dev` (`m3x_ui`, `m3x_dict`, `m3x_core`, `m3x_storage`, `m3x_gh`)
- Migrated all 13 split screens to Material 3 Expressive (`AdaptiveNavScaffold`, `SliverPageScaffold`, `CardGroup`, `SettingsBentoHeader`, `ThemeModeSwitchCard`, `SyncStatusCard`, `TelemetrySparklineCard`, `LogViewerList`)
- Upgraded Relations Map to the 3-state **Framed Workspace & Live Inspector** pattern
- Added **Subscribed Channels Discovery** for one-tap indexing of subscribed Telegram channels
- Added channel indexing queue for sequential multi-channel analysis
- Migrated local storage from `SharedPreferences` to Hive
- Added Android foreground background indexing service with live progress and completion notifications

#### Fixes
- Fixed TDLib `td_create_client_id` symbol lookup by switching to bundled `libtdjson.so` and removing ~93 MB of unused `libtdjsonandroid.so` binaries
- Fixed empty `FileImage` path crash when rendering channels without cached avatars
- Fixed `RenderAnimatedSize` `Duration.zero` layout crash
- Added permanent AGP 8 `tdlib` namespace handling

#### Miscellaneous
- Upgraded toolchain to Dart `^3.0.0`, Gradle `8.14`, AGP `8.11.1`, Kotlin `2.2.20`, and `compileSdk 36`

## Update 0.0.3 [3] (Alpha - 2)
#### Export
- You can now save indexed channels in `JSON` format
#### Fixes
 - Fixed app being unresponsive if the @username is not set

---
> Template for later updates
```Markdown
## Update 1.0.0 `TAG`
#### Changes
#### Fixes
#### Known Issues
#### Miscellaneous
```
