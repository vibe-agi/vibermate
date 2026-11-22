import 'package:flutter_test/flutter_test.dart';
import 'package:vibermate_app/core/i18n/app_copy.dart';
import 'package:vibermate_app/core/i18n/time_format.dart';
import 'package:vibermate_app/core/preferences/workbench_preferences.dart';

void main() {
  // Local instants, so the expectations hold in any time zone.
  final now = DateTime(2026, 8, 10, 17, 42, 30);
  final en = TimeFormat(
    AppCopy.forLanguage(AppLanguage.english),
    clock: () => now,
  );
  final zh = TimeFormat(
    AppCopy.forLanguage(AppLanguage.simplifiedChinese),
    clock: () => now,
  );

  test('time of day has seconds only when asked for', () {
    expect(en.time(now), '17:42');
    expect(en.time(DateTime(2026, 8, 10, 9, 5, 7), seconds: true), '09:05:07');
    // UTC input is shown in local time.
    expect(en.time(now.toUtc()), '17:42');
  });

  test('dates name the month and add the year only for another year', () {
    expect(en.date(DateTime(2026, 8, 13)), 'Aug 13');
    expect(zh.date(DateTime(2026, 8, 13)), '8月13日');
    expect(en.date(DateTime(2025, 8, 10)), 'Aug 10, 2025');
    expect(zh.date(DateTime(2025, 8, 10)), '2025年8月10日');
    expect(en.dateTime(DateTime(2026, 8, 13, 17, 44)), 'Aug 13, 17:44');
    expect(zh.dateTime(DateTime(2026, 8, 13, 17, 44)), '8月13日 17:44');
    expect(en.dateTime(DateTime(2025, 8, 10, 17, 42)), 'Aug 10, 2025, 17:42');
    expect(zh.dateTime(DateTime(2025, 8, 10, 17, 42)), '2025年8月10日 17:42');
    expect(en.full(DateTime(2026, 8, 10, 17, 42)), 'Aug 10, 2026, 17:42');
  });

  test('relative times put the day first', () {
    expect(en.relative(DateTime(2026, 8, 10, 17, 42)), 'Today 17:42');
    expect(zh.relative(DateTime(2026, 8, 10, 17, 42)), '今天 17:42');
    expect(en.relative(DateTime(2026, 8, 9, 9, 5)), 'Yesterday 09:05');
    expect(zh.relative(DateTime(2026, 8, 9, 9, 5)), '昨天 09:05');
    expect(en.relative(DateTime(2026, 8, 7, 9, 5)), 'Aug 7, 09:05');
  });

  test('a compact cell shows a date for anything before today', () {
    expect(en.compact(DateTime(2026, 8, 10, 0, 1)), '00:01');
    expect(en.compact(DateTime(2026, 8, 9, 23, 59)), 'Aug 9, 23:59');
  });

  test('instants to come count down, then name the weekday, then the date', () {
    expect(
      en.soon(now.add(const Duration(hours: 4, minutes: 51))),
      'in 4h 51m',
    );
    expect(
      zh.soon(now.add(const Duration(hours: 4, minutes: 51))),
      '4 小时 51 分钟后',
    );
    expect(en.soon(now.add(const Duration(minutes: 12))), 'in 12m');
    expect(en.soon(now.add(const Duration(hours: 2))), 'in 2h');
    expect(en.soon(now.add(const Duration(seconds: 20))), 'in under a minute');
    // 2026-08-10 is a Monday.
    expect(en.soon(DateTime(2026, 8, 17, 9, 0)), 'Aug 17, 09:00');
    expect(en.soon(DateTime(2026, 8, 12, 18, 30)), 'Wed 18:30');
    expect(zh.soon(DateTime(2026, 8, 12, 18, 30)), '周三 18:30');
    expect(
      en.soon(DateTime(2026, 8, 13, 17, 44), weekdays: false),
      'Aug 13, 17:44',
    );
    expect(
      zh.soon(DateTime(2026, 8, 13, 17, 44), weekdays: false),
      '8月13日 17:44',
    );
    expect(en.soon(DateTime(2036, 8, 7)), 'Aug 7, 2036, 00:00');
  });

  test('how long ago', () {
    expect(en.ago(now.subtract(const Duration(seconds: 10))), 'just now');
    expect(en.ago(now.subtract(const Duration(minutes: 24))), '24m ago');
    expect(zh.ago(now.subtract(const Duration(minutes: 24))), '24 分钟前');
    expect(en.ago(now.subtract(const Duration(hours: 3))), '3h ago');
    expect(en.ago(DateTime(2026, 8, 8, 12)), 'Aug 8, 12:00');
  });

  test('the exact form is ISO-8601 in UTC', () {
    expect(
      TimeFormat.exact(DateTime.utc(2026, 8, 10, 9, 42)),
      '2026-08-10T09:42:00.000Z',
    );
  });
}
