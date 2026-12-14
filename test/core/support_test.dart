import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyperlane/core/support.dart';

/// Bech32 (BIP 173) checksum, as Bitcoin `bc1` addresses use.
bool validBech32(String a) {
  const charset = 'qpzry9x8gf2tvdw0s3jn54khce6mua7l';
  final sep = a.lastIndexOf('1');
  if (sep < 1) return false;
  final hrp = a.substring(0, sep);
  final data = [for (final c in a.substring(sep + 1).split('')) charset.indexOf(c)];
  if (data.any((v) => v < 0)) return false;
  const gen = [0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3];
  var chk = 1;
  for (final v in [...hrp.codeUnits.map((c) => c >> 5), 0, ...hrp.codeUnits.map((c) => c & 31), ...data]) {
    final top = chk >> 25;
    chk = ((chk & 0x1ffffff) << 5) ^ v;
    for (var i = 0; i < 5; i++) {
      if ((top >> i) & 1 == 1) chk ^= gen[i];
    }
  }
  return chk == 1;
}

/// Base58Check with TRON's 0x41 prefix.
bool validTron(String a) {
  const alphabet = '123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz';
  var n = BigInt.zero;
  for (final c in a.split('')) {
    final i = alphabet.indexOf(c);
    if (i < 0) return false;
    n = n * BigInt.from(58) + BigInt.from(i);
  }
  final bytes = List<int>.filled(25, 0);
  for (var i = 24; i >= 0; i--) {
    bytes[i] = (n & BigInt.from(255)).toInt();
    n >>= 8;
  }
  if (n != BigInt.zero || bytes[0] != 0x41) return false;
  final check = sha256.convert(sha256.convert(bytes.sublist(0, 21)).bytes).bytes.sublist(0, 4);
  return check.toString() == bytes.sublist(21).toString();
}

void main() {
  test('every donation address passes its checksum', () {
    for (final d in donationAddresses) {
      final ok = switch (d.network) {
        'Bitcoin' => validBech32(d.address),
        'TRON (TRC20)' => validTron(d.address),
        _ => false,
      };
      expect(ok, isTrue, reason: '${d.coin} ${d.address}');
    }
  });

  test('the checks catch a one-letter typo', () {
    expect(validBech32('bc1qv7vt2nnn80t484twmcnhx9hsgnw2unny0zsn9q'), isFalse);
    expect(validTron('TV8Hy9fdsjkQt7hE5GnVkDMAWFhMCTVNza'), isFalse);
  });
}
