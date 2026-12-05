import 'app_copy.dart';

/// The app's one way to print an instant: always in this computer's local
/// time, with month names in English and 月/日 in Chinese, and the year only
/// when it is not this year. Each screen picks one of the named forms below
/// instead of building its own, so a request in the ledger, a notice and a
/// quota reset can be matched by eye.
///
/// Seconds belong to the request ledger alone. The exact machine timestamp
/// ([exact]) belongs in copyable Technical details, never in running text.
final class TimeFormat {
  const TimeFormat(this.copy, {DateTime Function()? clock}) : _clock = clock;

  final AppCopy copy;
  final DateTime Function()? _clock;

  /// What 'now' is where no clock is passed. Tests pin it to the preview
  /// dataset's instant; the app leaves it alone.
  static DateTime Function() systemClock = DateTime.now;

  DateTime get _now => (_clock ?? systemClock)().toLocal();

  /// Time of day: '17:42', or '17:42:05' with [seconds].
  String time(DateTime value, {bool seconds = false}) =>
      clock(value, seconds: seconds);

  /// [time] where no language is at hand; a time of day reads the same in
  /// both.
  static String clock(DateTime value, {bool seconds = false}) {
    final local = value.toLocal();
    final clock = '${_two(local.hour)}:${_two(local.minute)}';
    return seconds ? '$clock:${_two(local.second)}' : clock;
  }

  /// A day: 'Aug 10' / '8月10日', or 'Aug 10, 2025' / '2025年8月10日' when it
  /// is not this year (or [year] asks for it).
  String date(DateTime value, {bool year = false}) {
    final local = value.toLocal();
    final values = {
      'month': copy('time.month.${local.month}'),
      'day': local.day,
      'year': local.year,
    };
    return copy.format(
      year || local.year != _now.year ? 'time.date_year' : 'time.date',
      values,
    );
  }

  /// A day and a time: 'Aug 10, 17:42' / '8月10日 17:42', with the year
  /// when it is not this year.
  String dateTime(DateTime value, {bool seconds = false}) => copy.format(
    'time.date_time',
    {'date': date(value), 'time': time(value, seconds: seconds)},
  );

  /// Always with the year, for a tooltip or a details fact that has to stand
  /// on its own: 'Aug 10, 2026, 17:42'.
  String full(DateTime value, {bool seconds = false}) => copy.format(
    'time.date_time',
    {'date': date(value, year: true), 'time': time(value, seconds: seconds)},
  );

  /// Day first: 'Today 17:42', 'Yesterday 09:05', otherwise [dateTime].
  String relative(DateTime value) {
    final days = _daysFromToday(value);
    if (days == 0) {
      return copy.format('time.today', {'time': time(value)});
    }
    if (days == -1) {
      return copy.format('time.yesterday', {'time': time(value)});
    }
    return dateTime(value);
  }

  /// For a dense column: the time alone today, the day and time otherwise,
  /// so an older row never reads as today's. [seconds] is for the request
  /// ledger's rows and what names a single request.
  String compact(DateTime value, {bool seconds = false}) => isToday(value)
      ? time(value, seconds: seconds)
      : dateTime(value, seconds: seconds);

  /// Whether [value] falls on today's local date.
  bool isToday(DateTime value) => _daysFromToday(value) == 0;

  /// An instant still to come: 'in 4h 51m' within a day; 'Wed 18:30' later
  /// this week; otherwise [dateTime]. Without [weekdays] it goes from the
  /// countdown straight to the date, as quota resets do.
  String soon(DateTime value, {bool weekdays = true}) {
    final remaining = value.difference(_now);
    if (!remaining.isNegative && remaining < const Duration(hours: 24)) {
      return countdown(remaining);
    }
    // A weekday names one day only within the six that follow today; the
    // seventh would share today's name.
    final days = _daysFromToday(value);
    if (weekdays && days >= 1 && days <= 6) {
      final local = value.toLocal();
      return copy.format('time.weekday_time', {
        'weekday': copy('time.weekday.${local.weekday}'),
        'time': time(value),
      });
    }
    return dateTime(value);
  }

  /// 'in 4h 51m', 'in 2h', 'in 12m', or 'in under a minute'.
  String countdown(Duration remaining) {
    final minutes = remaining.inMinutes;
    if (minutes < 1) return copy('time.in_moment');
    final hours = minutes ~/ 60;
    final rest = minutes % 60;
    if (hours == 0) return copy.format('time.in_minutes', {'minutes': rest});
    if (rest == 0) return copy.format('time.in_hours', {'hours': hours});
    return copy.format('time.in_hours_minutes', {
      'hours': hours,
      'minutes': rest,
    });
  }

  /// How long ago, in a sentence: 'just now', '24m ago', '3h ago'. Null
  /// once it is a day or more, where a date says it better ([dateTime]).
  String? ago(DateTime value) => _age(value, short: false);

  /// How long ago, for a dense list: 'now', '24m', '3h', then '2d'. The same
  /// steps as [ago], so a list and a sentence agree on an instant.
  String age(DateTime value) => _age(value, short: true)!;

  String? _age(DateTime value, {required bool short}) {
    final elapsed = _now.difference(value);
    if (elapsed < const Duration(minutes: 1)) {
      return copy(short ? 'common.time.now' : 'time.just_now');
    }
    if (elapsed < const Duration(hours: 1)) {
      return short
          ? copy.format('common.time.minutes', {'count': elapsed.inMinutes})
          : copy.format('time.ago_minutes', {'minutes': elapsed.inMinutes});
    }
    if (elapsed < const Duration(hours: 24)) {
      return short
          ? copy.format('common.time.hours', {'count': elapsed.inHours})
          : copy.format('time.ago_hours', {'hours': elapsed.inHours});
    }
    return short
        ? copy.format('common.time.days', {'count': elapsed.inDays})
        : null;
  }

  /// The exact machine timestamp, for Technical details and copying.
  static String exact(DateTime value) => value.toUtc().toIso8601String();

  int _daysFromToday(DateTime value) {
    final local = value.toLocal();
    final now = _now;
    final day = DateTime(local.year, local.month, local.day);
    final today = DateTime(now.year, now.month, now.day);
    // Calendar days, so a change to or from summer time is still one day.
    return (day.difference(today).inHours / 24).round();
  }

  static String _two(int value) => value.toString().padLeft(2, '0');
}
