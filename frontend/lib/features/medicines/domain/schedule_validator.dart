/// Pure validators and formatters for UC-09 medicine reminder schedules.
///
/// Matches backend `ScheduleIn` in `app/schemas.py`:
/// - `times`: 1..12 `HH:MM` 24-hour times
/// - `repeat`: `daily` or `days:1,3,5` (`1` = Monday ... `7` = Sunday)
abstract final class ScheduleValidator {
  static final RegExp _timeRegex = RegExp(r'^([01]\d|2[0-3]):[0-5]\d$');
  static final RegExp _repeatRegex = RegExp(r'^(daily|days:[1-7](,[1-7])*)$');

  static const Map<int, String> weekdayNames = <int, String>{
    1: 'Mon',
    2: 'Tue',
    3: 'Wed',
    4: 'Thu',
    5: 'Fri',
    6: 'Sat',
    7: 'Sun',
  };

  static bool isValidTime(String value) => _timeRegex.hasMatch(value.trim());

  static List<String> normalizeTimes(Iterable<String> rawTimes) {
    final unique = <String>{};
    for (final item in rawTimes) {
      final trimmed = item.trim();
      if (!isValidTime(trimmed)) {
        throw FormatException('Times must look like 08:30 (24-hour, HH:MM): $item');
      }
      unique.add(trimmed);
    }
    if (unique.isEmpty || unique.length > 12) {
      throw const FormatException('Choose between 1 and 12 reminder times.');
    }
    final sorted = unique.toList()..sort();
    return sorted;
  }

  static bool isValidRepeat(String value) => _repeatRegex.hasMatch(value.trim());

  static String buildDaysRepeat(Iterable<int> weekdays) {
    final valid = weekdays.where((int d) => d >= 1 && d <= 7).toSet().toList()
      ..sort();
    if (valid.isEmpty) {
      throw const FormatException('Select at least one day.');
    }
    if (valid.length == 7) {
      return 'daily';
    }
    return 'days:${valid.join(',')}';
  }

  static Set<int> parseRepeatDays(String repeat) {
    if (repeat == 'daily') {
      return <int>{1, 2, 3, 4, 5, 6, 7};
    }
    if (!repeat.startsWith('days:')) {
      return const <int>{};
    }
    final raw = repeat.substring(5).split(',');
    final result = <int>{};
    for (final part in raw) {
      final parsed = int.tryParse(part.trim());
      if (parsed != null && parsed >= 1 && parsed <= 7) {
        result.add(parsed);
      }
    }
    return result;
  }

  static String formatRepeatLabel(String repeat) {
    if (repeat == 'daily') {
      return 'Daily';
    }
    final days = parseRepeatDays(repeat).toList()..sort();
    if (days.isEmpty) {
      return repeat;
    }
    return days.map((int d) => weekdayNames[d] ?? '$d').join(', ');
  }
}
