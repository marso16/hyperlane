import 'package:material_ui/material_ui.dart';

import '../../services/lan_service.dart';
import '../../update/update_controller.dart';
import '../theme/palette.dart';
import '../theme/theme.dart';
import '../widgets/markers.dart';
import '../widgets/screen_frame.dart';
import 'updates_section.dart';

/// Settings. Device and transfer values become editable in M3.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({
    super.key,
    required this.lan,
    required this.themeMode,
    required this.onThemeMode,
    required this.updates,
  });

  final LanService lan;
  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeMode;
  final UpdateController updates;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: lan,
      builder: (context, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    return ScreenFrame(
      title: 'Settings',
      caption: 'Tune the lane.',
      children: [
        const SectionMarker('Device'),
        const SizedBox(height: 12),
        _Row(label: 'Name', value: lan.identity.name),
        _Row(label: 'Save to', value: 'Downloads/Hyperlane'),
        const SizedBox(height: 28),
        const SectionMarker('Transfer'),
        const SizedBox(height: 12),
        const _Row(label: 'Parallel lanes', value: '4', mono: true),
        _Row(label: 'Port', value: '${lan.port}', mono: true),
        const SizedBox(height: 28),
        const SectionMarker('Look'),
        const SizedBox(height: 12),
        _ThemeSwitch(value: themeMode, onChanged: onThemeMode),
        const SizedBox(height: 28),
        const SectionMarker('Updates'),
        const SizedBox(height: 12),
        UpdatesSection(controller: updates),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.value, this.mono = false});

  final String label;
  final String value;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 2),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      color: p.surface,
      child: Row(
        children: [
          Expanded(child: Text(label, style: TextStyle(color: p.text, fontSize: 15))),
          Text(
            value,
            style: mono
                ? HlText.mono.copyWith(color: p.muted, fontSize: 14)
                : TextStyle(color: p.muted, fontSize: 15),
          ),
        ],
      ),
    );
  }
}

/// Three-way segmented switch made of flat rectangular segments with an
/// amber bar under the active one (no pills, no circles).
class _ThemeSwitch extends StatelessWidget {
  const _ThemeSwitch({required this.value, required this.onChanged});

  final ThemeMode value;
  final ValueChanged<ThemeMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    const options = [
      (ThemeMode.dark, 'ASPHALT'),
      (ThemeMode.light, 'CONCRETE'),
      (ThemeMode.system, 'SYSTEM'),
    ];
    return Row(
      children: [
        for (final (mode, label) in options)
          Expanded(
            child: Semantics(
              button: true,
              selected: mode == value,
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: () => onChanged(mode),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    margin: const EdgeInsets.only(right: 2),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    decoration: BoxDecoration(
                      color: mode == value ? p.raised : p.surface,
                      border: Border(
                        bottom: BorderSide(
                          color: mode == value ? p.accent : Colors.transparent,
                          width: 3,
                        ),
                      ),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      label,
                      style: HlText.plate.copyWith(
                        fontSize: 15,
                        color: mode == value ? p.text : p.muted,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
