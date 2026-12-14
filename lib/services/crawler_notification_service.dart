import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Encapsulates local notification management for Telegram channel indexing.
class CrawlerNotificationService {
  CrawlerNotificationService({FlutterLocalNotificationsPlugin? plugin})
      : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  static const int _progressNotificationId = 1001;
  static const String _indexingChannelId = 'tgcrawl_indexing_channel';
  static const String _indexingChannelName = 'Channel Indexing Progress';
  static const String _indexingChannelDescription =
      'Shows ongoing progress while indexing Telegram channels.';

  static const String _completeChannelId = 'tgcrawl_complete_channel';
  static const String _completeChannelName = 'Channel Indexing Complete';
  static const String _completeChannelDescription =
      'Notifies when Telegram channel indexing finishes.';

  final FlutterLocalNotificationsPlugin _plugin;
  bool _initialized = false;

  /// Initializes the local notifications plugin and ensures Android channels exist.
  Future<void> init() async {
    if (_initialized) return;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      _initialized = true;
      return;
    }

    const AndroidInitializationSettings androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');

    const InitializationSettings initSettings = InitializationSettings(
      android: androidSettings,
    );

    await _plugin.initialize(settings: initSettings);

    final AndroidFlutterLocalNotificationsPlugin? androidPlugin =
        _plugin.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();

    if (androidPlugin != null) {
      await androidPlugin.createNotificationChannel(
        const AndroidNotificationChannel(
          _indexingChannelId,
          _indexingChannelName,
          description: _indexingChannelDescription,
          importance: Importance.low,
          playSound: false,
          enableVibration: false,
          showBadge: false,
        ),
      );
      await androidPlugin.createNotificationChannel(
        const AndroidNotificationChannel(
          _completeChannelId,
          _completeChannelName,
          description: _completeChannelDescription,
          importance: Importance.high,
        ),
      );
    }

    _initialized = true;
  }

  /// Requests Android 13+ notification permission if applicable.
  Future<void> requestPermission() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;

    await _plugin
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.requestNotificationsPermission();
  }

  /// Displays or updates the ongoing indexing progress notification.
  Future<void> showIndexingProgress({
    required String channelTitle,
    required int progress,
    required int maxProgress,
    required String statusText,
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    if (!_initialized) {
      await init();
    }

    final bool indeterminate = maxProgress <= 0;
    final AndroidNotificationDetails androidDetails =
        AndroidNotificationDetails(
      _indexingChannelId,
      _indexingChannelName,
      channelDescription: _indexingChannelDescription,
      importance: Importance.low,
      priority: Priority.low,
      ongoing: true,
      autoCancel: false,
      onlyAlertOnce: true,
      showProgress: true,
      progress: indeterminate ? 0 : progress.clamp(0, maxProgress),
      maxProgress: indeterminate ? 0 : maxProgress,
      indeterminate: indeterminate,
    );

    await _plugin.show(
      id: _progressNotificationId,
      title: channelTitle,
      body: statusText,
      notificationDetails: NotificationDetails(android: androidDetails),
    );
  }

  /// Cancels the ongoing progress notification and shows a completion alert.
  Future<void> showIndexingComplete({
    required String channelTitle,
    required String summaryText,
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    if (!_initialized) {
      await init();
    }

    await cancelProgress();

    const AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
      _completeChannelId,
      _completeChannelName,
      channelDescription: _completeChannelDescription,
      importance: Importance.high,
      priority: Priority.high,
    );

    final int notificationId = 1002 + channelTitle.hashCode.abs() % 1000;
    await _plugin.show(
      id: notificationId,
      title: channelTitle,
      body: summaryText,
      notificationDetails: const NotificationDetails(android: androidDetails),
    );
  }

  /// Cancels the ongoing indexing progress notification.
  Future<void> cancelProgress() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    await _plugin.cancel(id: _progressNotificationId);
  }
}
