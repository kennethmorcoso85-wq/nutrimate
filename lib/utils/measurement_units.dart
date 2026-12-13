const _kilogramsPerPound = 0.45359237;
const _centimetersPerInch = 2.54;

double weightToDisplayUnits(double kilograms, {required bool imperial}) =>
    imperial ? kilograms / _kilogramsPerPound : kilograms;

double weightToKilograms(double weight, {required bool imperial}) =>
    imperial ? weight * _kilogramsPerPound : weight;

double heightToDisplayUnits(double centimeters, {required bool imperial}) =>
    imperial ? centimeters / _centimetersPerInch : centimeters;

double heightToCentimeters(double height, {required bool imperial}) =>
    imperial ? height * _centimetersPerInch : height;
