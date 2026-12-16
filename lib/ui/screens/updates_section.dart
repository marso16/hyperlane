import 'package:material_ui/material_ui.dart';

import '../../core/speed.dart';
import '../../update/update_controller.dart';
import '../widgets/glyphs.dart';
import '../theme/palette.dart';
import '../theme/theme.dart';
import '../widgets/lane_marking.dart';
import '../widgets/markers.dart';
import '../widgets/plate_toggle.dart';
import '../widgets/sign_plate.dart';

/// Version info, the "Check on launch" switch and the check / install flow.
class UpdatesSection extends StatelessWidget {
  const UpdatesSection({super.key, required this.controller});

  final UpdateController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final c = controller;
        final p = HlPalette.of(context);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Line(
              label: 'Installed version',
              trailing: Text(
                c.currentVersion.isEmpty ? '...' : 'v${c.currentVersion}',
                style: HlText.mono.copyWith(color: p.muted, fontSize: 14),
              ),
            ),
            if (c.supported)
              _Line(
                label: 'Check on launch',
                trailing: PlateToggle(value: c.autoCheck, onChanged: c.setAutoCheck),
              ),
            const SizedBox(height: 12),
            _Status(controller: c),
          ],
        );
      },
    );
  }
}

class _Status extends StatelessWidget {
  const _Status({required this.controller});

  final UpdateController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final p = HlPalette.of(context);
    final muted = TextStyle(color: p.muted, fontSize: 14, height: 1.4);

    Widget checkButton(String label) => SignPlate(
          style: PlateStyle.outline,
          onPressed: c.check,
          child: Text(label),
        );

    switch (c.stage) {
      case UpdateStage.unsupported:
        return Text('Updates are available in the Android, Windows, macOS and Linux x64 apps.', style: muted);

      case UpdateStage.idle:
        return checkButton('CHECK FOR UPDATES');

      case UpdateStage.checking:
        return _Panel(children: [
          const LaneTrack(lanes: 2, speed: 0.6),
          const SizedBox(height: 12),
          Text('Checking GitHub for a newer version…', style: muted),
        ]);

      case UpdateStage.upToDate:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Container(width: 10, height: 10, color: p.success),
              const SizedBox(width: 10),
              Expanded(child: Text('You are on the latest version.', style: muted)),
            ]),
            const SizedBox(height: 12),
            checkButton('CHECK AGAIN'),
          ],
        );

      case UpdateStage.available:
      case UpdateStage.blocked:
        final u = c.update!;
        return _Panel(children: [
          Row(children: [
            Expanded(
              child: Text('v${u.version} AVAILABLE',
                  style: HlText.sign.copyWith(fontSize: 26, color: p.text)),
            ),
            if (u.preRelease) const CodeTag('PRE', size: 30),
          ]),
          const SizedBox(height: 6),
          Text('${formatBytes(u.asset.size)} download, verified before installing.',
              style: muted),
          const SizedBox(height: 16),
          if (c.stage == UpdateStage.blocked) ...[
            Text(c.message ?? '', style: muted.copyWith(color: p.text)),
            const SizedBox(height: 12),
            SignPlate(onPressed: c.resolveBlocker, child: const Text('ALLOW INSTALLS')),
          ] else
            SignPlate(onPressed: c.install, child: const Text('DOWNLOAD AND INSTALL')),
        ]);

      case UpdateStage.downloading:
        final frac = c.total == 0 ? 0.0 : c.received / c.total;
        return _Panel(children: [
          Row(children: [
            Expanded(
              child: Text('DOWNLOADING v${c.update!.version}',
                  style: HlText.plate.copyWith(color: p.text)),
            ),
            Text('${(frac * 100).floor()}%',
                style: HlText.mono.copyWith(color: p.accent, fontSize: 14)),
          ]),
          const SizedBox(height: 12),
          LaneProgress(value: frac),
          const SizedBox(height: 10),
          Text('${formatBytes(c.received)} of ${formatBytes(c.total)}',
              style: HlText.mono.copyWith(color: p.muted)),
        ]);

      case UpdateStage.installing:
        return _Panel(children: [
          const LaneTrack(lanes: 2, speed: 0.6),
          const SizedBox(height: 12),
          Text('Verified. Handing over to the installer…', style: muted),
        ]);

      case UpdateStage.failed:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: p.surface,
                border: Border(left: BorderSide(color: p.error, width: 4)),
              ),
              child: Text(c.message ?? 'Update failed.', style: muted.copyWith(color: p.text)),
            ),
            const SizedBox(height: 12),
            checkButton('TRY AGAIN'),
          ],
        );
    }
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      color: HlPalette.of(context).surface,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.label, required this.trailing});
  final String label;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 2),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      color: p.surface,
      child: Row(children: [
        Expanded(child: Text(label, style: TextStyle(color: p.text, fontSize: 15))),
        trailing,
      ]),
    );
  }
}

/// Thin amber strip shown above every screen when an update is ready.
class UpdateBanner extends StatelessWidget {
  const UpdateBanner({super.key, required this.controller, required this.onOpen});

  final UpdateController controller;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final p = HlPalette.of(context);
        final show = controller.showBanner;
        return AnimatedSize(
          duration: const Duration(milliseconds: 200),
          child: !show
              ? const SizedBox(width: double.infinity)
              : Material(
                  color: p.accent,
                  child: SafeArea(
                    bottom: false,
                    child: Row(children: [
                      Expanded(
                        child: InkWell(
                          onTap: onOpen,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(20, 10, 8, 10),
                            child: Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    'UPDATE READY  ·  v${controller.update!.version}',
                                    style: HlText.plate.copyWith(fontSize: 15, color: p.onAccent),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                GlyphIcon(Glyph.arrow, size: 16, color: p.onAccent),
                              ],
                            ),
                          ),
                        ),
                      ),
                      Semantics(
                        button: true,
                        label: 'Dismiss',
                        child: InkWell(
                          onTap: controller.dismissBanner,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                            child: Text('LATER',
                                style: HlText.marker.copyWith(color: p.onAccent)),
                          ),
                        ),
                      ),
                    ]),
                  ),
                ),
        );
      },
    );
  }
}
