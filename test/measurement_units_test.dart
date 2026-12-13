import 'package:flutter_test/flutter_test.dart';
import 'package:nutrimate/utils/measurement_units.dart';

void main() {
  test('imperial measurement conversions round-trip to metric storage', () {
    final pounds = weightToDisplayUnits(70, imperial: true);
    final inches = heightToDisplayUnits(180, imperial: true);

    expect(pounds, closeTo(154.3236, 0.001));
    expect(inches, closeTo(70.8661, 0.001));
    expect(weightToKilograms(pounds, imperial: true), closeTo(70, 0.0001));
    expect(heightToCentimeters(inches, imperial: true), closeTo(180, 0.0001));
  });
}
