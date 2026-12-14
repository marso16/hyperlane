import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../core/sender.dart';
import '../ui/format.dart';
import 'transfer_hub.dart';

/// Connects the hub to Android: the foreground service that keeps transfers
/// alive with the screen off, notifications, "Share to Hyperlane", and files
/// picked without copying them.
///
/// Does nothing on other platforms.
class AndroidGlue {
  AndroidGlue(this.hub, {MethodChannel? channel, bool? enabled})
      : _ch = channel ?? const MethodChannel('dev.hyperlane/android'),
        enabled = enabled ?? Platform.isAndroid;

  /// The running instance, for screens that pick files.
  static AndroidGlue? current;

  final TransferHub hub;
  final MethodChannel _ch;
  final bool enabled;

  /// Paths Android opened for us (`/proc/self/fd/N` or cache copies). Each is
  /// released once neither the ramp nor a running send uses it.
  final _held = <String>{};
  final _shared = StreamController<int>.broadcast();
  final _offersNotified = <String>{};
  final _finishedSeen = <String>{};
  Timer? _ticker;
  bool _serviceOn = false;

  /// Fires with the number of files added by "Share to Hyperlane".
  Stream<int> get shared => _shared.stream;

  Future<void> start() async {
    if (!enabled) return;
    current = this;
    _ch.setMethodCallHandler(_onCall);
    hub.addListener(_onHub);
    unawaited(_call('requestNotifications'));
    final first = await _ch.invokeListMethod<Object?>('takeShared').catchError((_) => null);
    _addShared(first);
  }

  void dispose() {
    _ticker?.cancel();
    hub.removeListener(_onHub);
    if (_serviceOn) unawaited(_call('transferIdle'));
    if (current == this) current = null;
    unawaited(_shared.close());
  }

  /// Opens picked `content://` URIs without copying them and loads them on
  /// the ramp. Returns how many were added.
  Future<int> loadUris(List<String> uris) async {
    if (uris.isEmpty) return 0;
    final raw = await _ch.invokeListMethod<Object?>('openUris', {'uris': uris});
    return _load(raw);
  }

  /// Shows the system folder picker and loads every file inside, keeping
  /// the folder structure. Null when nothing was picked.
  Future<({int added, int skipped})?> pickFolder() async {
    final raw = await _ch.invokeMapMethod<String, Object?>('pickFolder');
    if (raw == null) return null;
    final files = raw['files'] as List<Object?>?;
    final added = _load(files);
    final skipped = (raw['skipped'] as int? ?? 0) + (files?.length ?? 0) - added;
    return (added: added, skipped: skipped);
  }

  int _load(List<Object?>? raw) {
    final items = parseOpened(raw);
    final added = hub.addItems(items);
    _held.addAll(items.map((i) => i.path));
    // Duplicates the ramp refused are released right away.
    _releaseUnused();
    return added;
  }

  /// Turns the platform's `{path, name, size}` maps into send items.
  static List<SendItem> parseOpened(List<Object?>? raw) => [
        for (final m in raw ?? const [])
          if (m is Map && m['path'] is String && m['size'] is int)
            SendItem(
              path: m['path'] as String,
              relativePath: (m['name'] as String?) ?? 'file',
              size: m['size'] as int,
            ),
      ];

  Future<Object?> _onCall(MethodCall call) async {
    if (call.method == 'shared') _addShared(call.arguments as List<Object?>?);
    return null;
  }

  void _addShared(List<Object?>? raw) {
    if (raw == null || raw.isEmpty) return;
    final added = _load(raw);
    if (added > 0) _shared.add(added);
  }

  Future<void> _call(String method, [Map<String, Object?>? args]) async {
    try {
      await _ch.invokeMethod(method, args);
    } catch (_) {
      // A notification that could not be shown is not worth failing over.
    }
  }

  // ------------------------------------------------------------ hub changes

  void _onHub() {
    _syncService();
    _syncOffers();
    _syncFinished();
    _releaseUnused();
  }

  void _syncService() {
    final active = hub.activeTransfers.isNotEmpty;
    if (active && !_serviceOn) {
      _serviceOn = true;
      _push();
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _push());
    } else if (!active && _serviceOn) {
      _serviceOn = false;
      _ticker?.cancel();
      _ticker = null;
      unawaited(_call('transferIdle'));
    }
  }

  void _push() {
    final s = ongoingStatus(hub.activeTransfers);
    if (s == null) return;
    unawaited(_call('transferActive', {'title': s.title, 'text': s.text, 'progress': s.progress}));
  }

  void _syncOffers() {
    final open = {for (final o in hub.offers) o.id};
    for (final o in hub.offers) {
      if (_offersNotified.add(o.id)) {
        unawaited(_call('notifyIncoming', {
          'title': '${o.from.name} wants to send you files',
          'text': '${fileCount(o.files.length).toLowerCase()}, ${formatBytes(o.totalBytes)}. '
              'Open Hyperlane to accept or decline.',
        }));
      }
    }
    if (open.isEmpty && _offersNotified.isNotEmpty) {
      _offersNotified.clear();
      unawaited(_call('clearIncoming'));
    }
  }

  void _syncFinished() {
    for (final t in hub.transfers) {
      // Keyed by stage too: an interrupted transfer may still finish.
      if (t.active || !_finishedSeen.add('${t.id}:${t.stage.name}')) continue;
      final n = finishedNotice(t);
      if (n != null) unawaited(_call('notifyFinished', {'title': n.title, 'text': n.text}));
    }
  }

  void _releaseUnused() {
    if (_held.isEmpty) return;
    final unused = _held.difference(hub.pathsInUse);
    if (unused.isEmpty) return;
    _held.removeAll(unused);
    unawaited(_call('release', {'paths': unused.toList()}));
  }
}

/// What the ongoing notification says. [progress] is 0..1000, -1 while
/// nothing has moved yet.
({String title, String text, int progress})? ongoingStatus(List<Transfer> active) {
  if (active.isEmpty) return null;
  if (active.length == 1) {
    final t = active.single;
    final title = t.sending ? 'Sending to ${t.peer.name}' : 'Receiving from ${t.peer.name}';
    if (t.stage == TransferStage.reconnecting) {
      return (
        title: title,
        text: 'Connection lost, reconnecting · ${(t.progress * 100).floor()}% done',
        progress: (t.progress * 1000).round(),
      );
    }
    if (t.stage == TransferStage.waiting) {
      return (
        title: title,
        text: t.sending ? 'Waiting for ${t.peer.name} to accept' : 'Getting ready',
        progress: -1,
      );
    }
    final parts = [
      '${(t.progress * 100).floor()}%',
      if (t.speed > 0) '${formatBytes(t.speed)}/s',
      if (t.remaining != null) '${formatDuration(t.remaining!).toLowerCase()} left',
    ];
    return (title: title, text: parts.join(' · '), progress: (t.progress * 1000).round());
  }
  final total = active.fold(0, (s, t) => s + t.totalBytes);
  final moved = active.fold(0, (s, t) => s + t.bytes);
  final speed = active.fold(0.0, (s, t) => s + t.speed);
  final fraction = total == 0 ? 0.0 : moved / total;
  return (
    title: '${active.length} transfers',
    text: [
      '${(fraction * 100).floor()}%',
      if (speed > 0) '${formatBytes(speed)}/s',
    ].join(' · '),
    progress: (fraction * 1000).round(),
  );
}

/// What to say when a transfer ends while the app is in the background.
({String title, String text})? finishedNotice(Transfer t) {
  final files = fileCount(t.files.length).toLowerCase();
  return switch (t.stage) {
    TransferStage.done when t.sending => (title: 'Delivered to ${t.peer.name}', text: '$files, ${formatBytes(t.totalBytes)}'),
    TransferStage.done => (title: 'Received from ${t.peer.name}', text: '$files saved, ${formatBytes(t.totalBytes)}'),
    TransferStage.declined => (title: '${t.peer.name} declined the files', text: files),
    TransferStage.interrupted => (
        title: t.sending ? 'Sending to ${t.peer.name} paused' : 'Receiving from ${t.peer.name} paused',
        text: t.sending ? 'Connection lost. Open Hyperlane to resume.' : 'Connection lost. It continues when the sender reconnects.',
      ),
    TransferStage.cancelled || TransferStage.failed => (
        title: t.sending ? 'Sending to ${t.peer.name} stopped' : 'Receiving from ${t.peer.name} stopped',
        text: t.reason ?? 'The transfer did not finish.',
      ),
    _ => null,
  };
}
