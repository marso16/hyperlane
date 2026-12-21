import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/discovery.dart';
import '../core/errors.dart';
import '../core/protocol.dart';
import '../core/sender.dart';
import '../core/speed.dart';
import '../engine/transfer_engine.dart';
import 'disk_space.dart';
import 'lan_service.dart';
import 'logbook.dart';
import 'notifications.dart';
import 'settings_store.dart';
import 'storage.dart';

enum TransferStage {
  /// Send: offer out, waiting for the receiver. Receive: creating files.
  waiting,

  /// Bytes are moving.
  rolling,

  /// Send: the connection dropped and it is trying again by itself.
  reconnecting,

  /// The connection dropped for good. What arrived is kept: a send can
  /// resume, a receive waits for the sender to come back.
  interrupted,
  done,
  declined,
  cancelled,
  failed,
}

/// One send or receive, as the UI follows it.
class Transfer extends ChangeNotifier {
  Transfer({
    required this.id,
    required this.direction,
    required this.peer,
    required this.files,
    required this.streams,
    this.saveDir,
    this.note,
    this.sourcePaths = const [],
    this.isText = const [],
    this.host,
    this.port,
  }) : totalBytes = files.fold(0, (s, f) => s + f.size);

  final String id;
  final TripDirection direction;
  final PeerInfo peer;
  final List<OfferFile> files;
  final int totalBytes;
  final int streams;

  /// Where received files go.
  final String? saveDir;

  /// Something worth telling the user, such as a fallback save folder.
  final String? note;

  /// The local files being sent (send only).
  final List<String> sourcePaths;

  /// Which files are text (clipboard/note) items (send only).
  final List<bool> isText;

  /// Where the receiver was last seen (send only).
  String? host;
  int? port;

  /// Reconnect attempt, while [stage] is reconnecting (0: asked by the user).
  int attempt = 0;

  final DateTime startedAt = DateTime.now();
  final SpeedMeter meter = SpeedMeter();

  TransferStage stage = TransferStage.waiting;
  int bytes = 0;
  String? reason;
  Duration elapsed = Duration.zero;
  List<String> savedPaths = const [];

  /// Indices of finished files.
  final Set<int> finishedFiles = {};

  /// Files partly done: index to bytes.
  Map<int, int> partialFiles = const {};

  bool _cancelledHere = false;

  /// The next progress snapshot is the first since (re)starting: it may
  /// carry bytes received earlier, which are no measure of speed.
  bool _fresh = true;

  bool get active =>
      stage == TransferStage.waiting || stage == TransferStage.rolling || stage == TransferStage.reconnecting;

  /// An interrupted send that can continue.
  bool get resumable => stage == TransferStage.interrupted && sending;
  bool get sending => direction == TripDirection.sent;
  double get progress => totalBytes == 0 ? (stage == TransferStage.done ? 1 : 0) : bytes / totalBytes;

  /// Smoothed bytes per second while rolling.
  double get speed => stage == TransferStage.rolling ? meter.bytesPerSecond : 0;

  Duration? get remaining => stage == TransferStage.rolling ? meter.remaining(bytes, totalBytes) : null;

  /// 0..1 for file [i].
  double fileProgress(int i) {
    if (finishedFiles.contains(i)) return 1;
    final size = files[i].size;
    final done = partialFiles[i];
    return done == null || size == 0 ? 0 : done / size;
  }

  void _update() => notifyListeners();
}

/// An offer waiting for this device's answer.
class PendingOffer {
  PendingOffer({required this.id, required this.from, required this.files, required this.address})
      : totalBytes = files.fold(0, (s, f) => s + f.size);

  final String id;
  final PeerInfo from;
  final List<OfferFile> files;
  final String address;
  final int totalBytes;
  final DateTime when = DateTime.now();
}

enum PairStage {
  /// Reaching the other device (this side asked).
  connecting,

  /// Both screens show the code: this user should compare and answer.
  comparing,

  /// This user said MATCH; waiting for the other one.
  waiting,
  paired,
  failed,
}

/// One pairing, as the UI follows it.
class PairState extends ChangeNotifier {
  PairState({required this.id, required this.peer, required this.incoming, this.code});

  final String id;
  PeerInfo peer;
  final bool incoming;
  String? code;
  PairStage stage = PairStage.connecting;

  /// Why it failed.
  String? reason;

  bool get over => stage == PairStage.paired || stage == PairStage.failed;

  void _update() => notifyListeners();
}

/// Transfers that do not go through the engine, such as a browser on the
/// web page. The lane feeds the hub engine-style events with
/// [TransferHub.feed] and gets the user's answers back here.
abstract class ExternalLane {
  /// The user answered offer [id]: [saveDir] to catch it, null to decline.
  void answered(String id, String? saveDir);

  /// The user stopped transfer [id].
  void cancel(String id);
}

typedef SaveDirResolver = Future<({String dir, String? note})> Function(String? chosen);
typedef FreeSpace = Future<int?> Function(String dir);

Future<({String dir, String? note})> _defaultResolver(String? chosen) async =>
    Storage.prepareSaveDir(chosen ?? await Storage.defaultSaveDir());

/// Everything the UI needs about transfers: the files loaded on the ramp,
/// offers waiting for an answer, transfers in progress, and the logbook.
class TransferHub extends ChangeNotifier {
  TransferHub({
    required this.lan,
    required this.settings,
    required this.logbook,
    SaveDirResolver? resolveSaveDir,
    FreeSpace? freeSpace,
  })  : _resolveSaveDir = resolveSaveDir ?? _defaultResolver,
        _freeSpace = freeSpace ?? DiskSpace.free {
    _sub = lan.engine.events.listen(_onEvent);
    lan.addListener(_onLan);
  }

  final LanService lan;
  final SettingsStore settings;
  final Logbook logbook;
  final SaveDirResolver _resolveSaveDir;
  final FreeSpace _freeSpace;
  late final StreamSubscription<EngineEvent> _sub;
  final _autoAccepted = StreamController<Transfer>.broadcast();

  /// Offers from trusted devices being accepted without asking.
  final _autoPending = <String, PendingOffer>{};

  /// Fires when files from a trusted device start arriving without a prompt.
  Stream<Transfer> get autoAccepted => _autoAccepted.stream;

  // ------------------------------------------------------------- pairing

  final _pairs = <String, PairState>{};
  final _incomingPairs = StreamController<PairState>.broadcast();

  /// Fires when another device asks to pair and both screens show the code.
  Stream<PairState> get incomingPairs => _incomingPairs.stream;

  /// Asks [device] to pair. Follow the returned state for the code.
  PairState pair(DiscoveredDevice device) {
    final state = PairState(id: newId(), peer: device.info, incoming: false);
    _pairs[state.id] = state;
    lan.engine.command(StartPair(
      id: state.id,
      host: device.address.address,
      port: device.port,
      me: lan.identity.peer,
      expectId: device.info.id.isEmpty ? null : device.info.id,
      peerName: device.info.name,
    ));
    return state;
  }

  /// This user compared the codes of pairing [id].
  void answerPair(String id, bool match) {
    final state = _pairs[id];
    if (state == null || state.stage != PairStage.comparing) return;
    state.stage = match ? PairStage.waiting : PairStage.failed;
    if (!match) state.reason = 'You said the codes do not match. Nothing was paired.';
    state._update();
    lan.engine.command(AnswerPair(id, match));
  }

  /// The user closed the pairing before it finished.
  void cancelPair(String id) {
    final state = _pairs[id];
    if (state == null || state.over) return;
    state
      ..stage = PairStage.failed
      ..reason = 'Pairing cancelled.';
    state._update();
    // If the engine already has it, say no there; if the code is still on
    // its way, the answer waits for it (see _onPairCode).
    lan.engine.command(AnswerPair(id, false));
  }

  void _onPairCode(PairCode e) {
    var state = _pairs[e.id];
    if (state != null && state.over) {
      lan.engine.command(AnswerPair(e.id, false)); // cancelled while connecting
      return;
    }
    if (state == null) {
      state = PairState(id: e.id, peer: e.peer, incoming: e.incoming);
      _pairs[e.id] = state;
    }
    state
      ..peer = e.peer
      ..code = e.code
      ..stage = PairStage.comparing;
    state._update();
    if (e.incoming) _incomingPairs.add(state);
  }

  void _onPairDone(PairDone e) {
    final state = _pairs.remove(e.id);
    final peer = e.peer ?? state?.peer;
    if (e.paired && peer != null) settings.pair(peer.id, peer.name, peer.os);
    if (state == null) return;
    if (peer != null) state.peer = peer;
    state.stage = e.paired ? PairStage.paired : PairStage.failed;
    if (!e.paired && state.reason == null) state.reason = e.reason ?? 'Nothing was paired.';
    state._update();
  }

  // ------------------------------------------------------------- the ramp

  final List<SendItem> _ramp = [];
  List<SendItem> get ramp => List.unmodifiable(_ramp);
  int get rampBytes => _ramp.fold(0, (s, i) => s + i.size);

  /// True while files are being collected (folder scan, or Android copying
  /// picked files).
  bool loading = false;

  void setLoading(bool value) {
    if (loading == value) return;
    loading = value;
    notifyListeners();
  }

  /// Adds files by path. Returns how many were added.
  Future<int> addFiles(Iterable<String> paths) async {
    final known = {for (final i in _ramp) i.path};
    var added = 0;
    for (final path in paths) {
      if (!known.add(path)) continue;
      try {
        _ramp.add(await SendItem.fromFile(path));
        added++;
      } on FileSystemException {
        // Gone or unreadable: skip it.
      }
    }
    notifyListeners();
    return added;
  }

  /// Adds files that already carry their name and size (Android hands these
  /// over as open file handles). Returns how many were added.
  int addItems(Iterable<SendItem> items) {
    final known = {for (final i in _ramp) i.path};
    var added = 0;
    for (final item in items) {
      if (known.add(item.path)) {
        _ramp.add(item);
        added++;
      }
    }
    notifyListeners();
    return added;
  }

  /// Adds a text item (clipboard or note) to the ramp.
  Future<int> addText(String text, String name) async {
    final item = await SendItem.fromText(text, name);
    return addItems([item]);
  }

  /// Local paths something still needs: the ramp, running sends and sends
  /// that can still resume.
  Set<String> get pathsInUse => {
        for (final i in _ramp) i.path,
        for (final t in _transfers)
          if (t.active || t.resumable) ...t.sourcePaths,
      };

  /// Adds every file under [dir], keeping the folder structure. Returns how
  /// many files were added.
  Future<int> addFolder(String dir) async {
    loading = true;
    notifyListeners();
    final root = Directory(dir);
    final base = p.basename(p.normalize(dir));
    final known = {for (final i in _ramp) i.path};
    final found = <SendItem>[];
    try {
      await for (final e in root.list(recursive: true, followLinks: false)) {
        if (e is! File || !known.add(e.path)) continue;
        if (_ramp.length + found.length >= Hl.maxFiles) break;
        try {
          final rel = p.relative(e.path, from: dir).split(p.separator).join('/');
          found.add(SendItem(path: e.path, relativePath: '$base/$rel', size: await e.length()));
        } on FileSystemException {
          // Locked or vanished: skip it.
        }
      }
    } on FileSystemException {
      // A subfolder we may not read: keep what we found.
    } finally {
      _ramp.addAll(found);
      loading = false;
      notifyListeners();
    }
    return found.length;
  }

  void removeFromRamp(int index) {
    _ramp.removeAt(index);
    notifyListeners();
  }

  void clearRamp() {
    _ramp.clear();
    notifyListeners();
  }

  // ------------------------------------------------------------ transfers

  final List<Transfer> _transfers = [];
  final List<PendingOffer> _offers = [];

  /// Newest first: running ones and those finished in this session.
  List<Transfer> get transfers => List.unmodifiable(_transfers);
  List<Transfer> get activeTransfers => _transfers.where((t) => t.active).toList();
  List<PendingOffer> get offers => List.unmodifiable(_offers);
  bool get sending => _transfers.any((t) => t.active && t.sending);

  Transfer? byId(String id) {
    for (final t in _transfers) {
      if (t.id == id) return t;
    }
    return null;
  }

  /// Sends everything on the ramp to [device].
  Transfer send(DiscoveredDevice device) {
    if (_ramp.isEmpty) throw StateError('Nothing to send');
    if (device.outdated) throw StateError('${device.info.name} runs an older Hyperlane');
    final items = List<SendItem>.of(_ramp);
    final t = Transfer(
      id: newId(),
      direction: TripDirection.sent,
      peer: device.info,
      files: [for (final i in items) OfferFile(path: i.relativePath, size: i.size)],
      streams: settings.streams,
      sourcePaths: [for (final i in items) i.path],
      isText: [for (final i in items) i.isText],
      host: device.address.address,
      port: device.port,
    );
    _remember(t);
    lan.engine.command(StartSend(
      id: t.id,
      host: device.address.address,
      port: device.port,
      items: items,
      me: lan.identity.peer,
      streams: settings.streams,
      expectId: device.info.id.isEmpty ? null : device.info.id,
      peerName: device.info.name,
    ));
    return t;
  }

  /// Sends everything on the ramp to multiple [devices], returning one
  /// transfer per device.
  List<Transfer> sendToMultiple(List<DiscoveredDevice> devices) {
    if (_ramp.isEmpty) throw StateError('Nothing to send');
    final items = List<SendItem>.of(_ramp);
    final transfers = <Transfer>[];
    for (final device in devices) {
      if (device.outdated) continue;
      final t = Transfer(
        id: newId(),
        direction: TripDirection.sent,
        peer: device.info,
        files: [for (final i in items) OfferFile(path: i.relativePath, size: i.size)],
        streams: settings.streams,
        sourcePaths: [for (final i in items) i.path],
        isText: [for (final i in items) i.isText],
        host: device.address.address,
        port: device.port,
      );
      _remember(t);
      lan.engine.command(StartSend(
        id: t.id,
        host: device.address.address,
        port: device.port,
        items: items,
        me: lan.identity.peer,
        streams: settings.streams,
        expectId: device.info.id.isEmpty ? null : device.info.id,
        peerName: device.info.name,
      ));
      transfers.add(t);
    }
    return transfers;
  }

  /// Resends a past trip by loading its files onto the ramp and sending to
  /// [device]. Returns the new transfer, or null if files are missing or
  /// the device is unavailable.
  Future<Transfer?> resendTrip(Trip trip, DiscoveredDevice device) async {
    if (device.outdated) throw StateError('${device.info.name} runs an older Hyperlane');
    if (trip.sourcePaths.isEmpty) throw StateError('No source paths stored for this trip');
    if (trip.peerId != null && device.info.id != trip.peerId) {
      throw StateError('This device is not the one from the original trip');
    }
    final items = <SendItem>[];
    for (var i = 0; i < trip.sourcePaths.length; i++) {
      final path = trip.sourcePaths[i];
      try {
        final stat = await File(path).stat();
        if (stat.type != FileSystemEntityType.file) continue;
        final isText = trip.files > 0 && i < trip.sourcePaths.length && false; // placeholder
        items.add(SendItem(
          path: path,
          relativePath: p.basename(path),
          size: stat.size,
          isText: isText,
        ));
      } on FileSystemException {
        // File gone or unreadable.
      }
    }
    if (items.isEmpty) return null;
    final t = Transfer(
      id: newId(),
      direction: TripDirection.sent,
      peer: device.info,
      files: [for (final i in items) OfferFile(path: i.relativePath, size: i.size)],
      streams: settings.streams,
      sourcePaths: [for (final i in items) i.path],
      isText: [for (final i in items) i.isText],
      host: device.address.address,
      port: device.port,
    );
    _remember(t);
    lan.engine.command(StartSend(
      id: t.id,
      host: device.address.address,
      port: device.port,
      items: items,
      me: lan.identity.peer,
      streams: settings.streams,
      expectId: device.info.id.isEmpty ? null : device.info.id,
      peerName: device.info.name,
    ));
    return t;
  }

  /// Accepts [offerId]. Throws if the save folder cannot be used or the
  /// files do not fit; the offer then stays open so the user can fix it or
  /// decline.
  Future<Transfer?> accept(String offerId) async {
    final offer = _offerById(offerId);
    if (offer == null) return null;
    final target = await _prepareTarget(offer);
    if (!_offers.remove(offer)) return null; // withdrawn while we prepared
    return _begin(offer, target);
  }

  Future<({String dir, String? note})> _prepareTarget(PendingOffer offer) async {
    final target = await _resolveSaveDir(settings.saveDir);
    final free = await _freeSpace(target.dir);
    if (free != null && free < offer.totalBytes + DiskSpace.margin) {
      throw NotEnoughSpace(needed: offer.totalBytes, free: free);
    }
    return target;
  }

  Transfer _begin(PendingOffer offer, ({String dir, String? note}) target) {
    final t = Transfer(
      id: offer.id,
      direction: TripDirection.received,
      peer: offer.from,
      files: offer.files,
      streams: settings.streams,
      saveDir: target.dir,
      note: target.note,
    );
    _remember(t);
    _command(AnswerOffer(offer.id, target.dir));
    return t;
  }

  /// Files from a trusted device: accept without asking. If that fails (no
  /// space, say), ask after all, so the user sees why.
  Future<void> _autoAccept(PendingOffer offer) async {
    _autoPending[offer.id] = offer;
    try {
      final target = await _prepareTarget(offer);
      if (_autoPending.remove(offer.id) == null) return; // withdrawn
      final t = _begin(offer, target);
      _autoAccepted.add(t);
      NotificationService.instance.incomingTransfer(
        peerName: offer.from.name,
        fileCount: offer.files.length,
        totalBytes: offer.totalBytes,
      );
    } catch (_) {
      if (_autoPending.remove(offer.id) == null) return;
      _offers.add(offer);
      notifyListeners();
    }
  }

  void decline(String offerId) {
    final offer = _offerById(offerId);
    if (offer == null) return;
    _offers.remove(offer);
    _command(AnswerOffer(offer.id, null));
    logbook.add(Trip(
      direction: TripDirection.received,
      outcome: TripOutcome.declined,
      peerName: offer.from.name,
      peerOs: offer.from.os,
      files: offer.files.length,
      totalBytes: offer.totalBytes,
      movedBytes: 0,
      elapsed: Duration.zero,
      when: DateTime.now(),
      firstFile: offer.files.isEmpty ? null : offer.files.first.path,
    ));
    notifyListeners();
  }

  void cancel(String id) {
    final t = byId(id);
    if (t == null || !t.active) return;
    t._cancelledHere = true;
    _command(CancelTransfer(id));
  }

  /// Continues an interrupted send, at the device's current address.
  void resume(String id) {
    final t = byId(id);
    if (t == null || !t.resumable) return;
    final d = _deviceOf(t);
    if (d != null) {
      t.host = d.address.address;
      t.port = d.port;
    }
    t
      ..stage = TransferStage.reconnecting
      ..attempt = 0
      ..reason = null;
    t._update();
    notifyListeners();
    lan.engine.command(ResumeSend(id, host: t.host, port: t.port));
  }

  /// Gives up on an interrupted transfer. The receiver deletes the partial
  /// files (a sender asks it to, if it can still reach it).
  void discard(String id) {
    final t = byId(id);
    if (t == null || t.stage != TransferStage.interrupted) return;
    t._cancelledHere = true;
    if (t.sending) {
      _command(CancelTransfer(id)); // answered with TransferStopped
      return;
    }
    lan.engine.command(DiscardTransfer(id));
    t
      ..stage = TransferStage.cancelled
      ..reason = 'You discarded the partial files.';
    _log(t, TripOutcome.cancelled);
  }

  /// Removes a finished transfer from the list (it stays in the logbook).
  void dismiss(String id) {
    if (byId(id)?.stage == TransferStage.interrupted) discard(id);
    _transfers.removeWhere((t) => t.id == id && !t.active);
    notifyListeners();
  }

  DiscoveredDevice? _deviceOf(Transfer t) {
    if (t.peer.id.isEmpty) return null;
    for (final d in lan.devices) {
      if (d.info.id == t.peer.id) return d;
    }
    return null;
  }

  /// A device that dropped off may come back at a new address (another
  /// Wi-Fi, a new DHCP lease): point its waiting sends there.
  void _onLan() {
    for (final d in lan.devices) {
      if (settings.isPaired(d.info.id)) settings.renamePaired(d.info.id, d.info.name);
    }
    for (final t in _transfers) {
      if (!t.sending || (t.stage != TransferStage.reconnecting && t.stage != TransferStage.interrupted)) continue;
      final d = _deviceOf(t);
      if (d == null || (d.address.address == t.host && d.port == t.port)) continue;
      t.host = d.address.address;
      t.port = d.port;
      lan.engine.command(RetargetSend(t.id, t.host!, t.port!));
    }
  }

  // ------------------------------------------------------------- browsers

  final _external = <String, ExternalLane>{};

  /// Transfer or offer [id] belongs to [lane], not to the engine.
  void attachExternal(String id, ExternalLane lane) => _external[id] = lane;

  void detachExternal(String id) => _external.remove(id);

  /// An event from an external lane, handled like one from the engine.
  void feed(EngineEvent e) => _onEvent(e);

  /// A send that an external lane carries out (a browser downloading what
  /// is in your hand). Starts rolling at once.
  Transfer startExternalSend({
    required String id,
    required PeerInfo peer,
    required List<SendItem> items,
    required ExternalLane lane,
  }) {
    attachExternal(id, lane);
    final t = Transfer(
      id: id,
      direction: TripDirection.sent,
      peer: peer,
      files: [for (final i in items) OfferFile(path: i.relativePath, size: i.size)],
      streams: 1,
      sourcePaths: [for (final i in items) i.path],
      isText: [for (final i in items) i.isText],
    );
    _remember(t);
    _roll(t);
    return t;
  }

  void _command(EngineCommand c) {
    final (id, lane) = switch (c) {
      AnswerOffer(:final id) => (id, _external[id]),
      CancelTransfer(:final id) => (id, _external[id]),
      _ => ('', null),
    };
    if (lane == null) {
      lan.engine.command(c);
      return;
    }
    switch (c) {
      case AnswerOffer(:final saveDir):
        lane.answered(id, saveDir);
      case CancelTransfer():
        lane.cancel(id);
      default:
        break;
    }
  }

  PendingOffer? _offerById(String id) {
    for (final o in _offers) {
      if (o.id == id) return o;
    }
    return null;
  }

  void _remember(Transfer t) {
    _transfers.insert(0, t);
    // Keep a handful of finished ones for this session; the logbook has all.
    var finished = 0;
    _transfers.removeWhere((x) => !x.active && ++finished > 8);
    notifyListeners();
  }

  void _onEvent(EngineEvent e) {
    switch (e) {
      case OfferReceived():
        final offer = PendingOffer(id: e.id, from: e.from, files: e.files, address: e.address);
        if (settings.isTrusted(e.from.id)) {
          _autoAccept(offer);
        } else {
          final paired = settings.paired[e.from.id];
          if (paired != null && paired.acceptRule == AcceptRule.always) {
            _autoAccept(offer);
          } else if (paired != null && paired.acceptRule == AcceptRule.mediaOnly) {
            final allMedia = offer.files.every((f) => _isMediaFile(f.path));
            if (allMedia) {
              _autoAccept(offer);
            } else {
              _offers.add(offer);
              notifyListeners();
            }
          } else {
            _offers.add(offer);
            notifyListeners();
          }
        }
      case OfferWithdrawn(:final id):
        _autoPending.remove(id);
        if (_offers.remove(_offerById(id))) notifyListeners();
      case TransferRolling(:final id):
        final t = byId(id);
        if (t == null) return;
        _roll(t);
      case TransferReconnecting(:final id, :final attempt):
        final t = byId(id);
        if (t == null) return;
        t
          ..stage = TransferStage.reconnecting
          ..attempt = attempt
          ..reason = null;
        t._update();
        notifyListeners();
      case TransferResumed():
        var t = byId(e.id);
        if (t == null) {
          // Started before this app run: follow it again.
          t = Transfer(
            id: e.id,
            direction: TripDirection.received,
            peer: e.from,
            files: e.files,
            streams: settings.streams,
            saveDir: e.saveDir,
          );
          _remember(t);
        }
        _roll(t);
      case TransferProgress():
        final t = byId(e.id);
        if (t == null) return;
        t.bytes = e.bytes;
        t.finishedFiles.addAll(e.finishedFiles);
        t.partialFiles = e.partialFiles;
        if (t._fresh) {
          t._fresh = false;
          t.meter.restart(e.bytes);
        } else {
          t.meter.sample(e.bytes);
        }
        t._update();
      case TransferCompleted():
        final t = byId(e.id);
        if (t == null) return;
        t
          ..stage = TransferStage.done
          ..bytes = e.bytes
          ..elapsed = e.elapsed
          ..savedPaths = e.savedPaths
          ..partialFiles = const {};
        t.finishedFiles.addAll(Iterable.generate(t.files.length));
        _log(t, TripOutcome.done);
        NotificationService.instance.transferFinished(
          peerName: t.peer.name,
          sending: t.sending,
          movedBytes: t.bytes,
          elapsed: t.elapsed,
        );
      case TransferStopped():
        final t = byId(e.id);
        if (t == null) return;
        t.elapsed = DateTime.now().difference(t.startedAt);
        switch (e.kind) {
          case StopKind.declined:
            t.stage = TransferStage.declined;
            t.reason = '${t.peer.name} declined the files.';
            _log(t, TripOutcome.declined);
          case StopKind.cancelled:
            t.stage = TransferStage.cancelled;
            t.reason = t._cancelledHere ? 'You cancelled the transfer.' : e.reason;
            _log(t, TripOutcome.cancelled);
          case StopKind.failed:
            t.stage = TransferStage.failed;
            t.reason = e.reason;
            _log(t, TripOutcome.failed);
          case StopKind.interrupted:
            // Not logged yet: it may still finish.
            t.stage = TransferStage.interrupted;
            t.reason = t.sending
                ? e.reason
                : '${e.reason} What arrived is kept, and it continues when ${t.peer.name} sends again.';
            t._update();
            notifyListeners();
        }
      case PairCode():
        _onPairCode(e);
      case PairDone():
        _onPairDone(e);
      case ServerStarted() || ServerFailed():
        break;
    }
  }

  void _roll(Transfer t) {
    t
      ..stage = TransferStage.rolling
      ..reason = null
      .._fresh = true;
    t.meter.restart(t.bytes);
    t._update();
    notifyListeners();
  }

  static bool _isMediaFile(String path) {
    final ext = path.toLowerCase().split('.').last;
    return {'jpg', 'jpeg', 'png', 'gif', 'webp', 'heic', 'mp4', 'mov', 'mkv', 'webm', 'avi'}.contains(ext);
  }

  void _log(Transfer t, TripOutcome outcome) {
    t._update();
    notifyListeners();
    logbook.add(Trip(
      direction: t.direction,
      outcome: outcome,
      peerName: t.peer.name,
      peerOs: t.peer.os,
      files: t.files.length,
      totalBytes: t.totalBytes,
      movedBytes: t.bytes,
      elapsed: t.elapsed,
      when: DateTime.now(),
      firstFile: t.files.isEmpty ? null : t.files.first.path,
      folder: t.saveDir,
      sourcePaths: t.sending ? t.sourcePaths : const [],
      peerId: t.peer.id.isNotEmpty ? t.peer.id : null,
    ));
  }

  @override
  void dispose() {
    _sub.cancel();
    lan.removeListener(_onLan);
    _autoAccepted.close();
    _incomingPairs.close();
    super.dispose();
  }
}
