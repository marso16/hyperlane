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
import '../widgets/drop_router.dart';
import '../widgets/firewall_notice.dart';
import '../widgets/glyphs.dart';
import '../widgets/lane_marking.dart';
import '../widgets/pair_dialog.dart';
import '../widgets/transit_widgets.dart';
import 'transit_screen.dart';
import '../widgets/pressable.dart';
import '../../services/device_traits.dart';
import '../../services/web_lane.dart';
import 'web_lane_screen.dart';

/// Pass: the devices around you in large type, and what is in your hand at
/// the bottom. Tap a device to pass it everything in your hand, or drag the
/// hand (or files from the desktop) onto a device.
class OnRampScreen extends StatefulWidget {
  const OnRampScreen({super.key, required this.lan, required this.hub, this.web});

  final LanService lan;
  final TransferHub hub;

  /// The page for browsers, for "Pass to a browser".
  final WebLane? web;

  /// Forces the desktop or phone buttons, for the README screenshots.
  @visibleForTesting
  static bool? debugDesktopLayout;

  @override
  State<OnRampScreen> createState() => _OnRampScreenState();
}

/// What a drag from the tray carries.
class _Hand {
  const _Hand();
}

class _OnRampScreenState extends State<OnRampScreen> {
  final Set<String> _selectedDeviceIds = {};

  /// Picking several devices to pass to at once.
  bool _picking = false;

  /// The tray is opened to show each item.
  bool _showItems = false;

  /// Devices already shown, so only new ones sweep in.
  final _seen = <String>{};

  void _say(BuildContext context, String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  void _toggleDeviceSelection(String deviceId) {
    setState(() {
      if (!_selectedDeviceIds.remove(deviceId)) _selectedDeviceIds.add(deviceId);
    });
  }

  void _startPicking([String? first]) {
    setState(() {
      _picking = true;
      if (first != null) _selectedDeviceIds.add(first);
    });
  }

  void _stopPicking() {
    setState(() {
      _picking = false;
      _selectedDeviceIds.clear();
    });
  }

  Future<void> _sendToSelected(BuildContext context) async {
    final devices = widget.lan.devices.where((d) => _selectedDeviceIds.contains(d.info.id)).toList();
    if (devices.isEmpty) return;
    final transfers = widget.hub.sendToMultiple(devices);
    _stopPicking();
    if (!context.mounted || transfers.isEmpty) return;
    if (transfers.length > 1) _say(context, 'Passing to ${transfers.length} devices.');
    openTransit(context, widget.hub, transfers.first);
  }

  Future<void> _pickFiles(BuildContext context, {bool media = false}) async {
    final android = AndroidGlue.current;
    try {
      final picked = await FilePicker.pickFiles(
        dialogTitle: 'Files to pass',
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
          _say(context, '${uris.length - added} of them were already in your hand or could not be read.');
        }
        return;
      }
      widget.hub.setLoading(false);
      final paths = [for (final f in picked) ?f.path];
      if (paths.isEmpty) return;
      final added = await widget.hub.addFiles(paths);
      if (added < paths.length && context.mounted) {
        _say(context, '${paths.length - added} of them were already in your hand or could not be read.');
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
          _say(context, 'That folder has no files to pass.');
        } else if (r.skipped > 0) {
          _say(context, 'Added ${r.added} files. ${r.skipped} could not be opened or were over the limit.');
        }
      } catch (e) {
        widget.hub.setLoading(false);
        if (context.mounted) _say(context, 'Could not open the folder: $e');
      }
      return;
    }
    try {
      final uri = await FilePicker.pickDirectory(dialogTitle: 'Folder to pass');
      if (uri == null) return;
      final added = await widget.hub.addFolder(uri.toFilePath());
      if (added == 0 && context.mounted) _say(context, 'That folder has no files to pass.');
    } catch (e) {
      if (context.mounted) _say(context, 'Could not open the folder: $e');
    }
  }

  // On Android the glue releases opened files once nothing uses them.
  void _clear() {
    widget.hub.clearRamp();
    setState(() => _showItems = false);
  }

  Future<void> _pickClipboard(BuildContext context) async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (data?.text == null || data!.text!.isEmpty) {
        if (context.mounted) _say(context, 'The clipboard is empty.');
        return;
      }
      final added = await widget.hub.addText(data.text!, 'clipboard.txt');
      if (!context.mounted) return;
      if (added > 0) _say(context, 'Clipboard text is in your hand. Pick a device to pass it.');
    } catch (e) {
      if (context.mounted) _say(context, 'Could not read the clipboard: $e');
    }
  }

  void _send(BuildContext context, DiscoveredDevice device) {
    if (device.outdated) {
      _say(context, '${device.info.name} runs an older Hyperlane without encryption. Update it to pass to it.');
      return;
    }
    if (widget.hub.ramp.isEmpty) {
      _say(context, 'Your hand is empty. Add files first, then pick ${device.info.name}.');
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
      _say(context, '${device.info.name} is now in the list.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final hub = widget.hub;
    final lan = widget.lan;
    return ListenableBuilder(
      listenable: Listenable.merge([lan, hub, hub.settings]),
      builder: (context, _) {
        final pal = HlPalette.of(context);
        final wide = MediaQuery.sizeOf(context).width >= 720;
        final desktop = OnRampScreen.debugDesktopLayout ?? (!Platform.isAndroid && !Platform.isIOS);
        final side = wide ? 48.0 : 20.0;
        final ramp = hub.ramp;

        final count = lan.devices.length;
        final caption = switch (lan.status) {
          LanStatus.failed => 'Not on a network',
          _ when count == 0 => 'Looking on this network',
          _ => '${count == 1 ? '1 device' : '$count devices'} here, still looking',
        };

        final list = ListView(
          padding: EdgeInsets.only(top: wide ? 36 : 22, bottom: 24),
          children: [
            Padding(
              padding: EdgeInsets.symmetric(horizontal: side),
              child: _Heading(title: 'Around you', caption: caption, wide: wide),
            ),
            SizedBox(height: wide ? 18 : 14),
            Container(height: 1, color: pal.rule),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: side),
              child: FirewallNotice(firewall: lan.firewall),
            ),
            if (lan.status == LanStatus.failed)
              Padding(
                padding: EdgeInsets.fromLTRB(side, 20, side, 8),
                child: EdgeNote(text: lan.error ?? 'The network is unavailable.'),
              )
            else if (lan.devices.isEmpty)
              _Looking(side: side)
            else
              for (var i = 0; i < lan.devices.length; i++) _deviceRow(context, lan.devices[i], i, ramp.length),
            _Links(
              side: side,
              wide: wide,
              picking: _picking,
              canPick: lan.devices.where((d) => !d.outdated).length > 1,
              selected: _selectedDeviceIds.length,
              canSend: ramp.isNotEmpty && _selectedDeviceIds.isNotEmpty,
              onConnect: () => _connect(context),
              onBrowser: widget.web == null ? null : () => openWebLaneScreen(context, web: widget.web!, hub: hub),
              onPick: () => _startPicking(),
              onCancelPick: _stopPicking,
              onSendPicked: () => _sendToSelected(context),
            ),
            if (hub.transfers.isNotEmpty) ...[
              const SizedBox(height: 28),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: side),
                child: Row(
                  children: [
                    Expanded(
                      child: Text('On the way', style: TextStyle(color: pal.muted, fontSize: 14)),
                    ),
                    Text('${hub.activeTransfers.length} moving', style: TextStyle(color: pal.muted, fontSize: 14)),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              for (final t in hub.transfers.take(3))
                Padding(
                  padding: EdgeInsets.fromLTRB(side, 0, side, 8),
                  child: TransferStrip(transfer: t, onOpen: () => openTransit(context, hub, t)),
                ),
            ],
          ],
        );

        final page = Column(
          children: [
            Expanded(child: list),
            _Tray(
              hub: hub,
              wide: wide,
              desktop: desktop,
              open: _showItems,
              onToggle: () => setState(() => _showItems = !_showItems),
              onFiles: () => _pickFiles(context),
              onMedia: () => _pickFiles(context, media: true),
              onFolder: () => _pickFolder(context),
              onText: () => _pickClipboard(context),
              onClear: _clear,
            ),
          ],
        );
        if (!desktop) return page;
        return CallbackShortcuts(
          bindings: {
            SingleActivator(LogicalKeyboardKey.keyO, control: !Platform.isMacOS, meta: Platform.isMacOS): () {
              if (!hub.loading) _pickFiles(context);
            },
          },
          child: Focus(autofocus: true, child: page),
        );
      },
    );
  }

  Widget _deviceRow(BuildContext context, DiscoveredDevice d, int i, int inHand) {
    final hub = widget.hub;
    final id = dropIdOf(d);
    final paired = hub.settings.isPaired(d.info.id);
    final fresh = _seen.add(id);
    final label = inHand == 0 ? 'Let go to pass' : 'Let go to pass ${fileCount(inHand)}';
    return _SweepIn(
      key: ValueKey(id),
      animate: fresh,
      delay: Duration(milliseconds: 120 * i.clamp(0, 6)),
      child: DragTarget<_Hand>(
        onWillAcceptWithDetails: (_) => !d.outdated && hub.ramp.isNotEmpty,
        onAcceptWithDetails: (_) => _send(context, d),
        builder: (context, candidates, _) => DropZone(
          id: id,
          builder: (context, hot) => GestureDetector(
            onLongPress: d.outdated || _picking ? null : () => _startPicking(d.info.id),
            child: DevicePlate(
              device: d,
              index: i + 1,
              autofocus: i == 0 && !(OnRampScreen.debugDesktopLayout ?? (!Platform.isAndroid && !Platform.isIOS)),
              onTap: () => _send(context, d),
              onSelect: () => _toggleDeviceSelection(d.info.id),
              paired: paired,
              selected: _selectedDeviceIds.contains(d.info.id),
              selectionMode: _picking && !d.outdated,
              onPair: d.outdated || paired ? null : () => _pair(context, d),
              highlight: !d.outdated && (hot || candidates.isNotEmpty),
              highlightLabel: label,
            ),
          ),
        ),
      ),
    );
  }
}

/// The screen title and its caption, side by side when there is room.
class _Heading extends StatelessWidget {
  const _Heading({required this.title, required this.caption, required this.wide});

  final String title;
  final String caption;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final t = Text(title, style: HlText.display(wide ? 40 : 34).copyWith(color: p.text));
    final c = Text(
      caption,
      style: TextStyle(color: p.muted, fontSize: wide ? 14 : 13),
    );
    if (!wide) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [t, const SizedBox(height: 8), c]);
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(child: t),
        const SizedBox(width: 24),
        Padding(padding: const EdgeInsets.only(bottom: 5), child: c),
      ],
    );
  }
}

/// Nobody found yet: thin lanes drifting under a line of help.
class _Looking extends StatelessWidget {
  const _Looking({required this.side});

  final double side;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Container(
      padding: EdgeInsets.fromLTRB(side, 28, side, 24),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.rule)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LaneTrack(lanes: 3, speed: 0.35, color: p.accent),
          const SizedBox(height: 18),
          Text(
            'Nobody yet. Open Hyperlane on the other device, on the same Wi-Fi or network.',
            style: TextStyle(color: p.muted, fontSize: 14, height: 1.4),
          ),
        ],
      ),
    );
  }
}

/// The quiet line under the devices: other ways to reach someone, and
/// passing to several devices at once.
class _Links extends StatelessWidget {
  const _Links({
    required this.side,
    required this.wide,
    required this.picking,
    required this.canPick,
    required this.selected,
    required this.canSend,
    required this.onConnect,
    required this.onPick,
    required this.onCancelPick,
    required this.onSendPicked,
    this.onBrowser,
  });

  final double side;
  final bool wide;
  final bool picking;
  final bool canPick;
  final int selected;
  final bool canSend;
  final VoidCallback onConnect;
  final VoidCallback onPick;
  final VoidCallback onCancelPick;
  final VoidCallback onSendPicked;
  final VoidCallback? onBrowser;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final children = picking
        ? [
            Text(
              selected == 0 ? 'Tick the devices to pass to' : '$selected picked',
              style: TextStyle(color: p.muted, fontSize: 14),
            ),
            _TextLink('Pass to them', onTap: canSend ? onSendPicked : null),
            _TextLink('Cancel', onTap: onCancelPick, quiet: true),
          ]
        : [
            if (wide) Text('Not here?', style: TextStyle(color: p.muted, fontSize: 14)),
            _TextLink(wide ? 'Type a code or address' : 'Type a code', onTap: onConnect),
            if (canPick) _TextLink('Pass to several', onTap: onPick),
            if (onBrowser != null) _TextLink(wide ? 'Pass to a browser' : 'Browser', onTap: onBrowser),
          ];
    return Padding(
      padding: EdgeInsets.fromLTRB(wide ? side + 72 : side + 30, 14, side, 4),
      child: Wrap(
        spacing: wide ? 28 : 20,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: children,
      ),
    );
  }
}

class _TextLink extends StatefulWidget {
  const _TextLink(this.text, {required this.onTap, this.quiet = false});

  final String text;
  final VoidCallback? onTap;
  final bool quiet;

  @override
  State<_TextLink> createState() => _TextLinkState();
}

class _TextLinkState extends State<_TextLink> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final enabled = widget.onTap != null;
    final color = !enabled ? p.muted : (_hover ? p.text : (widget.quiet ? p.text : p.accent));
    return Semantics(
      button: true,
      enabled: enabled,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Pressable(
          markInset: -5,
          onTap: widget.onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Align(
              widthFactor: 1,
              child: Text(
                widget.text,
                style: TextStyle(color: color, fontSize: 14, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A new device row sweeps in from the left, once.
class _SweepIn extends StatefulWidget {
  const _SweepIn({super.key, required this.child, required this.animate, required this.delay});

  final Widget child;
  final bool animate;
  final Duration delay;

  @override
  State<_SweepIn> createState() => _SweepInState();
}

class _SweepInState extends State<_SweepIn> with SingleTickerProviderStateMixin {
  static const _sweep = Duration(milliseconds: 600);

  late final _c = AnimationController(vsync: this, duration: widget.delay + _sweep);

  // The delay is the start of the same animation, so nothing waits on a timer.
  late final _t = CurvedAnimation(
    parent: _c,
    curve: Interval(
      widget.delay.inMicroseconds / (widget.delay + _sweep).inMicroseconds,
      1,
      curve: const Cubic(0.7, 0, 0.2, 1),
    ),
  );

  @override
  void initState() {
    super.initState();
    if (widget.animate) {
      _c.forward();
    } else {
      _c.value = 1;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) _c.value = 1;
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _t,
      builder: (context, child) => _t.value >= 1 ? child! : ClipRect(clipper: _RevealClipper(_t.value), child: child),
      child: widget.child,
    );
  }
}

class _RevealClipper extends CustomClipper<Rect> {
  _RevealClipper(this.t);

  final double t;

  @override
  Rect getClip(Size size) => Rect.fromLTWH(0, 0, size.width * t, size.height);

  @override
  bool shouldReclip(_RevealClipper old) => old.t != t;
}

/// "In your hand": what will be passed, as one big size, with the ways to
/// add more. On a desktop it is a band across the bottom; on a phone a dark
/// card that can be dragged up onto a device.
class _Tray extends StatelessWidget {
  const _Tray({
    required this.hub,
    required this.wide,
    required this.desktop,
    required this.open,
    required this.onToggle,
    required this.onFiles,
    required this.onMedia,
    required this.onFolder,
    required this.onText,
    required this.onClear,
  });

  final TransferHub hub;
  final bool wide;
  final bool desktop;
  final bool open;
  final VoidCallback onToggle;
  final VoidCallback onFiles;
  final VoidCallback onMedia;
  final VoidCallback onFolder;
  final VoidCallback onText;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final ramp = hub.ramp;
    final busy = hub.loading;
    final dark = !wide;
    final fg = dark ? p.base : p.text;
    final sub = dark ? p.base.withValues(alpha: 0.7) : p.muted;
    final ruleColor = dark ? p.base.withValues(alpha: 0.25) : p.rule;

    final (amountNum, unit) = splitBytes(hub.rampBytes);
    Widget amount;
    if (busy) {
      amount = Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LaneTrack(lanes: 2, speed: 0.9, color: dark ? p.base : p.accent),
            const SizedBox(height: 10),
            Text('Picking up files', style: TextStyle(color: sub, fontSize: 14)),
          ],
        ),
      );
    } else if (ramp.isEmpty) {
      amount = Text('Empty', style: HlText.display(wide ? 72 : 52).copyWith(color: sub));
    } else {
      amount = Wrap(
        crossAxisAlignment: WrapCrossAlignment.end,
        spacing: wide ? 22 : 14,
        children: [
          Text.rich(
            TextSpan(
              children: [
                TextSpan(text: amountNum),
                TextSpan(
                  text: ' $unit',
                  style: HlText.display(wide ? 40 : 26).copyWith(color: fg),
                ),
              ],
            ),
            style: HlText.display(wide ? 96 : 60).copyWith(color: fg, height: 0.9),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              fileCount(ramp.length),
              style: TextStyle(color: fg, fontSize: wide ? 18 : 15),
            ),
          ),
        ],
      );
    }

    final canFiles = DeviceTraits.canPickFiles;
    final canFolder = DeviceTraits.canPickFolder;
    final names = ramp.isEmpty
        ? (desktop
              ? 'Add files, or drop them anywhere on this window.'
              : !canFiles && !canFolder
              ? 'This device has no file picker. Share files to Hyperlane from another app, or text from the clipboard. Catching works as usual.'
              : 'Add files, photos, a folder or text.')
        : _summary(ramp.map((i) => _baseName(i.relativePath)).toList());

    final head = Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text('In your hand', style: TextStyle(color: sub, fontSize: 13.5)),
        const SizedBox(width: 16),
        Expanded(
          child: ramp.isNotEmpty && !busy
              ? Text(
                  DeviceTraits.tv
                      ? 'Pick a device above'
                      : dark
                      ? 'Drag up onto a device'
                      : 'Tap a device, or drag this onto one',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: TextStyle(color: sub, fontSize: 13),
                )
              : const SizedBox.shrink(),
        ),
      ],
    );

    final namesLine = ramp.isEmpty
        ? Text(
            names,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: sub, fontSize: 14),
          )
        : _Toggle(
            open: open,
            onTap: onToggle,
            color: sub,
            child: Text(
              names,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: sub, fontSize: 14),
            ),
          );

    final actions = [
      if (canFiles) ('Add files', onFiles, desktop ? (Platform.isMacOS ? 'Cmd O' : 'Ctrl O') : null),
      if (!desktop && canFiles) ('Photos', onMedia, null),
      if (canFolder) ('Add a folder', onFolder, null),
      ('Text from clipboard', onText, null),
      if (ramp.isNotEmpty) ('Empty your hand', onClear, null),
    ];

    final items = open && ramp.isNotEmpty
        ? ConstrainedBox(
            constraints: BoxConstraints(maxHeight: wide ? 220 : 180),
            child: ListView.builder(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              itemCount: ramp.length,
              itemBuilder: (context, i) => _ItemRow(
                name: ramp[i].relativePath,
                size: ramp[i].size,
                fg: fg,
                sub: sub,
                rule: ruleColor,
                onRemove: () => hub.removeFromRamp(i),
              ),
            ),
          )
        : null;

    if (wide) {
      final body = Container(
        decoration: BoxDecoration(
          color: p.base,
          border: Border(top: BorderSide(color: p.rule)),
        ),
        padding: const EdgeInsets.fromLTRB(48, 24, 48, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ?items,
            if (items != null) const SizedBox(height: 18),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (MediaQuery.sizeOf(context).width >= 1000) ...[_Stack(hub: hub), const SizedBox(width: 40)],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [head, const SizedBox(height: 8), amount, const SizedBox(height: 8), namesLine],
                  ),
                ),
                const SizedBox(width: 40),
                SizedBox(
                  width: 250,
                  child: Column(
                    children: [
                      Container(height: 1, color: p.rule),
                      for (final a in actions)
                        _ActionRow(label: a.$1, hint: a.$3, onTap: busy ? null : a.$2, fg: fg, sub: sub, rule: p.rule),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      );
      return _draggable(context, body, ramp.length, busy);
    }

    final cardActions = [
      if (canFiles) ('Files', onFiles),
      if (canFiles) ('Photos', onMedia),
      if (canFolder) ('Folder', onFolder),
      ('Text', onText),
    ];
    final card = Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      color: p.text,
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(child: Container(width: 44, height: 4, color: sub.withValues(alpha: 0.6))),
          const SizedBox(height: 10),
          head,
          const SizedBox(height: 8),
          amount,
          const SizedBox(height: 6),
          namesLine,
          if (items != null) ...[const SizedBox(height: 8), items],
          const SizedBox(height: 10),
          Container(height: 1, color: ruleColor),
          Row(
            children: [
              for (final (i, a) in cardActions.indexed)
                Expanded(
                  child: _CardButton(
                    label: a.$1,
                    onTap: busy ? null : a.$2,
                    fg: fg,
                    rule: i < cardActions.length - 1 ? ruleColor : null,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
    return _draggable(context, card, ramp.length, busy);
  }

  Widget _draggable(BuildContext context, Widget child, int count, bool busy) {
    if (count == 0 || busy) return child;
    final p = HlPalette.of(context);
    final feedback = Material(
      type: MaterialType.transparency,
      child: Container(
        color: p.accent,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        child: Text(fileCount(count), style: HlText.display(26).copyWith(color: p.onAccent)),
      ),
    );
    return Draggable<_Hand>(
      data: const _Hand(),
      feedback: feedback,
      // Hold the label a little above-left of the finger, so the device
      // underneath stays visible. Only the picture moves; the drop point is
      // still the pointer.
      dragAnchorStrategy: (_, _, _) => const Offset(40, 56),
      childWhenDragging: Opacity(opacity: 0.45, child: child),
      child: child,
    );
  }

  static String _baseName(String rel) => p.posix.basename(rel);

  static String _summary(List<String> names) {
    if (names.length <= 3) {
      return names.length == 1 ? names.first : '${names.take(names.length - 1).join(', ')} and ${names.last}';
    }
    return '${names.take(3).join(', ')} and ${names.length - 3} more';
  }
}

/// The names line; tapping it opens the list of items.
class _Toggle extends StatelessWidget {
  const _Toggle({required this.open, required this.onTap, required this.color, required this.child});

  final bool open;
  final VoidCallback onTap;
  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: open ? 'Hide the list' : 'Show each item',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Pressable(
          onTap: onTap,
          child: Row(
            children: [
              Flexible(child: child),
              const SizedBox(width: 10),
              Text(
                open ? 'Hide' : 'Show all',
                style: TextStyle(
                  color: color,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  decoration: TextDecoration.underline,
                  decorationColor: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Paper sheets in a slow bob: the files waiting in your hand.
class _Stack extends StatefulWidget {
  const _Stack({required this.hub});

  final TransferHub hub;

  @override
  State<_Stack> createState() => _StackState();
}

class _StackState extends State<_Stack> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (still) {
      _c.stop();
      _c.value = 0;
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final ramp = widget.hub.ramp;
    final empty = ramp.isEmpty;
    final top = empty ? '' : _topLabel(ramp.first.relativePath);
    final kind = empty
        ? ''
        : (ramp.first.relativePath.contains('/') ? 'FOLDER' : (ramp.first.isText ? 'TEXT' : 'FILE'));
    Widget sheet(double dx, double dy, double turn, {Color? fill, Widget? child}) => Positioned(
      left: dx,
      top: dy,
      child: Transform.rotate(
        angle: turn,
        child: Container(
          width: 140,
          height: 120,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: fill ?? p.surface,
            border: Border.all(color: p.rule),
          ),
          child: child,
        ),
      ),
    );
    return ExcludeSemantics(
      child: SizedBox(
        width: 190,
        height: 150,
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, child) {
            final t = Curves.easeInOut.transform(_c.value < 0.5 ? _c.value * 2 : 2 - _c.value * 2);
            return Transform.translate(offset: Offset(0, empty ? 0 : -6 * t), child: child);
          },
          child: Stack(
            children: [
              sheet(16, 24, -0.12),
              sheet(26, 16, 0.05),
              sheet(
                20,
                8,
                0,
                fill: empty ? p.surface : p.text,
                child: empty
                    ? null
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(kind, style: HlText.mono.copyWith(fontSize: 10, color: p.base)),
                          Text(
                            top,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: p.base, fontSize: 15, fontWeight: FontWeight.w600, height: 1.15),
                          ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _topLabel(String rel) {
    final i = rel.indexOf('/');
    return i > 0 ? rel.substring(0, i) : p.posix.basename(rel);
  }
}

class _ActionRow extends StatefulWidget {
  const _ActionRow({
    required this.label,
    required this.onTap,
    required this.fg,
    required this.sub,
    required this.rule,
    this.hint,
  });

  final String label;
  final String? hint;
  final VoidCallback? onTap;
  final Color fg;
  final Color sub;
  final Color rule;

  @override
  State<_ActionRow> createState() => _ActionRowState();
}

class _ActionRowState extends State<_ActionRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final enabled = widget.onTap != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.label,
      excludeSemantics: true,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Pressable(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            height: 46,
            padding: EdgeInsets.only(left: _hover && enabled ? 8 : 0),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: widget.rule)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.label,
                    style: TextStyle(
                      color: !enabled ? widget.sub : (_hover ? p.accent : widget.fg),
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (widget.hint != null)
                  Text(widget.hint!.toUpperCase(), style: HlText.mono.copyWith(fontSize: 11, color: widget.sub)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CardButton extends StatelessWidget {
  const _CardButton({required this.label, required this.onTap, required this.fg, this.rule});

  final String label;
  final VoidCallback? onTap;
  final Color fg;
  final Color? rule;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: onTap != null,
      child: Pressable(
        onTap: onTap,
        markColor: fg,
        markInset: 4,
        child: Container(
          height: 48,
          alignment: Alignment.center,
          decoration: rule == null
              ? null
              : BoxDecoration(
                  border: Border(right: BorderSide(color: rule!)),
                ),
          child: Text(
            label,
            maxLines: 1,
            style: TextStyle(
              color: onTap == null ? fg.withValues(alpha: 0.5) : fg,
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

/// One item in the opened tray, with a way to put it down.
class _ItemRow extends StatelessWidget {
  const _ItemRow({
    required this.name,
    required this.size,
    required this.fg,
    required this.sub,
    required this.rule,
    required this.onRemove,
  });

  final String name;
  final int size;
  final Color fg;
  final Color sub;
  final Color rule;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final folder = p.posix.dirname(name);
    final base = p.posix.basename(name);
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: rule)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  base,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: fg, fontSize: 14),
                ),
                if (folder != '.')
                  Text(
                    folder,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: HlText.mono.copyWith(color: sub, fontSize: 11),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Text(formatBytes(size), style: HlText.mono.copyWith(color: sub, fontSize: 12)),
          Semantics(
            button: true,
            label: 'Remove $base',
            excludeSemantics: true,
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: Pressable(
                onTap: onRemove,
                child: SizedBox(
                  width: 44,
                  height: 40,
                  child: Center(child: GlyphIcon(Glyph.cross, size: 13, color: sub)),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
