import 'dart:convert';
import 'dart:io';
import 'dart:async';
import 'dart:math' as math;
import 'package:hive_flutter/hive_flutter.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:graphview/GraphView.dart';
import 'package:m3x/m3x.dart';
import 'package:m3x_graph/m3x_graph.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tdlib/td_client.dart';
import 'package:tdlib/td_api.dart' as td_api;
import 'package:tgcrawl/services/background_crawl_service.dart';
import 'package:tgcrawl/services/crawler_notification_service.dart';
import 'package:tgcrawl/services/device_power_service.dart';
import 'package:tgcrawl/services/export_service.dart';

typedef AppEngine = tgProvider;

// ignore: camel_case_types
class tgProvider with ChangeNotifier {
  late Dictionary dictionary;
  bool _dictionaryReady = false;
  bool _initialized = false;
  bool _keepAliveActive = false;
  bool _notificationPermissionRequested = false;

  late final AnalyticsService analytics = AnalyticsService(notifyEngine: refresh);
  final CrawlerNotificationService notifications = CrawlerNotificationService();
  final ExportService exportService = ExportService();
  final BackgroundCrawlService backgroundService = BackgroundCrawlService();
  final DevicePowerService powerService = DevicePowerService();

  // Persisted autonomous background-indexing settings
  bool autoIndexDiscovered = false;
  bool backgroundOnlyWhileCharging = false;
  bool backgroundScheduleEnabled = false;
  int backgroundScheduleStartMinutes = 0; // 00:00
  int backgroundScheduleEndMinutes = 480; // 08:00

  // Live background policy state
  String? indexingPauseReason;
  bool isAppInBackground = false;
  bool _graphDirtyInBackground = false;
  bool lastKnownCharging = true;
  DateTime? _fgsStartedAt;
  bool _wakeLockHeld = false;
  static const int maxAutoQueueSize = 500;

  // Theme state persisted in M3xStorage
  ThemeMode themeMode = ThemeMode.system;
  bool useDynamicColor = true;
  Color seedColor = const Color(0xFF0088CC);

  // Telemetry history (capped at 30 points)
  final List<double> indexingSpeedHistory = <double>[];

  // Subscribed channels discovery
  List<Map<String, dynamic>> subscribedChannels = [];
  bool loadingSubscribed = false;

  TextEditingController languageSelector = TextEditingController();
  TextEditingController number = TextEditingController();
  TextEditingController code = TextEditingController();
  TextEditingController password = TextEditingController();
  TextEditingController channelSearch = TextEditingController();
  TextEditingController channelFilter = TextEditingController();
  bool isLoggedIn = false;
  bool isWaitingPassword = false;
  bool isWaitingCode = false;
  bool isWaitingNumber = false;
  bool isNumberCorrect = false;
  List updates = [];
  int _clientId = 0;
  Map lastUpdate = {};
  String status = "Loading TDLib";
  int authAt = 0;
  bool doReadUpdates = true;
  final StreamController<Map<String, dynamic>> _tdEventBus =
      StreamController<Map<String, dynamic>>.broadcast();
  bool _tdPumpRunning = false;
  bool _tdlibParamsSent = false;
  bool _postLoginStarted = false;
  bool _disposed = false;
  bool _saveInProgress = false;
  int _nextExtraId = 1;
  SharedPreferences? _prefs;
  Timer? _autoSaveTimer;
  Timer? _graphRebuildDebounce;
  Timer? _pendingNotifyTimer;
  Timer? _queueSaveDebounce;
  DateTime _lastThrottledNotify = DateTime.fromMillisecondsSinceEpoch(0);
  bool isFirstBoot = true;
  List languages = [];
  bool systemLanguage = true;
  String _fallbackLocale = "en";
  bool langReady = false;

  String get locale => _dictionaryReady ? dictionary.locale : _fallbackLocale;
  set locale(String value) {
    _fallbackLocale = value;
    if (_dictionaryReady) {
      unawaited(dictionary.setLanguage(value));
      systemLanguage = false;
    }
    notifyListeners();
  }
  double loginState = 0.0;
  List introSequence = [];
  List introPair = [];
  int introPosition = 0;
  bool switchIntro = false;
  bool isOffline = false;
  bool crowdsource = false;
  String loginInfo = "";
  int userID = 0;
  String userPic = "";
  Map userData = {};
  bool channelNotFound = false;
  bool searchingChannels = false;
  bool loadingSearch = false;


  bool isIndexing = false;
  String? activeIndexingChannelId;
  Map<dynamic, dynamic>? get activeIndexingChannel =>
      activeIndexingChannelId != null && addedIndexes[activeIndexingChannelId] is Map
          ? addedIndexes[activeIndexingChannelId] as Map<dynamic, dynamic>
          : null;
  bool isChannelActivelyIndexing(dynamic id) =>
      isIndexing &&
      activeIndexingChannelId != null &&
      activeIndexingChannelId == id?.toString();
  Map candidateChannel = {};
  Map currentChannel = {};
  Map addedIndexes = {};
  List<Map> channelQueue = [];
  List displayIndexes = [];
  Map indexedChannels = {};
  List unresolvedRelations = [];
  final Set<String> _inFlightRelations = <String>{};
  final Set<String> _failedRelations = <String>{};
  final Map<String, int> _relationRetryCounts = <String, int>{};
  final List<({String channelId, int fileId})> _avatarDownloadQueue =
      <({String channelId, int fileId})>[];
  final Set<String> _queuedOrInFlightAvatars = <String>{};
  int _inFlightAvatarDownloads = 0;
  int _lastNotifiedPct = -1;
  DateTime _lastNotifiedAt = DateTime.fromMillisecondsSinceEpoch(0);
  int get pendingRelationsCount => unresolvedRelations.length + _inFlightRelations.length;
  int get pendingAvatarsCount => _avatarDownloadQueue.length;
  Map knownChannels = {};
  int maxFailsBeforeRetry = 10;
  String indexingStatus = "ready_to_index";
  int autoSaveSeconds = 30;
  int messageBatchSize = 50; //per TDLib limits it should be in the range of [1-100]
  int _batchDelayMs = 120;
  DateTime nextAutoSave = DateTime.now();
  bool isAutoSaving = false;
  bool confirmDelete = false;
  bool loadingChannelData = false;
  Map authors = {};

  int totalIndexed = 0;
  int totalReposts = 0;
  int totalRelations = 0;

  Graph graph = Graph();
  GraphData graphModel = const GraphData(nodes: [], edges: []);
  int graphVersion = 0;
  int graphMaxIterations = 300;

  Map graphData = {
    'vertexes': [],
    'edges': [],
  };
  List graphConnections = [];
  Map graphPairs = {};
  List graphDone = [];
  List graphTotal = [];
  bool graphConstructed = false;

  Map displayChannel = {};

  bool isFileSaved = false;
  bool isFileRequested = false;

  Color appBGColor = Colors.transparent;

  Map numberValidation = {"valid": false, "info": "enter_number_empty", "error": ""};
  Map codeValidation = {"valid": false, "info": "enter_code_empty", "error": ""};

  @override
  void dispose() {
    _disposed = true;
    _tdPumpRunning = false;
    _autoSaveTimer?.cancel();
    _graphRebuildDebounce?.cancel();
    _pendingNotifyTimer?.cancel();
    _queueSaveDebounce?.cancel();
    if (_wakeLockHeld) {
      _wakeLockHeld = false;
      unawaited(powerService.releaseWakeLock());
    }
    _keepAliveActive = false;
    _fgsStartedAt = null;
    unawaited(backgroundService.stopKeepAlive().catchError((_) {}));
    unawaited(notifications.cancelProgress().catchError((_) {}));
    if (_clientId > 0) {
      try {
        tdSend(_clientId, const td_api.Close());
      } catch (_) {}
    }
    _tdEventBus.close();
    super.dispose();
  }
  Future<void> setThemeMode(ThemeMode mode) async {
    themeMode = mode;
    if (M3xStorage.instance.isInitialized) {
      await M3xStorage.instance.setString('themeMode', mode.name);
    }
    analytics.log('Theme', 'Info', 'ThemeMode set to ${mode.name}');
    notifyListeners();
  }

  Future<void> setUseDynamicColor(bool value) async {
    useDynamicColor = value;
    if (M3xStorage.instance.isInitialized) {
      await M3xStorage.instance.setBool('useDynamicColor', value);
    }
    analytics.log('Theme', 'Info', 'Dynamic color ${value ? "enabled" : "disabled"}');
    notifyListeners();
  }

  Future<void> setSeedColor(Color color) async {
    seedColor = color;
    if (M3xStorage.instance.isInitialized) {
      await M3xStorage.instance.setInt('seedColor', color.toARGB32());
    }
    analytics.log('Theme', 'Info', 'Seed color updated');
    notifyListeners();
  }

  void setGraphMaxIterations(int value) {
    final int clamped = value.clamp(0, 1000);
    if (graphMaxIterations == clamped) return;
    graphMaxIterations = clamped;
    if (M3xStorage.instance.isInitialized) {
      unawaited(M3xStorage.instance.setInt('graph_max_iterations', clamped));
    }
    notifyListeners();
  }

  Future<void> setAutoIndexDiscovered(bool v) async {
    if (autoIndexDiscovered == v) return;
    autoIndexDiscovered = v;
    if (M3xStorage.instance.isInitialized) {
      await M3xStorage.instance.setBool('auto_index_discovered', v);
    }
    analytics.log('AutoIndex', 'Info', 'Auto-index discovered channels ${v ? "enabled" : "disabled"}');
    notifyListeners();
  }

  Future<void> setBackgroundOnlyWhileCharging(bool v) async {
    if (backgroundOnlyWhileCharging == v) return;
    backgroundOnlyWhileCharging = v;
    if (M3xStorage.instance.isInitialized) {
      await M3xStorage.instance.setBool('bg_only_charging', v);
    }
    analytics.log('Power', 'Info', 'Charging-only background guard ${v ? "enabled" : "disabled"}');
    notifyListeners();
  }

  Future<void> setBackgroundScheduleEnabled(bool v) async {
    if (backgroundScheduleEnabled == v) return;
    backgroundScheduleEnabled = v;
    if (M3xStorage.instance.isInitialized) {
      await M3xStorage.instance.setBool('bg_schedule_enabled', v);
    }
    analytics.log('Schedule', 'Info', 'Background schedule ${v ? "enabled" : "disabled"}');
    notifyListeners();
  }

  Future<void> setBackgroundScheduleStartMinutes(int m) async {
    final int normalized = ((m % 1440) + 1440) % 1440;
    if (backgroundScheduleStartMinutes == normalized) return;
    backgroundScheduleStartMinutes = normalized;
    if (M3xStorage.instance.isInitialized) {
      await M3xStorage.instance.setInt('bg_schedule_start_min', normalized);
    }
    notifyListeners();
  }

  Future<void> setBackgroundScheduleEndMinutes(int m) async {
    final int normalized = ((m % 1440) + 1440) % 1440;
    if (backgroundScheduleEndMinutes == normalized) return;
    backgroundScheduleEndMinutes = normalized;
    if (M3xStorage.instance.isInitialized) {
      await M3xStorage.instance.setInt('bg_schedule_end_min', normalized);
    }
    notifyListeners();
  }

  void setAppInBackground(bool inBackground) {
    if (isAppInBackground == inBackground) return;
    isAppInBackground = inBackground;
    if (inBackground) {
      unawaited(saveAll());
    } else if (_graphDirtyInBackground) {
      _graphDirtyInBackground = false;
      createGraph();
    }
  }

  /// Called when the Android Activity is detached / swiped out of Recents so
  /// no zombie foreground notification or TDLib database lock is left behind.
  void handleAppDetached() {
    isAppInBackground = true;
    isIndexing = false;
    _keepAliveActive = false;
    _fgsStartedAt = null;
    unawaited(_releaseWakeLockIfHeld().catchError((_) {}));
    unawaited(backgroundService.stopKeepAlive().catchError((_) {}));
    unawaited(notifications.cancelProgress().catchError((_) {}));
    unawaited(saveAll().catchError((_) {}));
  }

  /// Extracts a channel's public handle from TDLib's `usernames` object,
  /// falling back to `active_usernames[0]` for Fragment/collectible usernames.
  static String? _extractUsername(dynamic usernames) {
    if (usernames is! Map) return null;
    final dynamic editable = usernames["editable_username"];
    if (editable is String && editable.isNotEmpty) return editable;
    final dynamic active = usernames["active_usernames"];
    if (active is List && active.isNotEmpty) {
      final dynamic first = active.first;
      if (first is String && first.isNotEmpty) return first;
    }
    return null;
  }

  /// Auto-queues a discovered public channel when [autoIndexDiscovered] is ON.
  /// Works both for newly resolved relations and already-known relations seen
  /// while indexing. Returns true if the channel was added.
  bool _tryAutoQueueDiscoveredChannel(
    String key,
    Map<dynamic, dynamic> resolved, {
    bool? isChannelHint,
  }) {
    if (!autoIndexDiscovered) return false;
    if (channelQueue.length >= maxAutoQueueSize) return false;
    if (addedIndexes.containsKey(key) ||
        activeIndexingChannelId == key ||
        queuePosition(key) >= 0) {
      return false;
    }
    if (resolved["id"] == null) return false;
    final String? username = resolved["username"]?.toString();
    if (username == null || username.isEmpty || username == 'deleted') {
      return false;
    }
    final bool isChannel = isChannelHint ?? (resolved["is_channel"] != false);
    if (!isChannel) return false;

    final String title = resolved["title"]?.toString() ?? key;
    final Map<String, dynamic> stub = <String, dynamic>{
      "id": resolved["id"],
      "title": title,
      "username": username,
      "picfile": resolved["picfile"] ?? "NOPIC",
      if (resolved["supergroupid"] != null)
        "supergroupid": resolved["supergroupid"],
      if (resolved["subs"] != null) "subs": resolved["subs"],
    };
    addedIndexes[key] = stub;
    filterIndexedChannels();
    enqueueChannel(stub);
    analytics.log(
      'AutoIndex',
      'Info',
      'Auto-queued $title (${channelQueue.length}/$maxAutoQueueSize)',
    );
    return true;
  }

  /// Enqueues already-discovered unindexed public channels from [knownChannels]
  /// (sorted by subscriber count descending) up to [maxAutoQueueSize].
  int enqueueExistingDiscoveredChannels() {
    final int remainingSlots = maxAutoQueueSize - channelQueue.length;
    if (remainingSlots <= 0) return 0;

    final List<MapEntry<String, Map<dynamic, dynamic>>> candidates =
        <MapEntry<String, Map<dynamic, dynamic>>>[];
    knownChannels.forEach((dynamic k, dynamic v) {
      final String key = k.toString();
      if (v is! Map) return;
      if (v["id"] == null) return;
      if (addedIndexes.containsKey(key) ||
          activeIndexingChannelId == key ||
          queuePosition(key) >= 0) {
        return;
      }
      final String? username = v["username"]?.toString();
      if (username == null || username.isEmpty || username == 'deleted') {
        return;
      }
      if (v["is_channel"] == false) return;
      candidates.add(MapEntry<String, Map<dynamic, dynamic>>(key, v));
    });

    candidates.sort((a, b) {
      final int subsA = int.tryParse(a.value["subs"]?.toString() ?? '') ?? 0;
      final int subsB = int.tryParse(b.value["subs"]?.toString() ?? '') ?? 0;
      return subsB.compareTo(subsA);
    });

    int queued = 0;
    for (final MapEntry<String, Map<dynamic, dynamic>> entry in candidates) {
      if (channelQueue.length >= maxAutoQueueSize) break;
      final String key = entry.key;
      final Map<dynamic, dynamic> resolved = entry.value;
      final String title = resolved["title"]?.toString() ?? key;
      final Map<String, dynamic> stub = <String, dynamic>{
        "id": resolved["id"],
        "title": title,
        "username": resolved["username"].toString(),
        "picfile": resolved["picfile"] ?? "NOPIC",
        if (resolved["supergroupid"] != null)
          "supergroupid": resolved["supergroupid"],
        if (resolved["subs"] != null) "subs": resolved["subs"],
      };
      addedIndexes[key] = stub;
      enqueueChannel(stub);
      queued++;
    }
    if (queued > 0) {
      filterIndexedChannels();
      _scheduleQueueSave();
      analytics.log(
        'AutoIndex',
        'Info',
        'Queued $queued existing discovered channels (${channelQueue.length}/$maxAutoQueueSize)',
      );
      notifyListeners();
    }
    return queued;
  }

  Future<void> _acquireWakeLockIfNeeded() async {
    if (!_wakeLockHeld) {
      _wakeLockHeld = true;
      await powerService.acquireWakeLock();
    }
  }

  Future<void> _releaseWakeLockIfHeld() async {
    if (_wakeLockHeld) {
      _wakeLockHeld = false;
      await powerService.releaseWakeLock();
    }
  }

  Map? _popNextUndoneQueuedChannel() {
    bool poppedAny = false;
    while (channelQueue.isNotEmpty) {
      final Map candidate = channelQueue.removeAt(0);
      poppedAny = true;
      final dynamic rawId = candidate['id'];
      if (rawId == null) continue;
      final String key = rawId.toString();
      final Map<dynamic, dynamic>? stored =
          addedIndexes[key] is Map ? addedIndexes[key] as Map : null;
      final bool isDone =
          candidate['isDone'] == true || stored?['isDone'] == true;
      if (isDone) continue;
      _scheduleQueueSave();
      return stored ?? candidate;
    }
    if (poppedAny) {
      _scheduleQueueSave();
    }
    return null;
  }

  void _loadPersistedTheme() {
    final String? savedMode = M3xStorage.instance.getString('themeMode');
    if (savedMode != null) {
      for (final ThemeMode m in ThemeMode.values) {
        if (m.name == savedMode) {
          themeMode = m;
          break;
        }
      }
    }
    useDynamicColor = M3xStorage.instance.getBool('useDynamicColor', defaultValue: true) ?? true;
    final int? savedSeed = M3xStorage.instance.getInt('seedColor');
    if (savedSeed != null) {
      seedColor = Color(savedSeed);
    }
  }

  Future<void> _loadBundledConfigAssets() async {
    try {
      final String introRaw = await rootBundle.loadString('assets/config/intro.json');
      final dynamic decodedIntro = jsonDecode(introRaw);
      if (decodedIntro is List && decodedIntro.isNotEmpty) {
        introSequence = decodedIntro;
        introPair.clear();
        introPair.add(introSequence[introPosition]);
        if (introPosition + 1 < introSequence.length) {
          introPair.add(introSequence[introPosition + 1]);
        }
      }
    } catch (_) {}

    try {
      final String authorsRaw = await rootBundle.loadString('assets/config/authors.json');
      final dynamic decodedAuthors = jsonDecode(authorsRaw);
      if (decodedAuthors is Map) {
        authors = decodedAuthors;
      }
    } catch (_) {}
  }

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;

    status = "Initializing M3x...";
    notifyListeners();

    await M3x.init(changelogPath: 'changelog.md', enableMesh: false);
    await M3xStorage.instance.init();
    _loadPersistedTheme();
    graphMaxIterations =
        (M3xStorage.instance.getInt('graph_max_iterations') ?? 300)
            .clamp(0, 1000);
    autoIndexDiscovered =
        M3xStorage.instance.getBool('auto_index_discovered', defaultValue: false) ?? false;
    backgroundOnlyWhileCharging =
        M3xStorage.instance.getBool('bg_only_charging', defaultValue: false) ?? false;
    backgroundScheduleEnabled =
        M3xStorage.instance.getBool('bg_schedule_enabled', defaultValue: false) ?? false;
    backgroundScheduleStartMinutes =
        (((M3xStorage.instance.getInt('bg_schedule_start_min') ?? 0) % 1440) + 1440) % 1440;
    backgroundScheduleEndMinutes =
        (((M3xStorage.instance.getInt('bg_schedule_end_min') ?? 480) % 1440) + 1440) % 1440;

    final SharedPreferences prefs = await SharedPreferences.getInstance();

    // Migrate legacy SharedPreferences language preference into M3xStorage
    // ONLY when systemLanguage was explicitly false and locale is non-empty
    // so m3x_dict.isSystemLanguage remains accurate.
    final bool legacySystemLanguage = prefs.getBool('systemLanguage') ?? true;
    final String? legacyLocale = prefs.getString('language');
    final DictionaryStorage dictStorage = M3xStorage.instance.asDictionaryStorage();
    if (!dictStorage.containsKey('language') &&
        !legacySystemLanguage &&
        legacyLocale != null &&
        legacyLocale.isNotEmpty) {
      await dictStorage.put('language', legacyLocale);
    }

    status = "Loading dictionaries...";
    notifyListeners();

    dictionary = Dictionary(
      url: 'https://raw.githubusercontent.com/Puzzaks/TGCrawl/master',
      path: 'assets/config',
      storage: dictStorage,
      onRemoteUpdated: () {
        languages = dictionary.languages;
        refresh();
      },
    );
    await dictionary.setup();
    _dictionaryReady = true;
    languages = dictionary.languages;
    systemLanguage = dictionary.isSystemLanguage;
    _fallbackLocale = dictionary.locale;

    await _loadBundledConfigAssets();
    await notifications.init();
    await backgroundService.init();

    status = "Dictionary loaded!";
    langReady = true;
    isFirstBoot = prefs.getBool('first') ?? true;

    analytics.log('Engine', 'Info', 'Engine initialized (M3x ${M3x.versionDisplay})');
    notifyListeners();

    if (!isFirstBoot) {
      await readIndexedChannels();
      createGraph();
      crowdsource = prefs.getBool('crowdsource') ?? false;
      autoSaveSeconds = prefs.getInt('autoSaveSeconds') ?? 30;
      messageBatchSize = (prefs.getInt('messageBatchSize') ?? 50).clamp(1, 100);
      totalIndexed = prefs.getInt('totalIndexed') ?? 0;
      totalReposts = prefs.getInt('totalReposts') ?? 0;
      totalRelations = prefs.getInt('totalRelations') ?? 0;
      launch();
    }
  }

  validateNumber(number){
    numberValidation = numberValidator(number);
    notifyListeners();
  }

  validateCode(code){
    codeValidation = codeValidator(code);
    notifyListeners();
  }

  Map<String, dynamic> numberValidator(String input) {
    if (input.isEmpty) {
      return {"valid": false, "info": "enter_number_empty", "error": ""};
    }
    const String countryCodesJson = '''
  [
    {"name": "Afghanistan", "dial_code": "+93", "code": "AF"},
    {"name": "Aland Islands", "dial_code": "+358", "code": "AX"},
    {"name": "Albania", "dial_code": "+355", "code": "AL"},
    {"name": "Algeria", "dial_code": "+213", "code": "DZ"},
    {"name": "AmericanSamoa", "dial_code": "+1684", "code": "AS"},
    {"name": "Andorra", "dial_code": "+376", "code": "AD"},
    {"name": "Angola", "dial_code": "+244", "code": "AO"},
    {"name": "Anguilla", "dial_code": "+1264", "code": "AI"},
    {"name": "Antigua and Barbuda", "dial_code": "+1268", "code": "AG"},
    {"name": "Argentina", "dial_code": "+54", "code": "AR"},
    {"name": "Armenia", "dial_code": "+374", "code": "AM"},
    {"name": "Aruba", "dial_code": "+297", "code": "AW"},
    {"name": "Australia", "dial_code": "+61", "code": "AU"},
    {"name": "Austria", "dial_code": "+43", "code": "AT"},
    {"name": "Azerbaijan", "dial_code": "+994", "code": "AZ"},
    {"name": "Bahrain", "dial_code": "+973", "code": "BH"},
    {"name": "Bangladesh", "dial_code": "+880", "code": "BD"},
    {"name": "Belarus", "dial_code": "+375", "code": "BY"},
    {"name": "Belgium", "dial_code": "+32", "code": "BE"},
    {"name": "Belize", "dial_code": "+501", "code": "BZ"},
    {"name": "Benin", "dial_code": "+229", "code": "BJ"},
    {"name": "Bhutan", "dial_code": "+975", "code": "BT"},
    {"name": "Bolivia", "dial_code": "+591", "code": "BO"},
    {"name": "Bosnia and Herzegovina", "dial_code": "+387", "code": "BA"},
    {"name": "Botswana", "dial_code": "+267", "code": "BW"},
    {"name": "Brazil", "dial_code": "+55", "code": "BR"},
    {"name": "British Indian Ocean Territory", "dial_code": "+246", "code": "IO"},
    {"name": "Brunei Darussalam", "dial_code": "+673", "code": "BN"},
    {"name": "Bulgaria", "dial_code": "+359", "code": "BG"},
    {"name": "Burkina Faso", "dial_code": "+226", "code": "BF"},
    {"name": "Burundi", "dial_code": "+257", "code": "BI"},
    {"name": "Cambodia", "dial_code": "+855", "code": "KH"},
    {"name": "Cameroon", "dial_code": "+237", "code": "CM"},
    {"name": "Canada", "dial_code": "+1", "code": "CA"},
    {"name": "Cape Verde", "dial_code": "+238", "code": "CV"},
    {"name": "Cayman Islands", "dial_code": "+1345", "code": "KY"},
    {"name": "Central African Republic", "dial_code": "+236", "code": "CF"},
    {"name": "Chad", "dial_code": "+235", "code": "TD"},
    {"name": "Chile", "dial_code": "+56", "code": "CL"},
    {"name": "China", "dial_code": "+86", "code": "CN"},
    {"name": "Colombia", "dial_code": "+57", "code": "CO"},
    {"name": "Comoros", "dial_code": "+269", "code": "KM"},
    {"name": "Congo", "dial_code": "+242", "code": "CG"},
    {"name": "Congo, The Democratic Republic of the", "dial_code": "+243", "code": "CD"},
    {"name": "Cook Islands", "dial_code": "+682", "code": "CK"},
    {"name": "Costa Rica", "dial_code": "+506", "code": "CR"},
    {"name": "Cote d'Ivoire", "dial_code": "+225", "code": "CI"},
    {"name": "Croatia", "dial_code": "+385", "code": "HR"},
    {"name": "Cuba", "dial_code": "+53", "code": "CU"},
    {"name": "Curacao", "dial_code": "+599", "code": "CW"},
    {"name": "Cyprus", "dial_code": "+357", "code": "CY"},
    {"name": "Czech Republic", "dial_code": "+420", "code": "CZ"},
    {"name": "Denmark", "dial_code": "+45", "code": "DK"},
    {"name": "Djibouti", "dial_code": "+253", "code": "DJ"},
    {"name": "Dominica", "dial_code": "+1767", "code": "DM"},
    {"name": "Dominican Republic", "dial_code": "+1809", "code": "DO"},
    {"name": "Ecuador", "dial_code": "+593", "code": "EC"},
    {"name": "Egypt", "dial_code": "+20", "code": "EG"},
    {"name": "El Salvador", "dial_code": "+503", "code": "SV"},
    {"name": "Equatorial Guinea", "dial_code": "+240", "code": "GQ"},
    {"name": "Eritrea", "dial_code": "+291", "code": "ER"},
    {"name": "Estonia", "dial_code": "+372", "code": "EE"},
    {"name": "Ethiopia", "dial_code": "+251", "code": "ET"},
    {"name": "Faroe Islands", "dial_code": "+298", "code": "FO"},
    {"name": "Fiji", "dial_code": "+679", "code": "FJ"},
    {"name": "Finland", "dial_code": "+358", "code": "FI"},
    {"name": "France", "dial_code": "+33", "code": "FR"},
    {"name": "French Guiana", "dial_code": "+594", "code": "GF"},
    {"name": "French Polynesia", "dial_code": "+689", "code": "PF"},
    {"name": "Gabon", "dial_code": "+241", "code": "GA"},
    {"name": "Gambia", "dial_code": "+220", "code": "GM"},
    {"name": "Georgia", "dial_code": "+995", "code": "GE"},
    {"name": "Germany", "dial_code": "+49", "code": "DE"},
    {"name": "Ghana", "dial_code": "+233", "code": "GH"},
    {"name": "Gibraltar", "dial_code": "+350", "code": "GI"},
    {"name": "Greece", "dial_code": "+30", "code": "GR"},
    {"name": "Greenland", "dial_code": "+299", "code": "GL"},
    {"name": "Grenada", "dial_code": "+1473", "code": "GD"},
    {"name": "Guadeloupe", "dial_code": "+590", "code": "GP"},
    {"name": "Guam", "dial_code": "+1671", "code": "GU"},
    {"name": "Guatemala", "dial_code": "+502", "code": "GT"},
    {"name": "Guernsey", "dial_code": "+44", "code": "GG"},
    {"name": "Guinea", "dial_code": "+224", "code": "GN"},
    {"name": "Guinea-Bissau", "dial_code": "+245", "code": "GW"},
    {"name": "Guyana", "dial_code": "+592", "code": "GY"},
    {"name": "Haiti", "dial_code": "+509", "code": "HT"},
    {"name": "Honduras", "dial_code": "+504", "code": "HN"},
    {"name": "Hong Kong", "dial_code": "+852", "code": "HK"},
    {"name": "Hungary", "dial_code": "+36", "code": "HU"},
    {"name": "Iceland", "dial_code": "+354", "code": "IS"},
    {"name": "India", "dial_code": "+91", "code": "IN"},
    {"name": "Indonesia", "dial_code": "+62", "code": "ID"},
    {"name": "Iran, Islamic Republic of", "dial_code": "+98", "code": "IR"},
    {"name": "Iraq", "dial_code": "+964", "code": "IQ"},
    {"name": "Ireland", "dial_code": "+353", "code": "IE"},
    {"name": "Isle of Man", "dial_code": "+44", "code": "IM"},
    {"name": "Israel", "dial_code": "+972", "code": "IL"},
    {"name": "Italy", "dial_code": "+39", "code": "IT"},
    {"name": "Jamaica", "dial_code": "+1876", "code": "JM"},
    {"name": "Japan", "dial_code": "+81", "code": "JP"},
    {"name": "Jersey", "dial_code": "+44", "code": "JE"},
    {"name": "Jordan", "dial_code": "+962", "code": "JO"},
    {"name": "Kazakhstan", "dial_code": "+7", "code": "KZ"},
    {"name": "Kenya", "dial_code": "+254", "code": "KE"},
    {"name": "Kiribati", "dial_code": "+686", "code": "KI"},
    {"name": "Korea, Democratic People's Republic of", "dial_code": "+850", "code": "KP"},
    {"name": "Korea, Republic of", "dial_code": "+82", "code": "KR"},
    {"name": "Kuwait", "dial_code": "+965", "code": "KW"},
    {"name": "Kyrgyzstan", "dial_code": "+996", "code": "KG"},
    {"name": "Lao People's Democratic Republic", "dial_code": "+856", "code": "LA"},
    {"name": "Latvia", "dial_code": "+371", "code": "LV"},
    {"name": "Lebanon", "dial_code": "+961", "code": "LB"},
    {"name": "Lesotho", "dial_code": "+266", "code": "LS"},
    {"name": "Liberia", "dial_code": "+231", "code": "LR"},
    {"name": "Libyan Arab Jamahiriya", "dial_code": "+218", "code": "LY"},
    {"name": "Liechtenstein", "dial_code": "+423", "code": "LI"},
    {"name": "Lithuania", "dial_code": "+370", "code": "LT"},
    {"name": "Luxembourg", "dial_code": "+352", "code": "LU"},
    {"name": "Macao", "dial_code": "+853", "code": "MO"},
    {"name": "Macedonia, The former Yugoslav Republic of", "dial_code": "+389", "code": "MK"},
    {"name": "Madagascar", "dial_code": "+261", "code": "MG"},
    {"name": "Malawi", "dial_code": "+265", "code": "MW"},
    {"name": "Malaysia", "dial_code": "+60", "code": "MY"},
    {"name": "Maldives", "dial_code": "+960", "code": "MV"},
    {"name": "Mali", "dial_code": "+223", "code": "ML"},
    {"name": "Malta", "dial_code": "+356", "code": "MT"},
    {"name": "Marshall Islands", "dial_code": "+692", "code": "MH"},
    {"name": "Martinique", "dial_code": "+596", "code": "MQ"},
    {"name": "Mauritania", "dial_code": "+222", "code": "MR"},
    {"name": "Mauritius", "dial_code": "+230", "code": "MU"},
    {"name": "Mayotte", "dial_code": "+262", "code": "YT"},
    {"name": "Mexico", "dial_code": "+52", "code": "MX"},
    {"name": "Micronesia, Federated States of", "dial_code": "+691", "code": "FM"},
    {"name": "Moldova, Republic of", "dial_code": "+373", "code": "MD"},
    {"name": "Monaco", "dial_code": "+377", "code": "MC"},
    {"name": "Mongolia", "dial_code": "+976", "code": "MN"},
    {"name": "Montenegro", "dial_code": "+382", "code": "ME"},
    {"name": "Montserrat", "dial_code": "+1664", "code": "MS"},
    {"name": "Morocco", "dial_code": "+212", "code": "MA"},
    {"name": "Mozambique", "dial_code": "+258", "code": "MZ"},
    {"name": "Myanmar", "dial_code": "+95", "code": "MM"},
    {"name": "Namibia", "dial_code": "+264", "code": "NA"},
    {"name": "Nauru", "dial_code": "+674", "code": "NR"},
    {"name": "Nepal", "dial_code": "+977", "code": "NP"},
    {"name": "Netherlands", "dial_code": "+31", "code": "NL"},
    {"name": "Netherlands Antilles", "dial_code": "+599", "code": "AN"},
    {"name": "New Caledonia", "dial_code": "+687", "code": "NC"},
    {"name": "New Zealand", "dial_code": "+64", "code": "NZ"},
    {"name": "Nicaragua", "dial_code": "+505", "code": "NI"},
    {"name": "Niger", "dial_code": "+227", "code": "NE"},
    {"name": "Nigeria", "dial_code": "+234", "code": "NG"},
    {"name": "Niue", "dial_code": "+683", "code": "NU"},
    {"name": "Norfolk Island", "dial_code": "+672", "code": "NF"},
    {"name": "Northern Mariana Islands", "dial_code": "+1670", "code": "MP"},
    {"name": "Norway", "dial_code": "+47", "code": "NO"},
    {"name": "Oman", "dial_code": "+968", "code": "OM"},
    {"name": "Pakistan", "dial_code": "+92", "code": "PK"},
    {"name": "Palau", "dial_code": "+680", "code": "PW"},
    {"name": "Panama", "dial_code": "+507", "code": "PA"},
    {"name": "Papua New Guinea", "dial_code": "+675", "code": "PG"},
    {"name": "Paraguay", "dial_code": "+595", "code": "PY"},
    {"name": "Peru", "dial_code": "+51", "code": "PE"},
    {"name": "Philippines", "dial_code": "+63", "code": "PH"},
    {"name": "Poland", "dial_code": "+48", "code": "PL"},
    {"name": "Portugal", "dial_code": "+351", "code": "PT"},
    {"name": "Puerto Rico", "dial_code": "+1787", "code": "PR"},
    {"name": "Qatar", "dial_code": "+974", "code": "QA"},
    {"name": "Romania", "dial_code": "+40", "code": "RO"},
    {"name": "Russian Federation", "dial_code": "+7", "code": "RU"},
    {"name": "Rwanda", "dial_code": "+250", "code": "RW"},
    {"name": "Saint Kitts and Nevis", "dial_code": "+1869", "code": "KN"},
    {"name": "Saint Lucia", "dial_code": "+1758", "code": "LC"},
    {"name": "Saint Vincent and the Grenadines", "dial_code": "+1784", "code": "VC"},
    {"name": "Samoa", "dial_code": "+685", "code": "WS"},
    {"name": "San Marino", "dial_code": "+378", "code": "SM"},
    {"name": "Sao Tome and Principe", "dial_code": "+239", "code": "ST"},
    {"name": "Saudi Arabia", "dial_code": "+966", "code": "SA"},
    {"name": "Senegal", "dial_code": "+221", "code": "SN"},
    {"name": "Serbia", "dial_code": "+381", "code": "RS"},
    {"name": "Seychelles", "dial_code": "+248", "code": "SC"},
    {"name": "Sierra Leone", "dial_code": "+232", "code": "SL"},
    {"name": "Singapore", "dial_code": "+65", "code": "SG"},
    {"name": "Slovakia", "dial_code": "+421", "code": "SK"},
    {"name": "Slovenia", "dial_code": "+386", "code": "SI"},
    {"name": "Solomon Islands", "dial_code": "+677", "code": "SB"},
    {"name": "Somalia", "dial_code": "+252", "code": "SO"},
    {"name": "South Africa", "dial_code": "+27", "code": "ZA"},
    {"name": "South Sudan", "dial_code": "+211", "code": "SS"},
    {"name": "Spain", "dial_code": "+34", "code": "ES"},
    {"name": "Sri Lanka", "dial_code": "+94", "code": "LK"},
    {"name": "Sudan", "dial_code": "+249", "code": "SD"},
    {"name": "Suriname", "dial_code": "+597", "code": "SR"},
    {"name": "Swaziland", "dial_code": "+268", "code": "SZ"},
    {"name": "Sweden", "dial_code": "+46", "code": "SE"},
    {"name": "Switzerland", "dial_code": "+41", "code": "CH"},
    {"name": "Syrian Arab Republic", "dial_code": "+963", "code": "SY"},
    {"name": "Taiwan, Province of China", "dial_code": "+886", "code": "TW"},
    {"name": "Tajikistan", "dial_code": "+992", "code": "TJ"},
    {"name": "Tanzania, United Republic of", "dial_code": "+255", "code": "TZ"},
    {"name": "Thailand", "dial_code": "+66", "code": "TH"},
    {"name": "Timor-Leste", "dial_code": "+670", "code": "TL"},
    {"name": "Togo", "dial_code": "+228", "code": "TG"},
    {"name": "Tokelau", "dial_code": "+690", "code": "TK"},
    {"name": "Tonga", "dial_code": "+676", "code": "TO"},
    {"name": "Trinidad and Tobago", "dial_code": "+1868", "code": "TT"},
    {"name": "Tunisia", "dial_code": "+216", "code": "TN"},
    {"name": "Turkey", "dial_code": "+90", "code": "TR"},
    {"name": "Turkmenistan", "dial_code": "+993", "code": "TM"},
    {"name": "Turks and Caicos Islands", "dial_code": "+1649", "code": "TC"},
    {"name": "Tuvalu", "dial_code": "+688", "code": "TV"},
    {"name": "Uganda", "dial_code": "+256", "code": "UG"},
    {"name": "Ukraine", "dial_code": "+380", "code": "UA"},
    {"name": "United Arab Emirates", "dial_code": "+971", "code": "AE"},
    {"name": "United Kingdom", "dial_code": "+44", "code": "GB"},
    {"name": "United States", "dial_code": "+1", "code": "US"},
    {"name": "Uruguay", "dial_code": "+598", "code": "UY"},
    {"name": "Uzbekistan", "dial_code": "+998", "code": "UZ"},
    {"name": "Vanuatu", "dial_code": "+678", "code": "VU"},
    {"name": "Venezuela", "dial_code": "+58", "code": "VE"},
    {"name": "Viet Nam", "dial_code": "+84", "code": "VN"},
    {"name": "Wallis and Futuna", "dial_code": "+681", "code": "WF"},
    {"name": "Yemen", "dial_code": "+967", "code": "YE"},
    {"name": "Zambia", "dial_code": "+260", "code": "ZM"},
    {"name": "Zimbabwe", "dial_code": "+263", "code": "ZW"}
  ]
  ''';

    List<dynamic> countryData = jsonDecode(countryCodesJson);
    List<String> validDialCodes = countryData.map((item) => item['dial_code'] as String).toList();

    String normalizedInput = input.startsWith('+') ? input : '+$input';

    List<String> invalidChars = [];
    for (int i = 0; i < normalizedInput.length; i++) {
      if (!RegExp(r'[0-9+]').hasMatch(normalizedInput[i])) {
        invalidChars.add('"${normalizedInput[i]}"');
      }
    }

    if (invalidChars.isNotEmpty) {
      if(invalidChars.length == 1){
        return {"valid": false, "info": "enter_number_invalid_single", "error": invalidChars[0]};
      }else{
        return {"valid": false, "info": "enter_number_invalid_multiple", "error": invalidChars.join(', ')};
      }
    }

    String cleanedInput = normalizedInput.replaceAll(RegExp(r'[^0-9]'), '');

    bool startsWithValidCode = false;
    String matchedDialCode = "";
    for (String code in validDialCodes) {
      if (normalizedInput.startsWith(code)) {
        startsWithValidCode = true;
        matchedDialCode = code;
        break;
      }
    }

    String numberWithoutCode = cleanedInput.substring(matchedDialCode.length);
    if (numberWithoutCode.length < 7) {
      return {"valid": false, "info": "enter_number_invalid_too_short", "error":"${numberWithoutCode.length}"};
    }
    if (numberWithoutCode.length > 15) {
      return {"valid": false, "info": "enter_number_invalid_too_long", "error":"${numberWithoutCode.length}"};
    }
    if (!startsWithValidCode) {
      return {"valid": false, "info": "enter_number_invalid_countrycode", "error":""};
    }
    return {"valid": true, "info": "enter_number_valid", "error":""};
  }

  Map<String, dynamic> codeValidator(String input) {
    if (input.isEmpty) {
      return {"valid": false, "info": "enter_code_empty", "error": ""};
    }
    if (input.length == 5) {
      return {"valid": true, "info": "enter_code_valid", "error":""};
    }
    if (input.length < 5) {
      return {"valid": false, "info": "enter_code_invalid_too_short", "error":""};
    }
    return {"valid": false, "info": "enter_code_invalid_too_long", "error":""};
  }

  Future<void> decideLanguage() async {
    if (_dictionaryReady) {
      await dictionary.decideLanguage();
      systemLanguage = dictionary.isSystemLanguage;
      _fallbackLocale = dictionary.locale;
      notifyListeners();
    }
  }

  Future<void> setSystemLanguage() async {
    systemLanguage = true;
    if (_dictionaryReady) {
      await dictionary.setSystemLanguage();
      _fallbackLocale = dictionary.locale;
    }
    notifyListeners();
  }

  String dict(String entry) {
    if (!_dictionaryReady) {
      return entry;
    }
    return dictionary.value(entry);
  }

  progressIntroSequence() async {
    introPosition = introPosition + 1;
    switchIntro = true;
    notifyListeners();
    await Future.delayed(const Duration(milliseconds: 500));
    switchIntro = false;
    introPair.clear();
    introPair.add(introSequence[introPosition]);
    introPair.add(introSequence[introPosition + 1]);
    notifyListeners();
  }

  unprogressIntroSequence() async {
    introPosition = introPosition - 1;
        introPair.clear();
        introPair.add(introSequence[introPosition + 1]);
        introPair.add(introSequence[introPosition]);
        switchIntro = false;
        notifyListeners();
        await Future.delayed(const Duration(milliseconds: 500));
        switchIntro = true;
        introPair.add(introSequence[introPosition]);
        notifyListeners();
  }

  Future<void> saveJSON(dynamic name, dynamic data) async {
    final String safeName = (name ?? 'channel').toString();
    final Map<String, dynamic> mapData = data is Map<String, dynamic>
        ? data
        : Map<String, dynamic>.from(data as Map);
    await exportService.exportChannelJson(
      fileName: safeName,
      data: mapData,
    );
    analytics.log('Export', 'Info', 'Exported $safeName.json');
    notifyListeners();
  }

  void _notifyThrottled({Duration minInterval = const Duration(milliseconds: 250)}) {
    if (_disposed) return;
    final DateTime now = DateTime.now();
    final Duration elapsed = now.difference(_lastThrottledNotify);
    if (elapsed >= minInterval) {
      _lastThrottledNotify = now;
      _pendingNotifyTimer?.cancel();
      _pendingNotifyTimer = null;
      notifyListeners();
    } else if (!(_pendingNotifyTimer?.isActive ?? false)) {
      _pendingNotifyTimer = Timer(minInterval - elapsed, () {
        if (!_disposed) {
          _lastThrottledNotify = DateTime.now();
          notifyListeners();
        }
      });
    }
  }

  void _startTdPump() async {
    if (_tdPumpRunning) return;
    _tdPumpRunning = true;
    while (_tdPumpRunning && !_disposed) {
      int count = 0;
      while (count < 200) {
        final td_api.TdObject? res = tdReceive(0);
        if (res == null) break;
        count++;
        final Map<String, dynamic> update = Map<String, dynamic>.from(res.toJson());
        if (res.extra != null) {
          update['@extra'] = res.extra;
        }
        _handleTdUpdate(update);
        if (!_tdEventBus.isClosed) {
          _tdEventBus.add(update);
        }
      }
      await Future.delayed(Duration(milliseconds: count > 0 ? 16 : 50));
    }
  }

  void _handleTdUpdate(Map<String, dynamic> update) {
    if (update["@type"] == "error" &&
        update["code"] == 400 &&
        (update["message"]?.toString().contains("Can't lock file") ?? false)) {
      _panic();
      return;
    }

    switch (update["@type"]) {
      case "updateOption":
        if (update["name"]?.toString() == "my_id") {
          final dynamic val = update["value"] is Map ? update["value"]["value"] : null;
          final int? parsed = val != null ? int.tryParse(val.toString()) : null;
          if (parsed != null && parsed != userID) {
            userID = parsed;
            notifyListeners();
          }
        }
        break;
      case "authorizationStateWaitTdlibParameters":
        analytics.log('TDLib', 'Info', 'Auth state: authorizationStateWaitTdlibParameters');
        loginState = 0.0;
        sendTdLibParams();
        break;
      case "authorizationStateWaitCode":
        analytics.log('TDLib', 'Info', 'Auth state: authorizationStateWaitCode');
        loginState = 0.5;
        isWaitingCode = true;
        isWaitingNumber = false;
        isWaitingPassword = false;
        notifyListeners();
        break;
      case "updateAuthorizationState":
        final dynamic authState = update["authorization_state"];
        final String? stateType = authState is Map ? authState["@type"]?.toString() : null;
        if (stateType != null && stateType.isNotEmpty) {
          analytics.log('TDLib', 'Info', 'Auth state: $stateType');
        }
        switch (stateType) {
          case "authorizationStateWaitTdlibParameters":
            loginState = 0.0;
            sendTdLibParams();
            break;
          case "authorizationStateWaitPhoneNumber":
            loginState = 0.25;
            isWaitingNumber = true;
            isWaitingCode = false;
            isWaitingPassword = false;
            notifyListeners();
            break;
          case "authorizationStateWaitCode":
            loginState = 0.5;
            isWaitingCode = true;
            isWaitingNumber = false;
            isWaitingPassword = false;
            notifyListeners();
            break;
          case "authorizationStateWaitPassword":
            loginState = 0.75;
            isWaitingPassword = true;
            isWaitingCode = false;
            isWaitingNumber = false;
            notifyListeners();
            break;
          case "authorizationStateReady":
            _prefs?.setBool('LoggedIn', true);
            loginState = 1;
            isWaitingPassword = false;
            isWaitingCode = false;
            isWaitingNumber = false;
            isLoggedIn = true;
            notifyListeners();
            handleLoggedIn();
            break;
        }
        break;
    }
  }

  Future<Map<String, dynamic>?> _waitForEvent(
    bool Function(Map<String, dynamic>) test, {
    Duration timeout = const Duration(seconds: 12),
  }) async {
    if (_tdEventBus.isClosed) return null;
    final Completer<Map<String, dynamic>?> completer =
        Completer<Map<String, dynamic>?>();
    late final StreamSubscription<Map<String, dynamic>> sub;
    sub = _tdEventBus.stream.listen((Map<String, dynamic> event) {
      if (!completer.isCompleted && test(event)) {
        completer.complete(event);
      }
    });
    try {
      return await completer.future.timeout(timeout, onTimeout: () => null);
    } finally {
      await sub.cancel();
    }
  }

  Future<Map<String, dynamic>?> _sendAndWait(
    td_api.TdFunction request, {
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final int reqId = _nextExtraId++;
    final Future<Map<String, dynamic>?> future = _waitForEvent(
      (Map<String, dynamic> event) => event['@extra'] == reqId,
      timeout: timeout,
    );
    tdSend(_clientId, request, reqId);
    return future;
  }

  sendTdLibParams() async {
    if (_tdlibParamsSent) return;
    _tdlibParamsSent = true;
    try {
      DeviceInfoPlugin deviceInfo = DeviceInfoPlugin();
      AndroidDeviceInfo androidInfo = await deviceInfo.androidInfo;
      final directory = await getApplicationDocumentsDirectory();
      tdSend(_clientId, td_api.SetTdlibParameters(
        systemVersion: '${androidInfo.version.baseOS} ${androidInfo.version.release}',
        useTestDc: false,
        useSecretChats: false,
        useMessageDatabase: false,
        useFileDatabase: true,
        useChatInfoDatabase: true,
        filesDirectory: "${directory.path}/files",
        databaseDirectory: "${directory.path}/DB",
        systemLanguageCode: Platform.localeName.split("_")[0],
        deviceModel: "${androidInfo.manufacturer} ${androidInfo.model}",
        applicationVersion: '0.69',
        apiId: 3435077,
        apiHash: "0369c1a073f7c720ca79508156201f3a",
        databaseEncryptionKey: '0369c1a073f7c720ca79508156201f3a',
      ));
    } catch (e) {
      _tdlibParamsSent = false;
      analytics.log('TDLib', 'Error', 'Failed to send TDLib params: $e');
    }
  }

  final Map<String, bool> _picExistsCache = <String, bool>{};

  bool hasValidPic(dynamic path) {
    if (path is! String || path.isEmpty || path == "NOPIC") return false;
    return _picExistsCache.putIfAbsent(path, () => File(path).existsSync());
  }

  void invalidatePicCache([String? path]) {
    if (path == null) {
      _picExistsCache.clear();
    } else {
      _picExistsCache.remove(path);
    }
  }

  Future<String> getPic(dynamic file, {int priority = 32}) async {
    if (file == null) return "NOPIC";
    final int? fileId = file is int ? file : int.tryParse(file.toString());
    if (fileId == null) return "NOPIC";

    final int reqId = _nextExtraId++;
    final Future<Map<String, dynamic>?> future = _waitForEvent((Map<String, dynamic> update) {
      if (update["@type"] == "error" && update["@extra"] == reqId) {
        return true;
      }
      Map<String, dynamic>? fileObj;
      if (update["@type"] == "file" &&
          (update["id"] == fileId || update["@extra"] == reqId)) {
        fileObj = update;
      } else if (update["@type"] == "updateFile" &&
          update["file"] is Map &&
          update["file"]["id"] == fileId) {
        fileObj = Map<String, dynamic>.from(update["file"] as Map);
      }
      if (fileObj == null) return false;
      final dynamic local = fileObj["local"];
      if (local is Map) {
        final dynamic path = local["path"];
        final bool isCompleted = local["is_downloading_completed"] == true;
        if (isCompleted && path is String && path.isNotEmpty) {
          return true;
        }
      }
      return false;
    }, timeout: const Duration(seconds: 12));

    tdSend(
      _clientId,
      td_api.DownloadFile(
        fileId: fileId,
        priority: priority,
        offset: 0,
        limit: 0,
        synchronous: false,
      ),
      reqId,
    );

    final Map<String, dynamic>? matched = await future;
    if (matched == null || matched["@type"] == "error") return "NOPIC";
    final dynamic fileObj = matched["@type"] == "updateFile" ? matched["file"] : matched;
    if (fileObj is Map && fileObj["local"] is Map) {
      final dynamic path = fileObj["local"]["path"];
      if (path is String && path.isNotEmpty) {
        _picExistsCache[path] = true;
        return path;
      }
    }
    return "NOPIC";
  }

  getLastMessage(channelID, lastMessageID, {Map<dynamic, dynamic>? targetChannel}) async {
    final Map<String, dynamic>? update = await _sendAndWait(
      td_api.GetMessageLink(
        chatId: channelID,
        messageId: lastMessageID,
        mediaTimestamp: 0,
        checklistTaskId: 0,
        pollOptionId: '',
        forAlbum: true,
        inMessageThread: false,
      ),
    );
    if (update != null && update["@type"] == "messageLink") {
      final String link = update["link"]?.toString() ?? "";
      final List<String> parts = link.replaceAll("https://t.me/", "").split("/");
      if (parts.length >= 2) {
        final Map<dynamic, dynamic> target = targetChannel ?? currentChannel;
        target["lastmsgid"] = parts[1];
        notifyListeners();
      }
    }
  }

  Future<void> showProgressNotification(int progress, String title) async {
    final int clamped = progress.clamp(0, 100);
    await notifications.showIndexingProgress(
      channelTitle: title,
      progress: clamped,
      maxProgress: 100,
      statusText: '$clamped% Complete',
    );
    await backgroundService.updateNotification(
      title: 'Indexing $title',
      content: '$clamped% Complete',
    );
  }

  Future<void> finishProgressNotification(String title) async {
    await notifications.showIndexingComplete(
      channelTitle: title,
      summaryText: '$title has been successfully indexed.',
    );
  }

  void refresh() {
    notifyListeners();
  }

  void startIndexingChannel(Map<dynamic, dynamic> channel) {
    final dynamic id = channel["id"];
    if (id == null) return;
    final String key = id.toString();
    if (!addedIndexes.containsKey(key)) {
      addedIndexes[key] = channel;
    }
    final int queuedIdx =
        channelQueue.indexWhere((c) => c["id"]?.toString() == key);
    if (queuedIdx >= 0) {
      channelQueue.removeAt(queuedIdx);
      _scheduleQueueSave();
    }
    if (activeIndexingChannelId != key) {
      _lastNotifiedPct = -1;
      _lastNotifiedAt = DateTime.fromMillisecondsSinceEpoch(0);
    }
    activeIndexingChannelId = key;
    indexingPauseReason = null;
    isIndexing = true;
    final String title = channel["title"]?.toString() ?? key;
    final dynamic startFrom = channel["lastindexed"] ?? 0;
    analytics.log(
      'Crawler',
      'Info',
      'Starting indexing $title ($key) from lastindexed=$startFrom (batch=${messageBatchSize.clamp(1, 100)})',
    );
    notifyListeners();
  }

  void pauseIndexing({String? reason}) {
    final String? prevId = activeIndexingChannelId;
    final String? prevTitle = activeIndexingChannel?["title"]?.toString();
    isIndexing = false;
    indexingPauseReason = reason;
    _lastNotifiedPct = -1;
    _lastNotifiedAt = DateTime.fromMillisecondsSinceEpoch(0);
    _fgsStartedAt = null;
    unawaited(_releaseWakeLockIfHeld());
    if (_keepAliveActive) {
      _keepAliveActive = false;
      unawaited(backgroundService.stopKeepAlive());
    }
    unawaited(notifications.cancelProgress());
    unawaited(saveAll());
    analytics.log(
      'Crawler',
      'Info',
      prevTitle != null
          ? 'Paused indexing $prevTitle ($prevId)'
          : 'Paused indexing',
    );
    notifyListeners();
  }

  Future<bool> _ensureChatLoadedInTdlib(Map<dynamic, dynamic> channel) async {
    final String title = channel["title"]?.toString() ?? channel["id"]?.toString() ?? 'Channel';
    final dynamic rawId = channel["id"];
    final int? chatId = rawId is int ? rawId : int.tryParse(rawId?.toString() ?? '');
    analytics.log('TDLib', 'Info', 'Priming chat $title ($rawId) in TDLib session...');

    // Step A: SearchPublicChat by username
    final dynamic rawUsername = channel["username"];
    if (rawUsername is String && rawUsername.trim().isNotEmpty) {
      final String cleanUsername = rawUsername
          .replaceAll("@", "")
          .replaceAll("https://t.me/", "")
          .trim();
      if (cleanUsername.isNotEmpty &&
          cleanUsername.toLowerCase() != "deleted" &&
          cleanUsername != "NO_USERNAME") {
        final Map<String, dynamic>? searchRes = await _sendAndWait(
          td_api.SearchPublicChat(username: cleanUsername),
          timeout: const Duration(seconds: 10),
        );
        if (searchRes != null && searchRes["@type"] == "chat") {
          analytics.log(
            'TDLib',
            'Info',
            'Recovered chat $title ($rawId) via SearchPublicChat(@$cleanUsername)',
          );
          return true;
        }
      }
    }

    // Step B: CreateSupergroupChat by supergroupid
    final dynamic rawSgId = channel["supergroupid"];
    final int? sgId = rawSgId is int ? rawSgId : int.tryParse(rawSgId?.toString() ?? '');
    if (sgId != null && sgId > 0) {
      final Map<String, dynamic>? sgRes = await _sendAndWait(
        td_api.CreateSupergroupChat(supergroupId: sgId, force: false),
        timeout: const Duration(seconds: 10),
      );
      if (sgRes != null && sgRes["@type"] == "chat") {
        analytics.log(
          'TDLib',
          'Info',
          'Recovered chat $title ($rawId) via CreateSupergroupChat($sgId)',
        );
        return true;
      }
    }

    // Step C: GetChat by chatId
    if (chatId != null) {
      final Map<String, dynamic>? chatRes = await _sendAndWait(
        td_api.GetChat(chatId: chatId),
        timeout: const Duration(seconds: 10),
      );
      if (chatRes != null && chatRes["@type"] == "chat") {
        analytics.log(
          'TDLib',
          'Info',
          'Recovered chat $title ($rawId) via GetChat($chatId)',
        );
        return true;
      }
    }

    analytics.log('TDLib', 'Warn', 'Failed to prime chat $title ($rawId) in TDLib session');
    return false;
  }

  int? _parseFloodWaitSeconds(Map<String, dynamic> err) {
    final String msg = err['message']?.toString() ?? '';
    final RegExpMatch? match =
        RegExp(r'retry after (\d+)', caseSensitive: false).firstMatch(msg);
    if (match != null) {
      final int? seconds = int.tryParse(match.group(1) ?? '');
      if (seconds != null && seconds >= 0) return seconds;
    }
    if (err['code'] == 429) {
      return 5;
    }
    return null;
  }

  getIndexing() async {
    int consecutiveErrors = 0;
    int networkBackoffStep = 0;
    String? lastTrackedChannelId;
    String? lastPrimedChannelId;
    DateTime lastProgressLogAt = DateTime.fromMillisecondsSinceEpoch(0);
    DateTime lastChargingCheckAt = DateTime.fromMillisecondsSinceEpoch(0);
    DateTime lastFgsSyncAt = DateTime.fromMillisecondsSinceEpoch(0);

    while (!_disposed) {
      if (isIndexing && activeIndexingChannelId == null && currentChannel["id"] != null) {
        final String fallbackKey = currentChannel["id"].toString();
        addedIndexes.putIfAbsent(fallbackKey, () => currentChannel);
        activeIndexingChannelId = fallbackKey;
      }

      if (activeIndexingChannelId != lastTrackedChannelId) {
        lastTrackedChannelId = activeIndexingChannelId;
        consecutiveErrors = 0;
        networkBackoffStep = 0;
        lastProgressLogAt = DateTime.fromMillisecondsSinceEpoch(0);
      }

      final Map<dynamic, dynamic>? activeChannel = activeIndexingChannel;

      if (isIndexing && !_keepAliveActive) {
        _keepAliveActive = true;
        _fgsStartedAt ??= DateTime.now();
        lastFgsSyncAt = DateTime.now();
        if (!_notificationPermissionRequested) {
          _notificationPermissionRequested = true;
          try {
            await notifications.requestPermission();
          } catch (_) {}
        }
        final String activeTitle = activeChannel?["title"]?.toString() ?? "channel";
        await backgroundService.startKeepAlive(
          title: 'TGCrawl Indexing',
          content: 'Indexing $activeTitle...',
        );
      } else if (!isIndexing && _keepAliveActive) {
        _keepAliveActive = false;
        _fgsStartedAt = null;
        await _releaseWakeLockIfHeld();
        await backgroundService.stopKeepAlive();
        if (activeChannel?["isDone"] != true) {
          await notifications.cancelProgress();
        }
      }

      if (isIndexing &&
          activeChannel != null &&
          !isAutoSaving &&
          !loadingChannelData) {
        // Policy 1: Allowed schedule window
        if (backgroundScheduleEnabled &&
            !DevicePowerService.isWithinScheduleWindow(
              DateTime.now(),
              startMinutes: backgroundScheduleStartMinutes,
              endMinutes: backgroundScheduleEndMinutes,
            )) {
          final bool transitioned = indexingPauseReason != 'waiting_schedule';
          indexingPauseReason = 'waiting_schedule';
          await _releaseWakeLockIfHeld();
          if (transitioned) {
            unawaited(saveAll());
            final String windowLabel =
                '${DevicePowerService.formatMinutes(backgroundScheduleStartMinutes)}–${DevicePowerService.formatMinutes(backgroundScheduleEndMinutes)}';
            await backgroundService.updateNotification(
              title: 'TGCrawl Indexing',
              content: 'Paused (outside schedule $windowLabel)',
            );
          }
          _notifyThrottled();
          for (int i = 0;
              i < 15 && !_disposed && isIndexing && backgroundScheduleEnabled;
              i++) {
            await Future.delayed(const Duration(seconds: 1));
          }
          continue;
        }

        // Policy 2: Charging-only guard
        if (backgroundOnlyWhileCharging) {
          final DateTime nowCheck = DateTime.now();
          if (indexingPauseReason == 'waiting_charging' ||
              nowCheck.difference(lastChargingCheckAt).inSeconds >= 15) {
            lastKnownCharging = await powerService.isCharging();
            lastChargingCheckAt = nowCheck;
          }
          if (!lastKnownCharging) {
            final bool transitioned = indexingPauseReason != 'waiting_charging';
            indexingPauseReason = 'waiting_charging';
            await _releaseWakeLockIfHeld();
            if (transitioned) {
              unawaited(saveAll());
              await backgroundService.updateNotification(
                title: 'TGCrawl Indexing',
                content: 'Paused (waiting for charger)',
              );
            }
            _notifyThrottled();
            for (int i = 0;
                i < 15 && !_disposed && isIndexing && backgroundOnlyWhileCharging;
                i++) {
              await Future.delayed(const Duration(seconds: 1));
            }
            continue;
          }
        }

        // Policy 3: Android 15+ 6-hour dataSync FGS limit protection
        if (_fgsStartedAt != null &&
            DateTime.now().difference(_fgsStartedAt!) >=
                const Duration(hours: 5, minutes: 45)) {
          analytics.log(
            'Crawler',
            'Warn',
            'Pausing before Android 6h dataSync FGS limit',
          );
          pauseIndexing(reason: 'fgs_limit');
          await notifications.showIndexingComplete(
            channelTitle: 'TGCrawl Indexing',
            summaryText:
                'Paused before Android 6h background limit — open app to resume',
          );
          continue;
        }

        // All policies passed: clear pause reason, hold wake lock, sync FGS
        if (indexingPauseReason != null) {
          indexingPauseReason = null;
          _notifyThrottled();
        }
        await _acquireWakeLockIfNeeded();
        if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
          final DateTime nowSync = DateTime.now();
          if (nowSync.difference(lastFgsSyncAt).inSeconds >= 60) {
            lastFgsSyncAt = nowSync;
            final bool fgsRunning = await backgroundService.isRunning();
            if (!fgsRunning && _keepAliveActive) {
              final String activeTitle =
                  activeChannel["title"]?.toString() ?? "channel";
              _fgsStartedAt = DateTime.now();
              await backgroundService.startKeepAlive(
                title: 'TGCrawl Indexing',
                content: 'Indexing $activeTitle...',
              );
            }
          }
        }

        // Prime auto-queued / unprimed channels before fetching history
        if (activeChannel['lastmsgid'] == null &&
            activeChannel['id'] != null &&
            lastPrimedChannelId != activeIndexingChannelId) {
          lastPrimedChannelId = activeIndexingChannelId;
          await retreiveFullChannelInfo(
            activeChannel['id'],
            targetChannel: activeChannel,
          );
          if (_disposed || !isIndexing) continue;
        }

        indexingStatus = "reading_channel";
        _notifyThrottled();
        final Stopwatch batchWatch = Stopwatch()..start();
        final dynamic chatId = activeChannel["id"];
        final int fromMessageId = activeChannel.containsKey("lastindexed")
            ? (activeChannel["lastindexed"] is int
                ? activeChannel["lastindexed"] as int
                : int.tryParse(activeChannel["lastindexed"].toString()) ?? 0)
            : 0;

        final Map<String, dynamic>? update = await _sendAndWait(
          td_api.GetChatHistory(
            chatId: chatId,
            fromMessageId: fromMessageId,
            offset: 0,
            limit: messageBatchSize.clamp(1, 100),
            onlyLocal: false,
          ),
          timeout: const Duration(seconds: 15),
        );

        if (update != null && update["@type"] == "messages") {
          consecutiveErrors = 0;
          networkBackoffStep = 0;
          if (update["total_count"] == 0) {
            activeChannel["isDone"] = true;
            activeChannel["donepercent"] = 100;
            final String doneTitle = activeChannel["title"]?.toString() ?? "Channel";
            final int doneMsgs = activeChannel["lastindexedid"] is int
                ? activeChannel["lastindexedid"] as int
                : (int.tryParse(activeChannel["lastindexedid"]?.toString() ?? '') ?? 0);
            final int doneReposts = activeChannel["reposts"] is int
                ? activeChannel["reposts"] as int
                : (int.tryParse(activeChannel["reposts"]?.toString() ?? '') ?? 0);
            final int doneRelations = activeChannel["relations"] is Map
                ? (activeChannel["relations"] as Map).length
                : 0;
            _lastNotifiedPct = -1;
            _lastNotifiedAt = DateTime.fromMillisecondsSinceEpoch(0);
            await finishProgressNotification(doneTitle);
            analytics.log(
              'Crawler',
              'Info',
              'Finished indexing $doneTitle: $doneMsgs msgs, $doneReposts reposts, $doneRelations relations',
            );

            final Map? nextChannel = _popNextUndoneQueuedChannel();
            if (nextChannel != null) {
              final String nextKey = nextChannel["id"].toString();
              addedIndexes.putIfAbsent(nextKey, () => nextChannel);
              activeIndexingChannelId = nextKey;
              isIndexing = true;
              analytics.log(
                'Crawler',
                'Info',
                'Advancing queue to ${nextChannel["title"] ?? nextKey} ($nextKey) (${channelQueue.length} remaining)',
              );
            } else {
              isIndexing = false;
              activeIndexingChannelId = null;
              indexingPauseReason = null;
              await _releaseWakeLockIfHeld();
              if (_keepAliveActive) {
                _keepAliveActive = false;
                _fgsStartedAt = null;
                await backgroundService.stopKeepAlive();
              }
            }
            notifyListeners();
          } else {
            final List<dynamic> msgs = (update["messages"] as List?) ?? <dynamic>[];
            final int batchCount = msgs.length;
            for (int m = 0; m < batchCount; m++) {
              final dynamic msg = msgs[m];
              if (msg is! Map) continue;
              totalIndexed++;
              final int totalExpected = activeChannel.containsKey("lastmsgid")
                  ? (int.tryParse(activeChannel["lastmsgid"].toString()) ?? 0)
                  : 0;
              final int indexedSoFar = activeChannel.containsKey("lastindexedid")
                  ? (activeChannel["lastindexedid"] as int)
                  : 0;
              activeChannel["donepercent"] = totalExpected > 0
                  ? ((indexedSoFar / totalExpected) * 100).clamp(0.0, 100.0)
                  : 0.0;
              activeChannel["isDone"] = false;
              activeChannel["lastindexedid"] = indexedSoFar + 1;
              activeChannel["lastindexed"] = msg["id"];
              final dynamic forwardInfo = msg["forward_info"];
              final dynamic origin = forwardInfo is Map ? forwardInfo["origin"] : null;
              final dynamic originChatId = origin is Map ? origin["chat_id"] : null;
              if (originChatId != null) {
                totalReposts++;
                await addRelationToChannel(activeChannel["id"], originChatId, msg);
              }
            }
            batchWatch.stop();
            final int elapsedMs = batchWatch.elapsedMilliseconds;
            double? batchThroughput;
            if (elapsedMs > 0 && batchCount > 0) {
              final double throughput = (batchCount * 1000.0) / elapsedMs;
              batchThroughput = throughput;
              indexingSpeedHistory.add(throughput);
              if (indexingSpeedHistory.length > 30) {
                indexingSpeedHistory.removeAt(0);
              }
            }
            final int pct =
                (activeChannel["donepercent"] is num ? activeChannel["donepercent"] as num : 0)
                    .toInt();
            final DateTime now = DateTime.now();
            if (now.difference(lastProgressLogAt).inSeconds >= 10) {
              lastProgressLogAt = now;
              final String activeTitle = activeChannel["title"]?.toString() ?? "Channel";
              final int indexedNow = activeChannel["lastindexedid"] is int
                  ? activeChannel["lastindexedid"] as int
                  : (int.tryParse(activeChannel["lastindexedid"]?.toString() ?? '') ?? 0);
              final int totalNow = activeChannel.containsKey("lastmsgid")
                  ? (int.tryParse(activeChannel["lastmsgid"].toString()) ?? 0)
                  : 0;
              final double speedVal = batchThroughput ??
                  (indexingSpeedHistory.isNotEmpty ? indexingSpeedHistory.last : 0.0);
              analytics.log(
                'Crawler',
                'Info',
                '$activeTitle: $indexedNow/$totalNow ($pct%), ${speedVal.toStringAsFixed(1)} msg/s, $pendingRelationsCount rels queued, $pendingAvatarsCount avatars queued',
              );
            }
            if (pct != _lastNotifiedPct ||
                now.difference(_lastNotifiedAt).inMilliseconds >= 1000) {
              _lastNotifiedPct = pct;
              _lastNotifiedAt = now;
              unawaited(
                showProgressNotification(
                  pct,
                  activeChannel["title"]?.toString() ?? "Channel",
                ),
              );
            }
            _notifyThrottled();
          }
          await Future.delayed(Duration(milliseconds: _batchDelayMs));
        } else if (update != null && update["@type"] == "error") {
          final String activeTitle = activeChannel["title"]?.toString() ?? "Channel";
          analytics.log(
            'Crawler',
            'Error',
            'GetChatHistory($activeTitle) error ${update["code"]}: ${update["message"]}',
          );
          final int? waitSec = _parseFloodWaitSeconds(update);
          if (waitSec != null) {
            _batchDelayMs = (_batchDelayMs + 80).clamp(120, 600);
            analytics.log(
              'TDLib',
              'Warn',
              'Adaptive batch pacing increased to ${_batchDelayMs}ms',
            );
            analytics.log('TDLib', 'Warn', 'Rate limit hit: waiting ${waitSec + 1}s');
            await Future.delayed(Duration(seconds: waitSec + 1));
          } else if (update["code"] == 400 &&
              (update["message"]?.toString().toLowerCase().contains('chat not found') ?? false) &&
              consecutiveErrors < 2) {
            consecutiveErrors++;
            await _ensureChatLoadedInTdlib(activeChannel);
            continue;
          } else {
            consecutiveErrors++;
            if (consecutiveErrors >= 3) {
              analytics.log(
                'Crawler',
                'Error',
                'Stopping $activeTitle after 3 consecutive errors: ${update["message"]}',
              );
              final Map? nextChannel = _popNextUndoneQueuedChannel();
              if (nextChannel != null) {
                final String nextKey = nextChannel["id"].toString();
                addedIndexes.putIfAbsent(nextKey, () => nextChannel);
                activeIndexingChannelId = nextKey;
                isIndexing = true;
                analytics.log(
                  'Crawler',
                  'Info',
                  'Advancing queue to ${nextChannel["title"] ?? nextKey} ($nextKey) (${channelQueue.length} remaining)',
                );
                notifyListeners();
              } else {
                pauseIndexing();
              }
              consecutiveErrors = 0;
              networkBackoffStep = 0;
              lastProgressLogAt = DateTime.fromMillisecondsSinceEpoch(0);
            } else {
              await Future.delayed(const Duration(milliseconds: 200));
            }
          }
        } else if (update == null) {
          final String activeTitle = activeChannel["title"]?.toString() ?? "Channel";
          analytics.log(
            'Crawler',
            'Warn',
            'GetChatHistory($activeTitle) timed out (attempt ${consecutiveErrors + 1}/3)',
          );
          consecutiveErrors++;
          if (consecutiveErrors >= 3) {
            final Map? nextChannel = _popNextUndoneQueuedChannel();
            if (nextChannel != null) {
              analytics.log(
                'Crawler',
                'Error',
                'Stopping $activeTitle after 3 consecutive timeouts',
              );
              final String nextKey = nextChannel["id"].toString();
              addedIndexes.putIfAbsent(nextKey, () => nextChannel);
              activeIndexingChannelId = nextKey;
              isIndexing = true;
              analytics.log(
                'Crawler',
                'Info',
                'Advancing queue to ${nextChannel["title"] ?? nextKey} ($nextKey) (${channelQueue.length} remaining)',
              );
              consecutiveErrors = 0;
              networkBackoffStep = 0;
              lastProgressLogAt = DateTime.fromMillisecondsSinceEpoch(0);
              notifyListeners();
            } else {
              const List<int> backoffSeconds = <int>[15, 30, 60];
              final int waitSec = backoffSeconds[
                  networkBackoffStep.clamp(0, backoffSeconds.length - 1)];
              if (networkBackoffStep < backoffSeconds.length - 1) {
                networkBackoffStep++;
              }
              indexingPauseReason = 'network_backoff';
              analytics.log(
                'Crawler',
                'Warn',
                'Network timeout on $activeTitle; backing off ${waitSec}s before retry',
              );
              await backgroundService.updateNotification(
                title: 'TGCrawl Indexing',
                content: 'Network timeout — retrying in ${waitSec}s',
              );
              _notifyThrottled();
              consecutiveErrors = 0;
              for (int i = 0; i < waitSec && !_disposed && isIndexing; i++) {
                await Future.delayed(const Duration(seconds: 1));
              }
            }
          } else {
            await Future.delayed(const Duration(milliseconds: 200));
          }
        } else {
          await Future.delayed(const Duration(milliseconds: 200));
        }
      } else {
        await Future.delayed(const Duration(milliseconds: 100));
      }
    }
  }

  resolveRelations() async {
    bool dirty = false;
    while (!_disposed) {
      while (unresolvedRelations.isNotEmpty && _inFlightRelations.length < 4) {
        final String relId = unresolvedRelations.removeAt(0).toString();
        if (_inFlightRelations.contains(relId) || _failedRelations.contains(relId)) {
          continue;
        }
        if (knownChannels.containsKey(relId) &&
            knownChannels[relId] is Map &&
            knownChannels[relId].containsKey("title") &&
            knownChannels[relId].containsKey("id")) {
          continue;
        }
        dirty = true;
        _inFlightRelations.add(relId);
        if (!isIndexing) {
          indexingStatus = "resolving_related_channel";
        }
        _notifyThrottled();
        unawaited(_resolveSingleRelation(relId));
      }

      if (unresolvedRelations.isEmpty && _inFlightRelations.isEmpty && dirty) {
        dirty = false;
        await saveAll();
        if (isAppInBackground) {
          _graphDirtyInBackground = true;
        } else {
          createGraph();
        }
      }

      await Future.delayed(const Duration(milliseconds: 50));
    }
  }

  Future<void> _resolveSingleRelation(String id) async {
    bool shouldRequeue = false;
    try {
      final int? chatId = int.tryParse(id);
      if (chatId == null) {
        _failedRelations.add(id);
        return;
      }

      final Map<String, dynamic>? update = await _sendAndWait(
        td_api.GetChat(chatId: chatId),
      );
      if (_disposed) return;

      if (update == null) {
        final int attempts = (_relationRetryCounts[id] ?? 0) + 1;
        _relationRetryCounts[id] = attempts;
        if (attempts < 3) {
          await Future.delayed(const Duration(seconds: 2));
          if (!_disposed) {
            shouldRequeue = true;
          }
        } else {
          analytics.log('TDLib', 'Warn', 'GetChat($id) timed out after 3 attempts; skipping relation');
          _failedRelations.add(id);
          _relationRetryCounts.remove(id);
        }
        return;
      }

      if (update["@type"] == "error") {
        final int? waitSec = _parseFloodWaitSeconds(update);
        if (waitSec != null) {
          analytics.log(
            'TDLib',
            'Warn',
            'Rate limit hit resolving $id: waiting ${waitSec + 1}s',
          );
          await Future.delayed(Duration(seconds: waitSec + 1));
          if (!_disposed) {
            shouldRequeue = true;
          }
        } else {
          analytics.log(
            'TDLib',
            'Warn',
            'GetChat($id) permanent error ${update["code"]}: ${update["message"]}',
          );
          _failedRelations.add(id);
          _relationRetryCounts.remove(id);
        }
        return;
      }

      if (update["@type"] == "chat") {
        _relationRetryCounts.remove(id);
        final String key = update["id"].toString();
        if (!knownChannels.containsKey(key) || knownChannels[key] is! Map) {
          knownChannels[key] = <String, dynamic>{};
        }
        knownChannels[key]["id"] = update["id"];
        knownChannels[key]["title"] = update["title"];
        final dynamic type = update["type"];
        final dynamic supergroupId = type is Map ? type["supergroup_id"] : null;
        if (supergroupId != null) {
          knownChannels[key]["supergroupid"] = supergroupId;
        }
        if (type is Map && type.containsKey("is_channel")) {
          knownChannels[key]["is_channel"] = type["is_channel"] == true;
        }
        if (!hasValidPic(knownChannels[key]["picfile"])) {
          knownChannels[key]["picfile"] = "NOPIC";
        }

        final dynamic photo = update["photo"];
        int? avatarFileId;
        if (photo is Map) {
          final dynamic big = photo["big"];
          final dynamic small = photo["small"];
          final dynamic rawId = (big is Map && big["id"] != null)
              ? big["id"]
              : (small is Map ? small["id"] : null);
          avatarFileId = rawId is int ? rawId : int.tryParse(rawId?.toString() ?? '');
        }
        if (avatarFileId != null && !_queuedOrInFlightAvatars.contains(key)) {
          _queuedOrInFlightAvatars.add(key);
          _avatarDownloadQueue.add((channelId: key, fileId: avatarFileId));
        }

        if (supergroupId != null) {
          await getRelatedUsernameAndSubs(supergroupId, update["id"]);
        }

        final Map<dynamic, dynamic>? resolved =
            knownChannels[key] is Map ? knownChannels[key] as Map : null;
        if (resolved != null) {
          _tryAutoQueueDiscoveredChannel(
            key,
            resolved,
            isChannelHint: type is Map && type["is_channel"] == true,
          );
        }

        _scheduleGraphRebuild();
        _notifyThrottled();
      }
    } finally {
      _inFlightRelations.remove(id);
      if (shouldRequeue &&
          !_disposed &&
          !_failedRelations.contains(id) &&
          !unresolvedRelations.contains(id)) {
        unresolvedRelations.add(id);
      }
    }
  }

  Future<void> _runAvatarDownloadPool() async {
    while (!_disposed) {
      while (_avatarDownloadQueue.isNotEmpty && _inFlightAvatarDownloads < 2) {
        final ({String channelId, int fileId}) job = _avatarDownloadQueue.removeAt(0);
        _inFlightAvatarDownloads++;
        unawaited(_downloadSingleAvatar(job));
      }
      await Future.delayed(const Duration(milliseconds: 100));
    }
  }

  Future<void> _downloadSingleAvatar(({String channelId, int fileId}) job) async {
    try {
      final String path = await getPic(job.fileId, priority: 8);
      if (_disposed) return;
      if (path != "NOPIC" && path.isNotEmpty) {
        _picExistsCache[path] = true;
        if (knownChannels[job.channelId] is Map) {
          knownChannels[job.channelId]["picfile"] = path;
        }
        if (addedIndexes[job.channelId] is Map) {
          addedIndexes[job.channelId]["picfile"] = path;
        }
        _scheduleGraphRebuild();
        _notifyThrottled();
      }
    } catch (_) {
    } finally {
      _inFlightAvatarDownloads--;
      _queuedOrInFlightAvatars.remove(job.channelId);
    }
  }

  dynamic _deepSanitize(dynamic value) {
    if (value == null || value is bool || value is int || value is double || value is String) {
      return value;
    }
    if (value is Map) {
      final Map<String, dynamic> copy = <String, dynamic>{};
      final List<MapEntry<dynamic, dynamic>> entries = value.entries.toList();
      for (final MapEntry<dynamic, dynamic> entry in entries) {
        copy[entry.key.toString()] = _deepSanitize(entry.value);
      }
      return copy;
    }
    if (value is Iterable) {
      final List<dynamic> items = value.toList();
      return items.map(_deepSanitize).toList();
    }
    return value.toString();
  }

  Future<void> saveAll() async {
    if (_saveInProgress) return;
    _saveInProgress = true;
    try {
      analytics.log('Storage', 'Info', 'Saving state');

      final Map<dynamic, dynamic>? active = activeIndexingChannel;
      if (active != null && active["id"] != null) {
        addedIndexes[active["id"].toString()] = active;
      }
      if (currentChannel.isNotEmpty && currentChannel["id"] != null) {
        addedIndexes[currentChannel["id"].toString()] = currentChannel;
      }

      try {
        final SharedPreferences prefs = _prefs ?? await SharedPreferences.getInstance();
        _prefs = prefs;
        await prefs.setInt("totalIndexed", totalIndexed);
        await prefs.setInt("totalReposts", totalReposts);
        await prefs.setInt("totalRelations", totalRelations);
        await prefs.setBool("crowdsource", crowdsource);
        await prefs.setString("language", locale);
        await prefs.setBool("systemLanguage", systemLanguage);
        await prefs.setInt("autoSaveSeconds", autoSaveSeconds);
        await prefs.setInt("messageBatchSize", messageBatchSize.clamp(1, 100));
      } catch (e) {
        analytics.log('Storage', 'Error', 'Failed saving prefs: $e');
      }

      if (Hive.isBoxOpen('storage')) {
        final Box storageBox = Hive.box('storage');
        try {
          final dynamic sanitizedIndexes = _deepSanitize(addedIndexes);
          await storageBox.put('addedIndexes', sanitizedIndexes).timeout(const Duration(seconds: 5));
        } catch (e) {
          analytics.log('Storage', 'Error', 'Failed saving addedIndexes: $e');
        }
        try {
          final dynamic sanitizedKnown = _deepSanitize(knownChannels);
          await storageBox.put('knownChannels', sanitizedKnown).timeout(const Duration(seconds: 5));
        } catch (e) {
          analytics.log('Storage', 'Error', 'Failed saving knownChannels: $e');
        }
        try {
          final List<String> queuedIds = channelQueue
              .map((c) => c['id']?.toString())
              .whereType<String>()
              .toList();
          await storageBox.put('channelQueue', queuedIds).timeout(const Duration(seconds: 5));
        } catch (e) {
          analytics.log('Storage', 'Error', 'Failed saving channelQueue: $e');
        }
      }
      analytics.log(
        'Storage',
        'Info',
        'Saved ${addedIndexes.length} indexes, ${knownChannels.length} known channels',
      );
    } finally {
      _saveInProgress = false;
    }
  }

  void autoSave() {
    _autoSaveTimer?.cancel();
    _autoSaveTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (_disposed || !isIndexing || isAutoSaving) return;
      if (!DateTime.now().isAfter(nextAutoSave)) return;

      isAutoSaving = true;
      indexingStatus = "saving";
      _notifyThrottled();
      try {
        await saveAll().timeout(const Duration(seconds: 10));
      } catch (e) {
        analytics.log('Storage', 'Error', 'Auto-save failed: $e');
      } finally {
        nextAutoSave = DateTime.now().add(Duration(seconds: autoSaveSeconds));
        isAutoSaving = false;
        if (isIndexing) {
          indexingStatus = "reading_channel";
        }
        _notifyThrottled();
      }
    });
  }

  void _scheduleGraphRebuild() {
    if (isAppInBackground) {
      _graphDirtyInBackground = true;
      return;
    }
    if (_graphRebuildDebounce?.isActive ?? false) return;
    _graphRebuildDebounce = Timer(const Duration(seconds: 2), () {
      if (!_disposed) {
        if (isAppInBackground) {
          _graphDirtyInBackground = true;
          return;
        }
        createGraph();
      }
    });
  }

  int _extractRepostCount(dynamic relValue) {
    if (relValue is int) return relValue > 0 ? relValue : 1;
    if (relValue is num) return relValue.toInt() > 0 ? relValue.toInt() : 1;
    if (relValue is Map) {
      final dynamic raw = relValue['reposts'];
      if (raw is int) return raw > 0 ? raw : 1;
      if (raw is num) return raw.toInt() > 0 ? raw.toInt() : 1;
      final int? parsed = int.tryParse(raw?.toString() ?? '');
      if (parsed != null && parsed > 0) return parsed;
    }
    return 1;
  }

  void createGraph() {
    final Map<String, GraphNode> nodeMap = <String, GraphNode>{};
    final List<GraphEdge> edges = <GraphEdge>[];
    final Map<String, int> relatedRepostTotals = <String, int>{};
    final Map<String, bool> newPairs = <String, bool>{};

    ({String title, String? username, String? picfile}) resolveMeta(
      String id, [
      Map<dynamic, dynamic>? preferred,
    ]) {
      final Map<dynamic, dynamic>? meta = preferred ??
          (addedIndexes[id] is Map
              ? addedIndexes[id] as Map
              : (knownChannels[id] is Map ? knownChannels[id] as Map : null));
      final String rawTitle = meta?['title']?.toString().trim() ?? '';
      final String title = rawTitle.isNotEmpty ? rawTitle : 'Channel $id';
      final String rawUser = meta?['username']?.toString().trim() ?? '';
      final String? username =
          (rawUser.isNotEmpty && rawUser != 'deleted') ? '@$rawUser' : null;
      final dynamic pic = meta?['picfile'];
      final String? picfile = hasValidPic(pic) ? pic.toString() : null;
      return (title: title, username: username, picfile: picfile);
    }

    for (final MapEntry<dynamic, dynamic> entry in addedIndexes.entries) {
      final String channelId = entry.key.toString();
      if (channelId.isEmpty) continue;

      final Map<dynamic, dynamic>? channelMap =
          entry.value is Map ? entry.value as Map : null;
      final Map<dynamic, dynamic>? relations =
          channelMap != null && channelMap['relations'] is Map
              ? channelMap['relations'] as Map
              : null;
      final int relationsCount = relations?.length ?? 0;

      final meta = resolveMeta(channelId, channelMap);
      nodeMap[channelId] = GraphNode(
        id: channelId,
        label: meta.title,
        subtitle: meta.username,
        isHub: true,
        radius: 22.0 + (math.log(1 + relationsCount) * 3.0).clamp(0.0, 14.0),
        weight: relationsCount.toDouble() + 1.0,
        imagePath: meta.picfile,
      );

      if (relations != null) {
        for (final MapEntry<dynamic, dynamic> relEntry in relations.entries) {
          final String relId = relEntry.key.toString();
          if (relId.isEmpty || relId == channelId) continue;

          final int repostCount = _extractRepostCount(relEntry.value);
          edges.add(
            GraphEdge(
              sourceId: channelId,
              targetId: relId,
              weight: repostCount.toDouble(),
              directed: true,
            ),
          );
          relatedRepostTotals[relId] =
              (relatedRepostTotals[relId] ?? 0) + repostCount;

          final String pairKey = channelId.compareTo(relId) <= 0
              ? '$channelId|$relId'
              : '$relId|$channelId';
          newPairs[pairKey] = true;
        }
      }
    }

    for (final MapEntry<String, int> relEntry in relatedRepostTotals.entries) {
      final String relId = relEntry.key;
      if (nodeMap.containsKey(relId)) continue;

      final int repostCount = relEntry.value;
      final meta = resolveMeta(relId);
      nodeMap[relId] = GraphNode(
        id: relId,
        label: meta.title,
        subtitle: meta.username,
        isHub: addedIndexes.containsKey(relId),
        radius: 13.0 + (math.log(1 + repostCount) * 2.5).clamp(0.0, 10.0),
        weight: repostCount.toDouble(),
        imagePath: meta.picfile,
      );
    }

    graphModel = GraphData(
      nodes: nodeMap.values.toList(growable: false),
      edges: edges,
    );
    graphVersion++;
    graph = Graph();
    graphPairs = newPairs;
    graphDone
      ..clear()
      ..addAll(nodeMap.keys);
    graphTotal
      ..clear()
      ..addAll(nodeMap.keys);
    graphConnections.clear();
    graphConstructed = true;
    notifyListeners();
  }

  void buildEdge(from, to, {Color? edgeColor}) {
    final Color color = edgeColor ?? const Color(0xFF0088CC);
    graph.addEdge(
      Node.Id(from),
      Node.Id(to),
      paint: Paint()
        ..strokeWidth = 0.1
        ..color = color
        ..strokeCap = StrokeCap.round,
    );
  }

  Future<void> iterateConnections() async {}

  addRelationToChannel(channelID, relatedChannelID, message) async {
    final String channelKey = channelID.toString();
    final Map<dynamic, dynamic> targetChannel =
        (addedIndexes[channelKey] is Map) ? addedIndexes[channelKey] as Map : currentChannel;

    if (!targetChannel.containsKey("reposts")) {
      targetChannel["reposts"] = 1;
    } else {
      targetChannel["reposts"] = (targetChannel["reposts"] as int) + 1;
    }
    if (!targetChannel.containsKey("relations") || targetChannel["relations"] is! Map) {
      targetChannel["relations"] = <String, dynamic>{};
    }
    final String relKey = relatedChannelID.toString();
    if (targetChannel["relations"].containsKey(relKey)) {
      targetChannel["relations"][relKey]["firstrepost"] = message["date"];
      targetChannel["relations"][relKey]["reposts"] =
          ((targetChannel["relations"][relKey]["reposts"] as int?) ?? 0) + 1;
    } else {
      totalRelations++;
      targetChannel["relations"][relKey] = <String, dynamic>{
        "lastrepost": message["date"],
        "reposts": 1,
      };
      if (!knownChannels.containsKey(relKey) &&
          !_inFlightRelations.contains(relKey) &&
          !_failedRelations.contains(relKey) &&
          !unresolvedRelations.contains(relKey)) {
        unresolvedRelations.add(relKey);
      }
    }
    if (autoIndexDiscovered && knownChannels[relKey] is Map) {
      _tryAutoQueueDiscoveredChannel(
        relKey,
        knownChannels[relKey] as Map,
      );
    }
    addedIndexes[channelKey] = targetChannel;
    _scheduleGraphRebuild();
  }

  getUsernameAndSubs(superID, {Map<dynamic, dynamic>? targetChannel}) async {
    final Map<String, dynamic>? update = await _sendAndWait(
      td_api.GetSupergroup(supergroupId: superID),
    );
    if (update != null && update["@type"] == "supergroup") {
      final Map<dynamic, dynamic> target = targetChannel ?? currentChannel;
      final String? extracted = _extractUsername(update["usernames"]);
      if (extracted != null) {
        target["username"] = extracted;
      }
      target["subs"] = update["member_count"];
      notifyListeners();
    }
  }

  getRelatedUsernameAndSubs(superID, relationID) async {
    Map<String, dynamic>? update = await _sendAndWait(
      td_api.GetSupergroup(supergroupId: superID),
    );
    if (update != null && update["@type"] == "error") {
      final int? waitSec = _parseFloodWaitSeconds(update);
      if (waitSec != null && !_disposed) {
        analytics.log('TDLib', 'Warn', 'Rate limit hit on GetSupergroup: waiting ${waitSec + 1}s');
        await Future.delayed(Duration(seconds: waitSec + 1));
        if (_disposed) return;
        update = await _sendAndWait(
          td_api.GetSupergroup(supergroupId: superID),
        );
      }
      if (update != null && update["@type"] == "error") {
        analytics.log(
          'TDLib',
          'Warn',
          'GetSupergroup($superID) permanent error for relation $relationID: ${update["code"]}: ${update["message"]}',
        );
      }
    }
    final String key = relationID.toString();
    if (update != null && update["@type"] == "supergroup") {
      if (knownChannels[key] is! Map) {
        knownChannels[key] = <String, dynamic>{};
      }
      final String? extracted = _extractUsername(update["usernames"]);
      knownChannels[key]["username"] = extracted ?? "deleted";
      knownChannels[key]["subs"] = update["member_count"];
      _notifyThrottled();
    }
  }

  retreiveFullRelatedChannelInfo(id) async {
    if (id == null) return;
    await _resolveSingleRelation(id.toString());
  }

  retreiveFullChannelInfo(id, {Map<dynamic, dynamic>? targetChannel}) async {
    loadingChannelData = true;
    try {
      final int? chatId = id is int ? id : int.tryParse(id.toString());
      if (chatId == null) return;
      final Map<String, dynamic>? update = await _sendAndWait(
        td_api.GetChat(chatId: chatId),
      );
      if (update != null && update["@type"] == "chat") {
        final String key = chatId.toString();
        final Map<dynamic, dynamic> target = targetChannel ??
            (addedIndexes[key] is Map ? addedIndexes[key] as Map : currentChannel);
        final dynamic type = update["type"];
        final dynamic supergroupId = type is Map ? type["supergroup_id"] : null;
        if (supergroupId != null) {
          target["supergroupid"] = supergroupId;
        }
        final dynamic lastMsg = update["last_message"];
        if (lastMsg is Map && lastMsg["id"] != null) {
          await getLastMessage(chatId, lastMsg["id"], targetChannel: target);
        }
        if (supergroupId != null) {
          await getUsernameAndSubs(supergroupId, targetChannel: target);
        }
        await updateIndexedChannels(key, target);
      }
    } finally {
      loadingChannelData = false;
      notifyListeners();
    }
  }

  updateIndexedChannels(channelID, Map channelData) async {
    addedIndexes[channelID.toString()] = channelData;
    _scheduleQueueSave();
  }

  void _scheduleQueueSave() {
    _queueSaveDebounce?.cancel();
    _queueSaveDebounce = Timer(const Duration(milliseconds: 300), () {
      if (_disposed) return;
      if (_saveInProgress) {
        _scheduleQueueSave();
        return;
      }
      unawaited(saveAll());
    });
  }

  int queuePosition(dynamic id) {
    if (id == null) return -1;
    final String key = id.toString();
    final int index =
        channelQueue.indexWhere((c) => c['id']?.toString() == key);
    return index >= 0 ? index + 1 : -1;
  }

  void reorderQueue(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= channelQueue.length) return;
    if (newIndex > oldIndex) newIndex--;
    if (newIndex < 0 ||
        newIndex >= channelQueue.length ||
        newIndex == oldIndex) {
      return;
    }
    final Map item = channelQueue.removeAt(oldIndex);
    channelQueue.insert(newIndex, item);
    _scheduleQueueSave();
    final String title =
        item['title']?.toString() ?? item['id']?.toString() ?? 'Channel';
    analytics.log(
      'Queue',
      'Info',
      'Reordered $title from #${oldIndex + 1} to #${newIndex + 1}',
    );
    notifyListeners();
  }

  void removeFromQueue(dynamic id) {
    if (id == null) return;
    final String key = id.toString();
    final int index =
        channelQueue.indexWhere((c) => c['id']?.toString() == key);
    if (index < 0) return;
    final Map removed = channelQueue.removeAt(index);
    _scheduleQueueSave();
    final String title = removed['title']?.toString() ?? key;
    analytics.log(
      'Queue',
      'Info',
      'Removed $title ($key) from queue (${channelQueue.length} remaining)',
    );
    notifyListeners();
  }

  void clearQueue() {
    if (channelQueue.isEmpty) return;
    final int count = channelQueue.length;
    channelQueue.clear();
    _scheduleQueueSave();
    analytics.log(
      'Queue',
      'Info',
      'Cleared $count queued channel${count == 1 ? '' : 's'}',
    );
    notifyListeners();
  }

  void enqueueChannel(Map channelData) {
    final dynamic id = channelData["id"];
    if (id == null) return;
    final String key = id.toString();
    final String title = channelData["title"]?.toString() ?? key;
    addedIndexes.putIfAbsent(key, () => channelData);

    final Map<dynamic, dynamic>? active = activeIndexingChannel;
    if (!isIndexing && (active == null || active["isDone"] == true)) {
      activeIndexingChannelId = key;
      if (currentChannel.isEmpty) {
        currentChannel = channelData;
      }
      indexingPauseReason = null;
      isIndexing = true;
      analytics.log(
        'Crawler',
        'Info',
        'Enqueue starting $title ($key) immediately (lastindexed=${channelData["lastindexed"] ?? 0})',
      );
    } else if (activeIndexingChannelId != key) {
      bool alreadyInQueue = channelQueue.any((c) => c["id"]?.toString() == key);
      if (!alreadyInQueue) {
        channelQueue.add(channelData);
        analytics.log(
          'Crawler',
          'Info',
          'Queued $title ($key) at position ${channelQueue.length}',
        );
        _scheduleQueueSave();
      }
    }
    notifyListeners();
  }

  Future<void> fetchSubscribedChannels() async {
    if (loadingSubscribed || !isLoggedIn) return;
    loadingSubscribed = true;
    notifyListeners();

    final List<Map<String, dynamic>> discovered = <Map<String, dynamic>>[];
    try {
      final Map<String, dynamic>? chatsUpdate = await _sendAndWait(
        const td_api.GetChats(limit: 100),
        timeout: const Duration(seconds: 8),
      );
      List<dynamic> chatIds = <dynamic>[];
      if (chatsUpdate != null && chatsUpdate["@type"] == "chats") {
        final dynamic rawIds = chatsUpdate["chat_ids"];
        if (rawIds is List) {
          chatIds = rawIds;
        }
      }

      for (final dynamic rawId in chatIds) {
        if (rawId is! int) continue;
        final Map<String, dynamic>? update = await _sendAndWait(
          td_api.GetChat(chatId: rawId),
          timeout: const Duration(seconds: 4),
        );
        if (update != null && update["@type"] == "chat" && update["id"] == rawId) {
          final dynamic type = update["type"];
          if (type is Map &&
              type["@type"] == "chatTypeSupergroup" &&
              type["is_channel"] == true) {
            String picFile = "NOPIC";
            final dynamic photo = update["photo"];
            if (photo is Map) {
              final dynamic small = photo["small"];
              final dynamic big = photo["big"];
              final dynamic localSmall = small is Map ? small["local"] : null;
              final dynamic localBig = big is Map ? big["local"] : null;
              final dynamic smallPath = localSmall is Map ? localSmall["path"] : null;
              final dynamic bigPath = localBig is Map ? localBig["path"] : null;
              if (hasValidPic(bigPath)) {
                picFile = bigPath as String;
              } else if (hasValidPic(smallPath)) {
                picFile = smallPath as String;
              } else if (big is Map && big["id"] != null) {
                picFile = await getPic(big["id"]);
              } else if (small is Map && small["id"] != null) {
                picFile = await getPic(small["id"]);
              }
            }
            discovered.add(<String, dynamic>{
              "id": update["id"],
              "title": update["title"]?.toString() ?? "Channel",
              "supergroupid": type["supergroup_id"],
              "picfile": picFile,
              "isIndexed": addedIndexes.containsKey(update["id"].toString()),
            });
          }
        }
      }
      subscribedChannels = discovered;
      analytics.log('Discovery', 'Info', 'Found ${discovered.length} subscribed channels');
    } catch (e) {
      analytics.log('Discovery', 'Error', 'Failed to fetch subscribed channels: $e');
    } finally {
      loadingSubscribed = false;
      notifyListeners();
    }
  }

  void enqueueChannelFromMap(Map<String, dynamic> ch) {
    final dynamic id = ch["id"];
    if (id == null) return;
    final String key = id.toString();

    final Map<dynamic, dynamic> channelEntry;
    if (addedIndexes.containsKey(key) && addedIndexes[key] is Map) {
      channelEntry = addedIndexes[key] as Map;
    } else {
      channelEntry = Map<String, dynamic>.from(ch);
      addedIndexes[key] = channelEntry;
      _scheduleQueueSave();
      filterIndexedChannels();
    }

    for (final Map<String, dynamic> item in subscribedChannels) {
      if (item["id"].toString() == key) {
        item["isIndexed"] = true;
      }
    }

    enqueueChannel(channelEntry);
    if (!channelEntry.containsKey("lastmsgid")) {
      retreiveFullChannelInfo(id, targetChannel: channelEntry);
    }
    analytics.log(
      'Crawler',
      'Info',
      'Enqueued channel ${channelEntry["title"] ?? key} ($key)',
    );
  }

  deleteIndexedChannel(channelID) async {
    final String key = channelID.toString();
    addedIndexes.remove(key);
    channelQueue.removeWhere((c) => c['id']?.toString() == key);
    if (activeIndexingChannelId == key) {
      pauseIndexing();
      activeIndexingChannelId = null;
    }
    _scheduleQueueSave();
    filterIndexedChannels();
    createGraph();
  }

  readIndexedChannels() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    var storageBox = Hive.box('storage');

    // Migration logic
    if (prefs.containsKey("addedIndexes")) {
      Map migratedAdded = await jsonDecode(prefs.getString("addedIndexes") ?? "{}");
      await storageBox.put('addedIndexes', migratedAdded);
      await prefs.remove("addedIndexes");
    }
    if (prefs.containsKey("knownChannels")) {
      Map migratedKnown = await jsonDecode(prefs.getString("knownChannels") ?? "{}");
      await storageBox.put('knownChannels', migratedKnown);
      await prefs.remove("knownChannels");
    }

    // Load from Hive
    addedIndexes = Map<dynamic, dynamic>.from(
      (storageBox.get('addedIndexes', defaultValue: {}) as Map),
    );
    knownChannels = Map<dynamic, dynamic>.from(
      (storageBox.get('knownChannels', defaultValue: {}) as Map),
    );

    final dynamic rawQueue = storageBox.get('channelQueue');
    if (rawQueue is List) {
      final Set<String> seen = channelQueue
          .map((c) => c['id']?.toString())
          .whereType<String>()
          .toSet();
      for (final dynamic rawId in rawQueue) {
        final String key = rawId?.toString() ?? '';
        if (key.isEmpty || seen.contains(key)) continue;
        final dynamic entry = addedIndexes[key];
        if (entry is Map && entry['isDone'] != true) {
          channelQueue.add(entry);
          seen.add(key);
        }
      }
      if (channelQueue.isNotEmpty) {
        analytics.log('Storage', 'Info', 'Restored ${channelQueue.length} queued channels');
      }
    }

    filterIndexedChannels();
  }

  checkFilter(key, channelData) {
    if (key.trim() == "") {
      return true;
    }
    if (channelData["id"].toString().contains(key)) {
      return true;
    }
    if (channelData["title"].toLowerCase().contains(
        key.toLowerCase().replaceAll("@", "").replaceAll("https://t.me/", ""))) {
      return true;
    }
    return false;
  }

  filterIndexedChannels() {
    String searchTerm = channelFilter.text;
    displayIndexes.clear();
    for (int i = 0; i < addedIndexes.length; i++) {
      if (checkFilter(searchTerm, addedIndexes[addedIndexes.keys.toList()[i]])) {
        displayIndexes.add(addedIndexes[addedIndexes.keys.toList()[i]]);
      }
    }
    notifyListeners();
  }

  searchChannel() async {
    if (channelSearch.text.length >= 5) {
      candidateChannel = {};
      loadingSearch = true;
      channelNotFound = true;
      notifyListeners();
      final String cleanedQuery = channelSearch.text
          .replaceAll("@", "")
          .replaceAll("https://t.me/", "")
          .trim();

      final Map<String, dynamic>? update = await _sendAndWait(
        td_api.SearchPublicChat(username: cleanedQuery),
        timeout: const Duration(seconds: 10),
      );

      if (update != null && update["@type"] == "chat") {
        final dynamic type = update["type"];
        if (type is Map && type["is_channel"] == true) {
          candidateChannel["title"] = update["title"];
          candidateChannel["id"] = update["id"];
          candidateChannel["username"] = cleanedQuery;
          final dynamic photo = update["photo"];
          if (photo == null) {
            candidateChannel["picfile"] = "NOPIC";
          } else if (photo is Map && photo["big"] is Map && photo["big"]["id"] != null) {
            candidateChannel["picfile"] = await getPic(photo["big"]["id"]);
          } else if (photo is Map && photo["small"] is Map && photo["small"]["id"] != null) {
            candidateChannel["picfile"] = await getPic(photo["small"]["id"]);
          } else {
            candidateChannel["picfile"] = "NOPIC";
          }
          loadingSearch = false;
          channelNotFound = false;
          notifyListeners();
          return;
        }
      }

      candidateChannel = {};
      loadingSearch = false;
      channelNotFound = true;
      notifyListeners();
    }
  }

  handleLoggedIn() async {
    final Map<String, dynamic>? update = await _sendAndWait(
      const td_api.GetMe(),
      timeout: const Duration(seconds: 12),
    );
    if (update != null && update["@type"] == "user") {
      userData = update;
      final String firstName = update["first_name"]?.toString() ?? '';
      final String lastName = update["last_name"]?.toString() ?? '';
      final String fullName = '$firstName $lastName'.trim();
      final String displayName = fullName.isNotEmpty ? fullName : 'user ${update["id"]}';
      analytics.log('TDLib', 'Info', 'Logged in as $displayName (${update["id"]})');
      final dynamic profilePhoto = update["profile_photo"];
      if (profilePhoto == null) {
        userPic = "NOPIC";
      } else if (profilePhoto is Map &&
          profilePhoto["big"] is Map &&
          profilePhoto["big"]["id"] != null) {
        userPic = await getPic(profilePhoto["big"]["id"]);
      } else if (profilePhoto is Map &&
          profilePhoto["small"] is Map &&
          profilePhoto["small"]["id"] != null) {
        userPic = await getPic(profilePhoto["small"]["id"]);
      } else {
        userPic = "NOPIC";
      }
      notifyListeners();
    } else {
      analytics.log('TDLib', 'Warn', 'GetMe did not return user profile');
    }

    createGraph();

    if (!_postLoginStarted) {
      _postLoginStarted = true;
      getIndexing();
      resolveRelations();
      _runAvatarDownloadPool();
      autoSave();
    }
  }

  _panic() async {
    await Fluttertoast.showToast(
      msg: "Fatal TDLib error, open the app again please.",
      toastLength: Toast.LENGTH_LONG,
      gravity: ToastGravity.BOTTOM,
    );
    exit(0);
  }

  Future<void> launch() async {
    _prefs = await SharedPreferences.getInstance();
    final tdlibPath =
        (Platform.isAndroid || Platform.isLinux || Platform.isWindows) ? 'libtdjson.so' : null;
    await TdPlugin.initialize(tdlibPath);
    _clientId = tdCreate();
    TdPlugin.instance.removeLogMessageCallback();
    _startTdPump();
    tdSend(_clientId, const td_api.GetAuthorizationState());
  }

  doCodeLogin() {
    loginState = 0.0;
    notifyListeners();
    tdSend(_clientId, td_api.CheckAuthenticationCode(
      code: code.text,
    ));
  }

  doNumberLogin() {
    loginState = 0.0;
    notifyListeners();
    tdSend(
      _clientId,
      td_api.SetAuthenticationPhoneNumber(
        phoneNumber: number.text,
        settings: td_api.PhoneNumberAuthenticationSettings(
          allowFlashCall: false,
          allowMissedCall: false,
          isCurrentPhoneNumber: true,
          allowSmsRetrieverApi: true,
          authenticationTokens: ["Test"],
        ),
      ),
    );
  }

  doPwdLogin() {
    loginState = 0.0;
    notifyListeners();
    tdSend(_clientId, td_api.CheckAuthenticationPassword(
      password: password.text,
    ));
  }

  void goBackToPhoneStage() {
    isWaitingNumber = true;
    isWaitingCode = false;
    isWaitingPassword = false;
    loginState = 0.25;
    code.clear();
    password.clear();
    status = '';
    analytics.log('Auth', 'Info', 'Returned to phone number entry');
    notifyListeners();
  }

  readChannel(id) {
    status = "Attempting to read channel";
    notifyListeners();
    tdSend(
      _clientId,
      td_api.GetMessages(
        chatId: id,
        messageIds: [0, 1, 2, 3, 4, 5],
      ),
    );
  }
}
