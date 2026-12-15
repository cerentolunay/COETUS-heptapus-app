/// Self-declared age eligibility, using calendar dates in UTC.
/// A 29 February birthday reaches its anniversary on 1 March in non-leap years.
class AgePolicy {
  static const minimumAge = 16;
  static const version = 1;

  static DateTime today([DateTime? now]) {
    final utc = (now ?? DateTime.now()).toUtc();
    return DateTime.utc(utc.year, utc.month, utc.day);
  }

  static DateTime? parse(int year, int month, int day) {
    if (year < 1900 ||
        year > 9999 ||
        month < 1 ||
        month > 12 ||
        day < 1 ||
        day > 31) {
      return null;
    }
    final date = DateTime.utc(year, month, day);
    return date.year == year && date.month == month && date.day == day
        ? date
        : null;
  }

  static String? error(DateTime? birthDate, {DateTime? now}) {
    if (birthDate == null) return 'Devam etmek için doğum tarihini seç.';
    final birth = parse(birthDate.year, birthDate.month, birthDate.day);
    final reference = today(now);
    if (birth == null || birth.isAfter(reference)) {
      return 'Geçerli bir doğum tarihi seç.';
    }
    var age = reference.year - birth.year;
    if (reference.month < birth.month ||
        (reference.month == birth.month && reference.day < birth.day)) {
      age--;
    }
    return age >= minimumAge
        ? null
        : 'Coetus’u kullanmak için en az $minimumAge yaşında olmalısın.';
  }
}
