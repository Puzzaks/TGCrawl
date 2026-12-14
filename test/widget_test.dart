import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:m3x/m3x.dart';
import 'package:tgcrawl/services/crawler_notification_service.dart';
import 'package:tgcrawl/services/device_power_service.dart';
import 'package:tgcrawl/services/export_service.dart';
import 'package:tgcrawl/tgback.dart';

void main() {
  group('tgProvider.hasValidPic', () {
    test('returns false for null, empty string, NOPIC, and non-existent path', () {
      final tgProvider provider = tgProvider();
      addTearDown(provider.dispose);

      expect(provider.hasValidPic(null), isFalse);
      expect(provider.hasValidPic(''), isFalse);
      expect(provider.hasValidPic('NOPIC'), isFalse);
      expect(
        provider.hasValidPic('non_existent_path_tgcrawl_123456.jpg'),
        isFalse,
      );
    });
  });

  group('PuzzakTheme.buildTheme', () {
    test('builds light and dark themes cleanly', () {
      const Color seed = Color(0xFF0088CC);

      final ThemeData lightTheme = PuzzakTheme.buildTheme(
        brightness: Brightness.light,
        seedColor: seed,
      );
      final ThemeData darkTheme = PuzzakTheme.buildTheme(
        brightness: Brightness.dark,
        seedColor: seed,
      );

      expect(lightTheme.brightness, Brightness.light);
      expect(lightTheme.colorScheme.brightness, Brightness.light);
      expect(darkTheme.brightness, Brightness.dark);
      expect(darkTheme.colorScheme.brightness, Brightness.dark);
    });
  });

  group('Services instantiation', () {
    test('ExportService and CrawlerNotificationService instantiate cleanly', () {
      const ExportService exportService = ExportService();
      final CrawlerNotificationService notificationService =
          CrawlerNotificationService();

      expect(exportService, isA<ExportService>());
      expect(notificationService, isA<CrawlerNotificationService>());
    });
  });

  group('DevicePowerService.isWithinScheduleWindow', () {
    DateTime atTime(int hour, int minute) => DateTime(2026, 12, 14, hour, minute);

    test('handles daytime window (09:00..17:00)', () {
      const int start = 9 * 60;
      const int end = 17 * 60;

      expect(
        DevicePowerService.isWithinScheduleWindow(
          atTime(9, 0),
          startMinutes: start,
          endMinutes: end,
        ),
        isTrue,
      );
      expect(
        DevicePowerService.isWithinScheduleWindow(
          atTime(12, 30),
          startMinutes: start,
          endMinutes: end,
        ),
        isTrue,
      );
      expect(
        DevicePowerService.isWithinScheduleWindow(
          atTime(16, 59),
          startMinutes: start,
          endMinutes: end,
        ),
        isTrue,
      );
      expect(
        DevicePowerService.isWithinScheduleWindow(
          atTime(17, 0),
          startMinutes: start,
          endMinutes: end,
        ),
        isFalse,
      );
      expect(
        DevicePowerService.isWithinScheduleWindow(
          atTime(8, 59),
          startMinutes: start,
          endMinutes: end,
        ),
        isFalse,
      );
    });

    test('handles overnight wrap-around window (22:00..08:00)', () {
      const int start = 22 * 60;
      const int end = 8 * 60;

      expect(
        DevicePowerService.isWithinScheduleWindow(
          atTime(22, 0),
          startMinutes: start,
          endMinutes: end,
        ),
        isTrue,
      );
      expect(
        DevicePowerService.isWithinScheduleWindow(
          atTime(23, 45),
          startMinutes: start,
          endMinutes: end,
        ),
        isTrue,
      );
      expect(
        DevicePowerService.isWithinScheduleWindow(
          atTime(0, 0),
          startMinutes: start,
          endMinutes: end,
        ),
        isTrue,
      );
      expect(
        DevicePowerService.isWithinScheduleWindow(
          atTime(7, 59),
          startMinutes: start,
          endMinutes: end,
        ),
        isTrue,
      );
      expect(
        DevicePowerService.isWithinScheduleWindow(
          atTime(8, 0),
          startMinutes: start,
          endMinutes: end,
        ),
        isFalse,
      );
      expect(
        DevicePowerService.isWithinScheduleWindow(
          atTime(14, 0),
          startMinutes: start,
          endMinutes: end,
        ),
        isFalse,
      );
    });

    test('handles midnight-to-morning window (00:00..08:00)', () {
      const int start = 0;
      const int end = 8 * 60;

      expect(
        DevicePowerService.isWithinScheduleWindow(
          atTime(0, 0),
          startMinutes: start,
          endMinutes: end,
        ),
        isTrue,
      );
      expect(
        DevicePowerService.isWithinScheduleWindow(
          atTime(3, 30),
          startMinutes: start,
          endMinutes: end,
        ),
        isTrue,
      );
      expect(
        DevicePowerService.isWithinScheduleWindow(
          atTime(8, 0),
          startMinutes: start,
          endMinutes: end,
        ),
        isFalse,
      );
      expect(
        DevicePowerService.isWithinScheduleWindow(
          atTime(23, 59),
          startMinutes: start,
          endMinutes: end,
        ),
        isFalse,
      );
    });

    test('handles 24-hour window (start == end) as always true', () {
      for (final DateTime time in <DateTime>[
        atTime(0, 0),
        atTime(9, 0),
        atTime(15, 30),
        atTime(23, 59),
      ]) {
        expect(
          DevicePowerService.isWithinScheduleWindow(
            time,
            startMinutes: 0,
            endMinutes: 0,
          ),
          isTrue,
        );
        expect(
          DevicePowerService.isWithinScheduleWindow(
            time,
            startMinutes: 9 * 60,
            endMinutes: 9 * 60,
          ),
          isTrue,
        );
      }
    });
  });

  group('DevicePowerService.formatMinutes', () {
    test('formats minutes since midnight as HH:MM', () {
      expect(DevicePowerService.formatMinutes(0), '00:00');
      expect(DevicePowerService.formatMinutes(480), '08:00');
      expect(DevicePowerService.formatMinutes(1439), '23:59');
    });
  });
}
