import 'dart:math';

/// The receiver said no.
class OfferDeclined implements Exception {
  const OfferDeclined();
  @override
  String toString() => 'The other device declined the transfer.';
}

/// One side stopped the transfer on purpose, or disappeared.
class TransferCancelled implements Exception {
  const TransferCancelled(this.reason);
  final String reason;
  @override
  String toString() => reason;
}

/// Something went wrong that neither side asked for.
class TransferFailed implements Exception {
  const TransferFailed(this.reason);
  final String reason;
  @override
  String toString() => reason;
}

final _rng = Random.secure();

/// Random 128-bit id as 32 hex characters.
String newId() {
  final b = StringBuffer();
  for (var i = 0; i < 16; i++) {
    b.write(_rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
  }
  return b.toString();
}

final _idPattern = RegExp(r'^[0-9a-f]{32}$');

bool isValidId(Object? v) => v is String && _idPattern.hasMatch(v);
