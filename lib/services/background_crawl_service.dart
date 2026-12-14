import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Background isolate entry point for the TGCrawl Android keep-alive service.
@pragma('vm:entry-point')
Future<void> tgcrawlBackgroundEntryPoint(ServiceInstance service) async {
  DartPluginRegistrant.ensureInitialized();

  service.on('stopService').listen((_) {
    service.stopSelf();
  });

  service.on('updateNotification').listen((Map<String, dynamic>? event) {
    if (service is AndroidServiceInstance && event != null) {
      final String title = (event['title'] as String?) ?? 'TGCrawl';
      final String content =
          (event['content'] as String?) ?? 'Indexing Telegram channels...';
      service.setForegroundNotificationInfo(
        title: title,
        content: content,
      );
    }
  });
}

/// Android foreground keep-alive wrapper around [FlutterBackgroundService] so
/// indexing continues when the user leaves the app.
class BackgroundCrawlService {
  BackgroundCrawlService({
    FlutterBackgroundService? service,
    FlutterLocalNotificationsPlugin? notificationsPlugin,
  })  : _service = service ?? FlutterBackgroundService(),
        _notificationsPlugin =
            notificationsPlugin ?? FlutterLocalNotificationsPlugin();

  static const String _notificationChannelId = 'tgcrawl_bg_service';
  static const String _notificationChannelName = 'Background Indexing Service';
  static const String _notificationChannelDescription =
      'Keeps Telegram channel indexing active in the background.';
  static const int _foregroundNotificationId = 888;

  final FlutterBackgroundService _service;
  final FlutterLocalNotificationsPlugin _notificationsPlugin;
  bool _initialized = false;

  /// Creates the foreground service notification channel and configures
  /// [FlutterBackgroundService].
  Future<void> init() async {
    if (_initialized) return;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      _initialized = true;
      return;
    }

    await _notificationsPlugin
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(
          const AndroidNotificationChannel(
            _notificationChannelId,
            _notificationChannelName,
            description: _notificationChannelDescription,
            importance: Importance.low,
            playSound: false,
            enableVibration: false,
            showBadge: false,
          ),
        );

    await _service.configure(
      androidConfiguration: AndroidConfiguration(
        onStart: tgcrawlBackgroundEntryPoint,
        autoStart: false,
        autoStartOnBoot: false,
        isForegroundMode: true,
        notificationChannelId: _notificationChannelId,
        foregroundServiceNotificationId: _foregroundNotificationId,
        initialNotificationTitle: 'TGCrawl',
        initialNotificationContent: 'Indexing Telegram channels...',
        foregroundServiceTypes: <AndroidForegroundType>[
          AndroidForegroundType.dataSync,
        ],
      ),
      iosConfiguration: IosConfiguration(
        autoStart: false,
        onForeground: tgcrawlBackgroundEntryPoint,
      ),
    );

    _initialized = true;
  }

  /// Returns whether the background keep-alive service is currently running.
  Future<bool> isRunning() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    return await _service.isRunning();
  }

  /// Starts the foreground keep-alive service if it is not already running and
  /// updates its notification text.
  Future<void> startKeepAlive({
    String title = 'TGCrawl',
    String content = 'Indexing in background...',
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    if (!_initialized) {
      await init();
    }

    final bool running = await _service.isRunning();
    if (!running) {
      await _service.startService();
      await Future.delayed(const Duration(milliseconds: 250));
    }

    _service.invoke('updateNotification', <String, dynamic>{
      'title': title,
      'content': content,
    });
  }

  /// Updates the foreground notification if the keep-alive service is running.
  Future<void> updateNotification({
    required String title,
    required String content,
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;

    if (await _service.isRunning()) {
      _service.invoke('updateNotification', <String, dynamic>{
        'title': title,
        'content': content,
      });
    }
  }

  /// Stops the foreground keep-alive service if it is currently running.
  Future<void> stopKeepAlive() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    if (!_initialized) return;

    try {
      if (await _service.isRunning()) {
        _service.invoke('stopService');
      }
    } catch (_) {}
  }
}
