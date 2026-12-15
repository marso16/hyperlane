import 'dart:io';

import 'byte_reader.dart';
import 'errors.dart';
import 'protocol.dart';
import 'secure_link.dart';

/// Asks a Hyperlane device at [address]:[port] who it is.
///
/// Used by "Connect by IP": it proves the device is reachable on the transfer
/// port (so the firewall lets us in) and returns its name and OS. The answer
/// comes over TLS, and the id in it must be the one of the key that
/// answered.
Future<PeerInfo> pingPeer(
  InternetAddress address, {
  int port = Hl.transferPort,
  required PeerInfo me,
  Duration timeout = const Duration(seconds: 4),
}) async {
  final SecureLink link;
  try {
    link = await connectSecure(address, port, timeout: timeout);
  } on SocketException {
    throw TransferFailed(
      'Nothing answered at ${address.address}:$port. Check the address, '
      'that Hyperlane is open there, and that its firewall allows it.',
    );
  } on HandshakeFailed {
    throw const TransferFailed('That device answered, but not like Hyperlane does.');
  }
  final socket = link.socket;
  final reader = ByteReader(socket, highWater: 64 * 1024);
  try {
    socket.add(encodeJsonFrame({'t': 'ping', 'v': Hl.protocolVersion, 'from': me.toJson()}));
    await socket.flush();
    final reply = await readJsonFrame(reader).timeout(timeout);
    if (reply['t'] != 'pong') {
      throw const TransferFailed('That device answered, but not like Hyperlane does.');
    }
    if (reply['v'] != Hl.protocolVersion) {
      throw const TransferFailed('That device runs a different Hyperlane version. Update both apps.');
    }
    final info = PeerInfo.fromJson(reply['from']);
    if (info.id != link.peerId) throw PeerMismatch(info.name);
    return info;
  } on TransferFailed {
    rethrow;
  } catch (_) {
    throw const TransferFailed('That device did not answer like Hyperlane does.');
  } finally {
    socket.destroy();
    await reader.cancel();
  }
}
