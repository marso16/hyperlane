import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/support.dart';
import '../../services/lan_service.dart';
import '../../services/settings_store.dart';
import '../../services/storage.dart';
import '../../update/update_controller.dart';
import '../theme/palette.dart';
import '../theme/theme.dart';
import '../widgets/glyphs.dart';
import '../widgets/markers.dart';
import '../widgets/plate_toggle.dart';
import '../widgets/qr_plate.dart';
import '../widgets/screen_frame.dart';
import '../widgets/sign_plate.dart';
import 'updates_section.dart';

/// Settings: device name, save folder, lanes, theme and updates.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.lan,
    required this.settings,
    required this.updates,
  });

  final LanService lan;
  final SettingsStore settings;
  final UpdateController updates;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final Future<String> _defaultDir = Storage.defaultSaveDir();

  SettingsStore get _s => widget.settings;
  bool get _desktop => !Platform.isAndroid && !Platform.isIOS;

  Future<void> _editName() async {
    final name = await showDialog<_NameResult>(
      context: context,
      builder: (_) => _NameDialog(current: widget.lan.identity.name, custom: _s.deviceName != null),
    );
    if (name == null) return;
    _s.setDeviceName(name.value);
    await widget.lan.rename(name.value);
  }

  Future<void> _pickFolder() async {
    try {
      final uri = await FilePicker.pickDirectory(dialogTitle: 'Save received files in');
      if (uri != null) _s.setSaveDir(uri.toFilePath());
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not open the folder picker: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([widget.lan, _s]),
      builder: (context, _) => ScreenFrame(
        title: 'Settings',
        caption: 'Name, folder, lanes and look.',
        children: [
          const SectionMarker('Device'),
          const SizedBox(height: 4),
          _Row(
            label: 'Name',
            hint: 'How other devices see this one.',
            value: widget.lan.identity.name,
            onTap: _editName,
          ),
          FutureBuilder<String>(
            future: _defaultDir,
            builder: (context, snap) => _Row(
              label: 'Save to',
              hint: _desktop ? null : 'Received files go to the Download folder.',
              value: _s.saveDir ?? snap.data ?? '...',
              mono: true,
              onTap: _desktop ? _pickFolder : null,
              trailing: _desktop && _s.saveDir != null
                  ? _SmallAction(label: 'Reset', onTap: () => _s.setSaveDir(null))
                  : null,
            ),
          ),
          const SizedBox(height: 36),
          const SectionMarker('Transfer'),
          const SizedBox(height: 4),
          _Row(
            label: 'Parallel lanes',
            hint: 'Connections per transfer. 4 suits most networks.',
            value: '',
            trailing: _Stepper(
              value: _s.streams,
              min: SettingsStore.minStreams,
              max: SettingsStore.maxStreams,
              onChanged: _s.setStreams,
            ),
          ),
          _Row(label: 'Port', value: '${widget.lan.port}', mono: true),
          const SizedBox(height: 36),
          const SectionMarker('Paired devices'),
          const SizedBox(height: 4),
          if (_s.formerlyTrusted.isNotEmpty)
            _Row(
              label: 'Pair again: ${_s.formerlyTrusted.join(', ')}',
              hint: 'This version recognises devices by their keys, so devices trusted '
                  'in 1.0 need pairing once. Use "Pair first" on Pass.',
              value: '',
              trailing: _SmallAction(label: 'Got it', onTap: _s.dismissFormerlyTrusted),
            ),
          if (_s.paired.isEmpty)
            const _Row(
              label: 'None yet',
              hint: 'Pair your own devices with "Pair first" on Pass: both screens show a '
                  'code to compare. Paired devices can pass to you without asking.',
              value: '',
            )
          else ...[
            for (final e in _s.paired.entries)
              _PairedDeviceRow(
                deviceId: e.key,
                device: e.value,
                onAutoAcceptChanged: (v) => _s.setAutoAccept(e.key, v),
                onRuleChanged: (r) => _s.setAcceptRule(e.key, r),
                onFolderChanged: (f) => _s.setReceiveFolder(e.key, f),
                onUnpair: () => _s.unpair(e.key),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Every transfer is encrypted. Pairing adds proof that a device is the one '
                'you paired: nothing else can use its name or pass as it.',
                style: TextStyle(color: HlPalette.of(context).muted, fontSize: 13, height: 1.4),
              ),
            ),
          ],
          const SizedBox(height: 36),
          const SectionMarker('Look'),
          const SizedBox(height: 4),
          _ThemeSwitch(value: _s.themeMode, onChanged: _s.setThemeMode),
          const SizedBox(height: 36),
          const SectionMarker('Updates'),
          const SizedBox(height: 4),
          UpdatesSection(controller: widget.updates),
          const SizedBox(height: 36),
          const SectionMarker('Support Hyperlane'),
          const SizedBox(height: 4),
          Text(
            'Hyperlane is free, with no ads and no tracking. If it saves you time, '
            'a donation helps keep it going.',
            style: TextStyle(color: HlPalette.of(context).muted, fontSize: 13.5, height: 1.45),
          ),
          const SizedBox(height: 4),
          for (final d in donationAddresses) _DonationPanel(donation: d),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.label,
    required this.value,
    this.hint,
    this.mono = false,
    this.onTap,
    this.trailing,
  });

  final String label;
  final String value;
  final String? hint;
  final bool mono;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final valueStyle = mono
        ? HlText.mono.copyWith(color: p.muted, fontSize: 13)
        : TextStyle(color: p.muted, fontSize: 15);
    // Long values (folder paths) go on their own line under the label.
    final below = value.length > 24;
    final row = Container(
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.line))),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: TextStyle(color: p.text, fontSize: 16, fontWeight: FontWeight.w600)),
                if (hint != null) ...[
                  const SizedBox(height: 2),
                  Text(hint!, style: TextStyle(color: p.muted, fontSize: 13, height: 1.35)),
                ],
                if (below) ...[
                  const SizedBox(height: 4),
                  Text(value, style: valueStyle),
                ],
              ],
            ),
          ),
          if (value.isNotEmpty && !below) ...[
            const SizedBox(width: 12),
            Text(value, style: valueStyle),
          ],
          if (trailing != null) ...[const SizedBox(width: 12), trailing!],
          if (onTap != null) ...[
            const SizedBox(width: 12),
            GlyphIcon(Glyph.arrow, size: 16, color: p.accent),
          ],
        ],
      ),
    );
    if (onTap == null) return row;
    return Semantics(
      button: true,
      label: label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: row),
      ),
    );
  }
}

class _SmallAction extends StatelessWidget {
  const _SmallAction({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Semantics(
      button: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40, minWidth: 40),
            child: Align(
              widthFactor: 1,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(label, style: TextStyle(color: p.accent, fontSize: 14, fontWeight: FontWeight.w600)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// `[-] 4 [+]` with square buttons.
class _Stepper extends StatelessWidget {
  const _Stepper({required this.value, required this.min, required this.max, required this.onChanged});

  final int value;
  final int min;
  final int max;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    Widget button(Glyph g, String label, int to, bool enabled) => Semantics(
          key: ValueKey(g == Glyph.plus ? 'lanes+' : 'lanes-'),
          button: true,
          label: label,
          enabled: enabled,
          child: MouseRegion(
            cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
            child: GestureDetector(
              onTap: enabled ? () => onChanged(to) : null,
              child: Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  border: Border.all(color: enabled ? p.rule : p.line),
                ),
                child: GlyphIcon(g, size: 14, color: enabled ? p.text : p.muted.withValues(alpha: 0.4)),
              ),
            ),
          ),
        );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        button(Glyph.minus, 'Fewer lanes', value - 1, value > min),
        SizedBox(
          width: 44,
          child: Text(
            '$value',
            textAlign: TextAlign.center,
            style: HlText.display(28).copyWith(color: p.text),
          ),
        ),
        button(Glyph.plus, 'More lanes', value + 1, value < max),
      ],
    );
  }
}

/// Dark, Light or System, as three words; the chosen one is blue and
/// underlined.
class _ThemeSwitch extends StatelessWidget {
  const _ThemeSwitch({required this.value, required this.onChanged});

  final ThemeMode value;
  final ValueChanged<ThemeMode> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: _Words<ThemeMode>(
        value: value,
        onChanged: onChanged,
        options: const [
          (ThemeMode.dark, 'Dark'),
          (ThemeMode.light, 'Light'),
          (ThemeMode.system, 'System'),
        ],
        size: 22,
      ),
    );
  }
}

/// A choice of one from a few words, set in a row.
class _Words<T> extends StatelessWidget {
  const _Words({required this.value, required this.onChanged, required this.options, this.size = 15});

  final T value;
  final ValueChanged<T> onChanged;
  final List<(T, String)> options;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Wrap(
      spacing: size * 1.2,
      children: [
        for (final (v, label) in options)
          Semantics(
            button: true,
            selected: v == value,
            label: label,
            excludeSemantics: true,
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onChanged(v),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: size,
                          fontWeight: v == value ? FontWeight.w600 : FontWeight.w500,
                          letterSpacing: size > 18 ? -size * 0.02 : 0,
                          color: v == value ? p.accent : p.muted,
                        ),
                      ),
                      const SizedBox(height: 4),
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        height: 2,
                        width: v == value ? size * 1.4 : 0,
                        color: p.accent,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// The new name, or null in [value] to go back to the platform's name.
class _NameResult {
  const _NameResult(this.value);
  final String? value;
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.current, required this.custom});
  final String current;
  final bool custom;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _text = TextEditingController(text: widget.current);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _save() {
    final v = _text.text.trim();
    Navigator.of(context).pop(_NameResult(v.isEmpty ? null : v));
  }

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.zero,
      borderSide: BorderSide(color: p.rule),
    );
    return Dialog(
      backgroundColor: p.surface,
      insetPadding: const EdgeInsets.all(20),
      shape: const RoundedRectangleBorder(),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Device name', style: HlText.display(28).copyWith(color: p.text)),
              const SizedBox(height: 8),
              Text(
                'Shown under Around you on other devices.',
                style: TextStyle(color: p.muted, fontSize: 14, height: 1.4),
              ),
              const SizedBox(height: 18),
              TextField(
                controller: _text,
                autofocus: true,
                maxLength: 48,
                style: TextStyle(fontSize: 18, color: p.text),
                cursorColor: p.accent,
                onSubmitted: (_) => _save(),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: p.base,
                  counterStyle: HlText.mono.copyWith(color: p.muted, fontSize: 11),
                  border: border,
                  enabledBorder: border,
                  focusedBorder: border.copyWith(borderSide: BorderSide(color: p.accent, width: 2)),
                ),
              ),
              if (widget.custom) ...[
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerLeft,
                  child: _SmallAction(
                    label: 'Use the device name',
                    onTap: () => Navigator.of(context).pop(const _NameResult(null)),
                  ),
                ),
              ],
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: SignPlate(
                      style: PlateStyle.outline,
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Center(child: Text('Cancel')),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SignPlate(
                      onPressed: _save,
                      child: const Center(child: Text('Save')),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One donation address: coin and network, the address, copy and QR.
class _DonationPanel extends StatefulWidget {
  const _DonationPanel({required this.donation});
  final DonationAddress donation;

  @override
  State<_DonationPanel> createState() => _DonationPanelState();
}

class _DonationPanelState extends State<_DonationPanel> {
  bool _qr = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.donation.address));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text('${widget.donation.coin} address copied. Send on ${widget.donation.network} only.'),
      ));
  }

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final d = widget.donation;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.line))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(children: [
                    TextSpan(text: d.coin, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: p.text)),
                    TextSpan(text: '  on ${d.network}', style: TextStyle(fontSize: 14, color: p.muted)),
                  ]),
                ),
              ),
              _SmallAction(label: 'Copy', onTap: _copy),
              const SizedBox(width: 8),
              _SmallAction(label: _qr ? 'Hide' : 'QR', onTap: () => setState(() => _qr = !_qr)),
            ],
          ),
          const SizedBox(height: 6),
          SelectableText(d.address, style: HlText.mono.copyWith(color: p.muted, fontSize: 12.5)),
          if (_qr) ...[
            const SizedBox(height: 4),
            QrPlate(data: d.address, size: 168, label: 'QR code of the ${d.coin} donation address'),
            const SizedBox(height: 8),
            Text(
              'Send only ${d.coin} on the ${d.network} network to this address. '
              'Anything else is lost.',
              style: TextStyle(color: p.muted, fontSize: 12.5, height: 1.4),
            ),
          ],
        ],
      ),
    );
  }
}

/// Row for a paired device with accept rule and folder controls.
class _PairedDeviceRow extends StatefulWidget {
  const _PairedDeviceRow({
    required this.deviceId,
    required this.device,
    required this.onAutoAcceptChanged,
    required this.onRuleChanged,
    required this.onFolderChanged,
    required this.onUnpair,
  });

  final String deviceId;
  final PairedDevice device;
  final ValueChanged<bool> onAutoAcceptChanged;
  final ValueChanged<AcceptRule> onRuleChanged;
  final ValueChanged<String?> onFolderChanged;
  final VoidCallback onUnpair;

  @override
  State<_PairedDeviceRow> createState() => _PairedDeviceRowState();
}

class _PairedDeviceRowState extends State<_PairedDeviceRow> {
  late AcceptRule _rule;
  String? _folder;
  bool _editingFolder = false;
  late final _folderCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _rule = widget.device.acceptRule;
    _folder = widget.device.receiveFolder;
    _folderCtrl.text = _folder ?? '';
  }

  @override
  void dispose() {
    _folderCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.line))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 400;
              return narrow
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(widget.device.name, style: TextStyle(color: p.text, fontSize: 16, fontWeight: FontWeight.w600)),
                                  const SizedBox(height: 2),
                                  Text(
                                    _ruleLabel(_rule),
                                    style: TextStyle(color: p.muted, fontSize: 12.5),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        _RuleSegmented(value: _rule, onChanged: (v) {
                          setState(() => _rule = v);
                          widget.onRuleChanged(v);
                        }),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            PlateToggle(value: widget.device.autoAccept, onChanged: widget.onAutoAcceptChanged),
                            const SizedBox(width: 10),
                            _SmallAction(label: 'Unpair', onTap: widget.onUnpair),
                          ],
                        ),
                      ],
                    )
                  : Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(widget.device.name, style: TextStyle(color: p.text, fontSize: 16, fontWeight: FontWeight.w600)),
                              const SizedBox(height: 2),
                              Text(
                                _ruleLabel(_rule),
                                style: TextStyle(color: p.muted, fontSize: 12.5),
                              ),
                            ],
                          ),
                        ),
                        _RuleSegmented(value: _rule, onChanged: (v) {
                          setState(() => _rule = v);
                          widget.onRuleChanged(v);
                        }),
                        const SizedBox(width: 10),
                        PlateToggle(value: widget.device.autoAccept, onChanged: widget.onAutoAcceptChanged),
                        const SizedBox(width: 10),
                        _SmallAction(label: 'Unpair', onTap: widget.onUnpair),
                      ],
                    );
            },
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              SizedBox(
                width: 80,
                child: Text('Folder', style: TextStyle(color: p.muted, fontSize: 13)),
              ),
              Expanded(
                child: _editingFolder
                    ? Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _folderCtrl,
                              style: TextStyle(color: p.text, fontSize: 13),
                              decoration: InputDecoration(
                                isDense: true,
                                hintText: 'Default (Downloads/Hyperlane)',
                                hintStyle: TextStyle(color: p.muted, fontSize: 13),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.zero,
                                  borderSide: BorderSide(color: p.rule),
                                ),
                                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              ),
                              onSubmitted: (_) => _saveFolder(),
                            ),
                          ),
                          const SizedBox(width: 8),
                          _SmallAction(label: 'Save', onTap: _saveFolder),
                          const SizedBox(width: 4),
                          _SmallAction(label: 'Cancel', onTap: _cancelFolder),
                        ],
                      )
                    : Row(
                        children: [
                          Expanded(
                            child: Text(
                              _folder ?? 'Default (Downloads/Hyperlane)',
                              style: HlText.mono.copyWith(color: _folder != null ? p.text : p.muted, fontSize: 12),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          _SmallAction(label: _folder != null ? 'Clear' : 'Set', onTap: _editFolder),
                        ],
                      ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _editFolder() {
    setState(() {
      _editingFolder = true;
      _folderCtrl.text = _folder ?? '';
    });
  }

  void _cancelFolder() {
    setState(() {
      _editingFolder = false;
      _folderCtrl.text = _folder ?? '';
    });
  }

  void _saveFolder() {
    final v = _folderCtrl.text.trim();
    setState(() {
      _folder = v.isEmpty ? null : v;
      _editingFolder = false;
    });
    widget.onFolderChanged(_folder);
  }

  static String _ruleLabel(AcceptRule rule) {
    switch (rule) {
      case AcceptRule.always:
        return 'Always accept';
      case AcceptRule.mediaOnly:
        return 'Only photos & videos';
      case AcceptRule.ask:
        return 'Always ask';
    }
  }
}

/// Always, Media or Ask, for one paired device.
class _RuleSegmented extends StatelessWidget {
  const _RuleSegmented({required this.value, required this.onChanged});
  final AcceptRule value;
  final ValueChanged<AcceptRule> onChanged;

  @override
  Widget build(BuildContext context) {
    return _Words<AcceptRule>(
      value: value,
      onChanged: onChanged,
      options: const [
        (AcceptRule.always, 'Always'),
        (AcceptRule.mediaOnly, 'Media'),
        (AcceptRule.ask, 'Ask'),
      ],
    );
  }
}
