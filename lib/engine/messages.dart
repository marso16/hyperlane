import '../core/protocol.dart';
import '../core/sender.dart';

/// Messages between the UI isolate and the transfer engine isolate.
///
/// Both isolates run the same program, so these plain objects cross the
/// isolate boundary as they are. They must never hold sockets or files.

// ------------------------------------------------------------ UI to engine

sealed class EngineCommand {
  const EngineCommand();
}

/// Opens the listening socket on [port], or any free port if it is taken.
/// [stateDir] is the app's own folder, where unfinished receives are kept
/// so they can resume.
class StartServer extends EngineCommand {
  const StartServer(this.me, this.port, {this.stateDir});
  final PeerInfo me;
  final int port;
  final String? stateDir;
}

/// The device was renamed.
class SetIdentity extends EngineCommand {
  const SetIdentity(this.me);
  final PeerInfo me;
}

class StartSend extends EngineCommand {
  const StartSend({
    required this.id,
    required this.host,
    required this.port,
    required this.items,
    required this.me,
    required this.streams,
  });

  final String id;
  final String host;
  final int port;
  final List<SendItem> items;
  final PeerInfo me;
  final int streams;
}

/// Accepts an incoming offer into [saveDir], or declines it when null.
class AnswerOffer extends EngineCommand {
  const AnswerOffer(this.id, this.saveDir);
  final String id;
  final String? saveDir;
}

/// Tries an interrupted send again, at [host]:[port] if the device moved.
class ResumeSend extends EngineCommand {
  const ResumeSend(this.id, {this.host, this.port});
  final String id;
  final String? host;
  final int? port;
}

/// The device of a reconnecting send shows up at a new address.
class RetargetSend extends EngineCommand {
  const RetargetSend(this.id, this.host, this.port);
  final String id;
  final String host;
  final int port;
}

/// Drops an interrupted receive and its partial files.
class DiscardTransfer extends EngineCommand {
  const DiscardTransfer(this.id);
  final String id;
}

/// Stops a send or a receive, from this side.
class CancelTransfer extends EngineCommand {
  const CancelTransfer(this.id);
  final String id;
}

class ShutdownEngine extends EngineCommand {
  const ShutdownEngine();
}

// ------------------------------------------------------------ engine to UI

sealed class EngineEvent {
  const EngineEvent();
}

class ServerStarted extends EngineEvent {
  const ServerStarted(this.port);
  final int port;
}

class ServerFailed extends EngineEvent {
  const ServerFailed(this.reason);
  final String reason;
}

/// Someone wants to send files here. Answer with [AnswerOffer].
class OfferReceived extends EngineEvent {
  const OfferReceived({
    required this.id,
    required this.from,
    required this.files,
    required this.address,
  });

  final String id;
  final PeerInfo from;
  final List<OfferFile> files;
  final String address;
}

/// The sender gave up before this device answered.
class OfferWithdrawn extends EngineEvent {
  const OfferWithdrawn(this.id, this.reason);
  final String id;
  final String reason;
}

/// Data is about to flow: the receiver accepted (send) or this device
/// accepted (receive).
class TransferRolling extends EngineEvent {
  const TransferRolling(this.id);
  final String id;
}

/// The connection dropped; the send tries again by itself ([attempt] counts
/// from 1; 0 means the user asked to resume).
class TransferReconnecting extends EngineEvent {
  const TransferReconnecting(this.id, this.attempt);
  final String id;
  final int attempt;
}

/// A sender continued an interrupted receive. Accepted earlier, so nobody
/// is asked again.
class TransferResumed extends EngineEvent {
  const TransferResumed({
    required this.id,
    required this.from,
    required this.files,
    required this.saveDir,
  });

  final String id;
  final PeerInfo from;
  final List<OfferFile> files;
  final String? saveDir;
}

/// A progress snapshot, sent a few times per second while bytes move.
class TransferProgress extends EngineEvent {
  const TransferProgress({
    required this.id,
    required this.bytes,
    required this.finishedFiles,
    required this.partialFiles,
  });

  final String id;

  /// Verified bytes so far.
  final int bytes;

  /// Indices of files completed since the previous snapshot.
  final List<int> finishedFiles;

  /// Files partly done: index to bytes. Capped, so a huge batch stays cheap.
  final Map<int, int> partialFiles;
}

class TransferCompleted extends EngineEvent {
  const TransferCompleted({
    required this.id,
    required this.bytes,
    required this.elapsed,
    required this.savedPaths,
  });

  final String id;
  final int bytes;
  final Duration elapsed;

  /// Where each file landed (receive only; empty for a send).
  final List<String> savedPaths;
}

enum StopKind {
  /// The receiver said no.
  declined,

  /// One side stopped it on purpose.
  cancelled,

  /// Something broke.
  failed,

  /// The connection dropped and did not come back in time. What arrived is
  /// kept: a send can resume, a receive waits for the sender.
  interrupted,
}

class TransferStopped extends EngineEvent {
  const TransferStopped(this.id, this.kind, this.reason);
  final String id;
  final StopKind kind;
  final String reason;
}
