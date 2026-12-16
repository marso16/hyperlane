import 'dart:io';

import 'package:android_file_picker/android_file_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/discovery.dart';
import '../../services/android_glue.dart';
import '../../services/lan_service.dart';
import '../../services/transfer_hub.dart';
import '../format.dart';
import '../theme/palette.dart';
import '../theme/theme.dart';
import '../widgets/connect_dialog.dart';
import '../widgets/device_plate.dart';
import '../widgets/firewall_notice.dart';
import '../widgets/glyphs.dart';
import '../widgets/lane_marking.dart';
import '../widgets/markers.dart';
import '../widgets/pair_dialog.dart';
import '../widgets/screen_frame.dart';
import '../widgets/sign_plate.dart';
import '../widgets/transit_widgets.dart';
import 'transit_screen.dart';

/// On-ramp: load files, then pick a nearby device to send them to.
class OnRampScreen extends StatefulWidget {
  const OnRampScreen({super.key, required this.lan, required this.hub});

  final LanService lan;
  final TransferHub hub;

  static const _previewRows = 6;

  /// Forces the desktop or phone buttons, for the README screenshots.
  @visibleForTesting
  static bool? debugDesktopLayout;

  @override
  State<OnRampScreen> createState() => _OnRampScreenState();
}

class _OnRampScreenState extends State<OnRampScreen> {
  final Set<String> _selectedDeviceIds = {};

  void _say(BuildContext context, String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  bool get _selectionMode => _selectedDeviceIds.isNotEmpty;

  void _toggleDeviceSelection(String deviceId) {
    setState(() {
      if (_selectedDeviceIds.contains(deviceId)) {
        _selectedDeviceIds.remove(deviceId);
      } else {
        _selectedDeviceIds.add(deviceId);
      }
    });
  }

  void _clearSelection() {
    setState(() => _selectedDeviceIds.clear());
  }

  Future<void> _sendToSelected(BuildContext context) async {
    final devices = widget.lan.devices.where((d) => _selectedDeviceIds.contains(d.info.id)).toList();
    if (devices.isEmpty) return;
    final transfers = widget.hub.sendToMultiple(devices);
    _clearSelection();
    if (!context.mounted) return;
    if (transfers.length == 1) {
      openTransit(context, widget.hub, transfers.first);
    } else {
      // Open the first one; user can switch via the rail/bottom bar
      openTransit(context, widget.hub, transfers.first);
      _say(context, 'Sending to ${transfers.length} devices.');
    }
  }

  Future<void> _pickFiles(BuildContext context, {bool media = false}) async {
    final android = AndroidGlue.current;
    try {
      final picked = await FilePicker.pickFiles(
        dialogTitle: 'Files to send',
        type: media ? FileType.media : FileType.any,
        // Android: hand back content:// URIs instead of copying every file
        // into the cache first. The glue opens them in place.
        androidOptions: const FilePickerAndroidOptions(
          safOptions: AndroidSAFOptions(copyToCache: false, persistGrant: false),
        ),
        onFileLoading: (s) => widget.hub.setLoading(s == FilePickerStatus.picking),
      );
      if (android != null) {
        final uris = [for (final f in picked) f.uri.toString()];
        widget.hub.setLoading(uris.isNotEmpty);
        final added = await android.loadUris(uris);
        widget.hub.setLoading(false);
        if (added < uris.length && context.mounted) {
          _say(context, '${uris.length - added} of them were already loaded or could not be read.');
        }
        return;
      }
      widget.hub.setLoading(false);
      final paths = [for (final f in picked) ?f.path];
      if (paths.isEmpty) return;
      final added = await widget.hub.addFiles(paths);
      if (added < paths.length && context.mounted) {
        _say(context, '${paths.length - added} of them were already loaded or could not be read.');
      }
    } catch (e) {
      widget.hub.setLoading(false);
      if (context.mounted) _say(context, 'Could not open the file picker: $e');
    }
  }

  Future<void> _pickFolder(BuildContext context) async {
    final android = AndroidGlue.current;
    if (android != null) {
      try {
        widget.hub.setLoading(true);
        final r = await android.pickFolder();
        widget.hub.setLoading(false);
        if (r == null || !context.mounted) return;
        if (r.added == 0) {
          _say(context, 'That folder has no files to send.');
        } else if (r.skipped > 0) {
          _say(context, 'Loaded ${r.added} files. ${r.skipped} could not be opened or were over the limit.');
        }
      } catch (e) {
        widget.hub.setLoading(false);
        if (context.mounted) _say(context, 'Could not open the folder: $e');
      }
      return;
    }
    try {
      final uri = await FilePicker.pickDirectory(dialogTitle: 'Folder to send');
      if (uri == null) return;
      final added = await widget.hub.addFolder(uri.toFilePath());
      if (added == 0 && context.mounted) _say(context, 'That folder has no files to send.');
    } catch (e) {
      if (context.mounted) _say(context, 'Could not open the folder: $e');
    }
  }

  // On Android the glue releases opened files once nothing uses them.
  void _clear() => widget.hub.clearRamp();

  Future<void> _pickClipboard(BuildContext context) async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (data?.text == null || data!.text!.isEmpty) {
        if (context.mounted) _say(context, 'Clipboard is empty.');
        return;
      }
      final added = await widget.hub.addText(data.text!, 'clipboard.txt');
      if (!context.mounted) return;
      if (added > 0) {
        _say(context, 'Clipboard loaded. Pick a device to send it.');
      }
    } catch (e) {
      if (context.mounted) _say(context, 'Could not read clipboard: $e');
    }
  }

  void _send(BuildContext context, DiscoveredDevice device) {
    if (device.outdated) {
      _say(context, '${device.info.name} runs an older Hyperlane without encryption. Update it to send to it.');
      return;
    }
    if (widget.hub.ramp.isEmpty) {
      _say(context, 'Load some files first, then pick ${device.info.name}.');
      return;
    }
    final t = widget.hub.send(device);
    openTransit(context, widget.hub, t);
  }

  Future<void> _pair(BuildContext context, DiscoveredDevice device) async {
    final paired = await showPairDialog(context, widget.hub, widget.hub.pair(device));
    if (paired && context.mounted) _say(context, 'Paired with ${device.info.name}.');
  }

  Future<void> _connect(BuildContext context) async {
    final device = await showConnectDialog(context, widget.lan);
    if (device != null && context.mounted) {
      _say(context, '${device.info.name} added to Nearby.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final hub = widget.hub;
    final lan = widget.lan;
    return ListenableBuilder(
      listenable: Listenable.merge([lan, hub, hub.settings]),
      builder: (context, _) {
        final p = HlPalette.of(context);
        final ramp = hub.ramp;
        final desktop = OnRampScreen.debugDesktopLayout ?? (!Platform.isAndroid && !Platform.isIOS);
        return ScreenFrame(
          title: 'On-ramp',
          caption: 'Load files, pick a device, go.',
          children: [
            FirewallNotice(firewall: lan.firewall),
            if (hub.transfers.isNotEmpty) ...[
              SectionMarker(
                'In transit',
                trailing: Text(
                  '${hub.activeTransfers.length} ACTIVE',
                  style: HlText.mono.copyWith(color: p.muted),
                ),
              ),
              const SizedBox(height: 12),
              for (final t in hub.transfers.take(3)) ...[
                TransferStrip(transfer: t, onOpen: () => openTransit(context, hub, t)),
                const SizedBox(height: 8),
              ],
              const SizedBox(height: 24),
            ],
            SignPlate(
              semanticLabel: 'Select files',
              onPressed: hub.loading ? null : () => _pickFiles(context),
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 22),
              chamfer: 16,
              child: const Row(
                children: [
                  Expanded(child: Text('SELECT FILES', style: TextStyle(fontSize: 22))),
                  GlyphIcon(Glyph.plus, size: 26),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                if (!desktop) ...[
                  Expanded(
                    child: SignPlate(
                      style: PlateStyle.outline,
                      onPressed: hub.loading ? null : () => _pickFiles(context, media: true),
                      padding: _rowPadding,
                      child: const _RowLabel('GALLERY'),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: SignPlate(
                    style: PlateStyle.outline,
                    onPressed: hub.loading ? null : () => _pickFolder(context),
                    padding: _rowPadding,
                    child: const _RowLabel('FOLDER'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: SignPlate(
                    style: PlateStyle.outline,
                    onPressed: hub.loading ? null : () => _pickClipboard(context),
                    padding: _rowPadding,
                    child: const _RowLabel('CLIPBOARD'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: SignPlate(
                    style: PlateStyle.outline,
                    onPressed: ramp.isEmpty || hub.loading ? null : _clear,
                    padding: _rowPadding,
                    child: const _RowLabel('CLEAR'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 32),
            SectionMarker(
              'Loaded',
              trailing: Text(
                '${fileCount(ramp.length)} · ${formatBytes(hub.rampBytes)}',
                style: HlText.mono.copyWith(color: p.muted),
              ),
            ),
            const SizedBox(height: 12),
            if (hub.loading)
              Container(
                color: p.surface,
                padding: const EdgeInsets.fromLTRB(18, 22, 18, 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const LaneTrack(lanes: 2, speed: 0.9),
                    const SizedBox(height: 14),
                    Text('Loading files.', style: TextStyle(color: p.muted, fontSize: 14)),
                  ],
                ),
              )
            else if (ramp.isEmpty)
              LaneEmptyState(
                message: desktop ? 'Nothing on the ramp yet. Drop files or folders anywhere on this window.' : 'Nothing on the ramp yet.',
                lanes: 1,
              )
            else ...[
              for (var i = 0; i < ramp.length && i < OnRampScreen._previewRows; i++)
                _LoadedRow(
                  name: ramp[i].relativePath,
                  size: ramp[i].size,
                  onRemove: () => widget.hub.removeFromRamp(i),
                ),
              if (ramp.length > OnRampScreen._previewRows)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'and ${ramp.length - OnRampScreen._previewRows} more',
                    style: TextStyle(color: p.muted, fontSize: 13),
                  ),
                ),
            ],
            const SizedBox(height: 32),
            SectionMarker(
              'Nearby',
              trailing: Text(
                lan.devices.isEmpty ? 'SCANNING' : '${lan.devices.length} FOUND',
                style: HlText.mono.copyWith(color: p.muted),
              ),
            ),
            const SizedBox(height: 12),
            if (lan.status == LanStatus.failed)
              EdgeNote(text: lan.error ?? 'The network is unavailable.')
            else if (lan.devices.isEmpty)
              Container(
                color: p.surface,
                padding: const EdgeInsets.fromLTRB(18, 22, 18, 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const LaneTrack(lanes: 3, speed: 0.35),
                    const SizedBox(height: 16),
                    Text(
                      'Looking for Hyperlane on this network. Open it on the other '
                      'device, on the same Wi-Fi or LAN.',
                      style: TextStyle(color: p.muted, fontSize: 14, height: 1.4),
                    ),
                  ],
                ),
              )
            else ...[
              if (_selectionMode) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'SELECTED: ${_selectedDeviceIds.length} ${_selectedDeviceIds.length == 1 ? 'DEVICE' : 'DEVICES'}',
                          style: TextStyle(color: p.muted, fontSize: 14),
                        ),
                      ),
                      SignPlate(
                        onPressed: ramp.isEmpty ? null : () => _sendToSelected(context),
                        child: const Text('SEND TO SELECTED'),
                      ),
                    ],
                  ),
                ),
              ] else if (ramp.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    'Tap a device to send ${fileCount(ramp.length).toLowerCase()}.',
                    style: TextStyle(color: p.muted, fontSize: 14),
                  ),
                ),
              for (final d in lan.devices) ...[
                DevicePlate(
                  device: d,
                  onTap: () => _send(context, d),
                  onSelect: () => _toggleDeviceSelection(d.info.id),
                  paired: hub.settings.isPaired(d.info.id),
                  selected: _selectedDeviceIds.contains(d.info.id),
                  selectionMode: _selectionMode,
                  onPair: d.outdated || hub.settings.isPaired(d.info.id) ? null : () => _pair(context, d),
                ),
                const SizedBox(height: 8),
              ],
            ],
            const SizedBox(height: 10),
            SignPlate(
              style: PlateStyle.outline,
              onPressed: () => _connect(context),
              child: const Row(
                children: [
                  Expanded(child: Text('CONNECT BY IP')),
                  GlyphIcon(Glyph.plus, size: 20),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _LoadedRow extends StatelessWidget {
  const _LoadedRow({required this.name, required this.size, required this.onRemove});

  final String name;
  final int size;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final pal = HlPalette.of(context);
    final folder = p.posix.dirname(name);
    return Container(
      margin: const EdgeInsets.only(bottom: 2),
      padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
      color: pal.surface,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  p.posix.basename(name),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: pal.text, fontSize: 14),
                ),
                if (folder != '.')
                  Text(
                    folder,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: HlText.mono.copyWith(color: pal.muted, fontSize: 11),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Text(formatBytes(size), style: HlText.mono.copyWith(color: pal.muted, fontSize: 12)),
          Semantics(
            button: true,
            label: 'Remove ${p.posix.basename(name)}',
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onRemove,
                child: SizedBox(
                  width: 40,
                  height: 36,
                  child: Center(child: GlyphIcon(Glyph.cross, size: 14, color: pal.muted)),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

const _rowPadding = EdgeInsets.symmetric(horizontal: 12, vertical: 16);

/// A label for the small plates under SELECT FILES. Three of them share a
/// phone's width, so the word stays on one line and shrinks a little if it
/// would otherwise break.
class _RowLabel extends StatelessWidget {
  const _RowLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    // The hidden letter keeps the full line height, so a shrunk label does
    // not make its plate shorter than its neighbours.
    return Stack(
      alignment: Alignment.center,
      children: [
        const Opacity(opacity: 0, child: Text('X', maxLines: 1)),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(text, maxLines: 1, softWrap: false),
        ),
      ],
    );
  }
}
