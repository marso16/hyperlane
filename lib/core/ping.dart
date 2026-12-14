import 'dart:io';

import 'byte_reader.dart';
import 'errors.dart';
import 'protocol.dart';

/// Asks a Hyperlane device at [address]:[port] who it is.
///
/// Used by "Connect by IP": it proves the device is reachable on the transfer
/// port (so the firewall lets us in) and returns its name and OS.
Future<PeerInfo> pingPeer(
  InternetAddress address, {
  int port = Hl.transferPort,
  required PeerInfo me,
  Duration timeout = const Duration(seconds: 4),
}) async {
  final Socket socket;
  try {
    socket = await Socket.connect(address, port, timeout: timeout);
  } on SocketException {
    throw TransferFailed(
      'Nothing answered at ${address.address}:$port. Check the address, '
      'that Hyperlane is open there, and that its firewall allows it.',
    );
  }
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
    return PeerInfo.fromJson(reply['from']);
  } on TransferFailed {
    rethrow;
  } catch (_) {
    throw const TransferFailed('That device did not answer like Hyperlane does.');
  } finally {
    socket.destroy();
    await reader.cancel();
  }
}
