import 'package:hyperlane/core/crypto/device_key.dart';
import 'package:hyperlane/core/protocol.dart';

/// Device keys for tests, made once per test file run.
final senderKey = DeviceKey.generate();
final receiverKey = DeviceKey.generate();

/// [key]'s device as others see it.
PeerInfo peerOf(DeviceKey key, String name, [String os = 'LNX']) => PeerInfo(id: key.id, name: name, os: os);
