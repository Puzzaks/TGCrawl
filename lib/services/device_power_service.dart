import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Platform bridge for Android power state, battery optimization prompts,
/// partial wake locks, and pure-Dart indexing schedule window calculations.
class DevicePowerService {
  static const MethodChannel _channel =
      MethodChannel('page.puzzak.tgcrawl/power');

  static const int _minutesPerDay = 24 * 60;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Returns `true` if the device is currently charging or plugged in.
  /// Safely returns `true` on non-Android platforms or if the platform call fails.
  Future<bool> isCharging() async {
    if (!_isAndroid) return true;
    try {
      final result = await _channel.invokeMethod<bool>('isCharging');
      return result ?? true;
    } catch (_) {
      return true;
    }
  }

  /// Returns the current battery percentage (`0..100`), or `-1` on error or
  /// non-Android platforms.
  Future<int> batteryLevel() async {
    if (!_isAndroid) return -1;
    try {
      final result = await _channel.invokeMethod<int>('batteryLevel');
      return result ?? -1;
    } catch (_) {
      return -1;
    }
  }

  /// Returns `true` if the app is exempt from Android battery optimizations.
  /// Safely returns `true` on non-Android platforms or on error.
  Future<bool> isIgnoringBatteryOptimizations() async {
    if (!_isAndroid) return true;
    try {
      final result =
          await _channel.invokeMethod<bool>('isIgnoringBatteryOptimizations');
      return result ?? true;
    } catch (_) {
      return true;
    }
  }

  /// Opens the Android system dialog/settings to exempt the app from battery
  /// optimizations.
  Future<void> requestIgnoreBatteryOptimizations() async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('requestIgnoreBatteryOptimizations');
    } catch (_) {
      // Ignore platform errors.
    }
  }

  /// Acquires a partial wake lock on Android with a 5.5-hour safety timeout.
  Future<void> acquireWakeLock() async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<void>('acquireWakeLock');
    } catch (_) {
      // Ignore platform errors.
    }
  }

  /// Releases the partial wake lock on Android if held.
  Future<void> releaseWakeLock() async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<void>('releaseWakeLock');
    } catch (_) {
      // Ignore platform errors.
    }
  }

  /// Returns whether [now] falls within the daily schedule window defined by
  /// [startMinutes] (inclusive) and [endMinutes] (exclusive), expressed as
  /// minutes since midnight (`0..1439`).
  ///
  /// - Daytime window (`start < end`, e.g. `09:00..17:00`): `start <= now < end`.
  /// - Overnight wrap-around (`start > end`, e.g. `22:00..08:00`): `now >= start || now < end`.
  /// - Full day (`start == end`): always returns `true`.
  static bool isWithinScheduleWindow(
    DateTime now, {
    required int startMinutes,
    required int endMinutes,
  }) {
    final start =
        ((startMinutes % _minutesPerDay) + _minutesPerDay) % _minutesPerDay;
    final end =
        ((endMinutes % _minutesPerDay) + _minutesPerDay) % _minutesPerDay;

    if (start == end) return true;

    final current = now.hour * 60 + now.minute;
    if (start < end) {
      return current >= start && current < end;
    }
    return current >= start || current < end;
  }

  /// Formats minutes since midnight into `"HH:MM"` (e.g. `0` -> `"00:00"`,
  /// `480` -> `"08:00"`).
  static String formatMinutes(int totalMinutes) {
    final normalized =
        ((totalMinutes % _minutesPerDay) + _minutesPerDay) % _minutesPerDay;
    final hours = (normalized ~/ 60).toString().padLeft(2, '0');
    final minutes = (normalized % 60).toString().padLeft(2, '0');
    return '$hours:$minutes';
  }
}
