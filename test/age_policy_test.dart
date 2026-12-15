import 'package:coetus/features/auth/domain/age_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('sixteenth birthday is accepted; the day before is rejected', () {
    final birth = DateTime.utc(2010, 12, 15);
    expect(AgePolicy.error(birth, now: DateTime.utc(2026, 12, 14)), isNotNull);
    expect(AgePolicy.error(birth, now: DateTime.utc(2026, 12, 15)), isNull);
  });
  test('missing, future and invalid calendar dates are rejected', () {
    expect(AgePolicy.error(null), isNotNull);
    expect(AgePolicy.parse(2010, 2, 30), isNull);
    expect(AgePolicy.parse(2010, 13, 1), isNull);
    expect(AgePolicy.parse(1899, 1, 1), isNull);
    expect(
      AgePolicy.error(DateTime.utc(2030), now: DateTime.utc(2026)),
      isNotNull,
    );
  });
  test('leap-day anniversary is March first and year boundaries are exact', () {
    // Sixteen years later can be a non-leap year at a century boundary.
    final leapBirth = DateTime.utc(2084, 2, 29);
    expect(
      AgePolicy.error(leapBirth, now: DateTime.utc(2100, 2, 28)),
      isNotNull,
    );
    expect(AgePolicy.error(leapBirth, now: DateTime.utc(2100, 3, 1)), isNull);
    final newYearBirth = DateTime.utc(2011, 1, 1);
    expect(
      AgePolicy.error(newYearBirth, now: DateTime.utc(2026, 12, 31)),
      isNotNull,
    );
    expect(
      AgePolicy.error(newYearBirth, now: DateTime.utc(2027, 1, 1)),
      isNull,
    );
  });
  test(
    'the chosen birthday is a calendar date, not a shifted local instant',
    () {
      final birthday = DateTime(2010, 12, 15);
      expect(
        AgePolicy.error(birthday, now: DateTime.utc(2026, 12, 15)),
        isNull,
      );
    },
  );
}
