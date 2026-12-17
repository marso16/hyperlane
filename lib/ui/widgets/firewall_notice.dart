import 'package:material_ui/material_ui.dart';

import '../../services/firewall.dart';
import '../theme/palette.dart';
import '../theme/theme.dart';
import 'lane_marking.dart';
import 'sign_plate.dart';

/// Explains, in plain words, when Windows Firewall keeps other devices out,
/// and offers the fix. Shows nothing while the way is open.
class FirewallNotice extends StatelessWidget {
  const FirewallNotice({super.key, required this.firewall});

  final FirewallMonitor firewall;

  Future<void> _fix(BuildContext context, {bool includePublic = false}) async {
    final messenger = ScaffoldMessenger.of(context);
    final ok = await firewall.fix(includePublic: includePublic);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(ok
            ? 'Hyperlane is allowed now. Other devices can reach this PC.'
            : 'The firewall did not change. Try again and choose Yes in the Windows prompt.'),
      ));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: firewall,
      builder: (context, _) {
        final s = firewall.status;
        if (s == null || !s.closed) return const SizedBox.shrink();
        final p = HlPalette.of(context);

        final String title;
        final String body;
        if (s.publicNetwork) {
          title = 'This network is set to Public';
          body = 'Windows keeps Hyperlane closed on public networks, so other devices '
              'cannot see this PC or send files to it. On your home or office network, '
              'set it to Private in Windows Settings, then come back here.';
        } else if (s.blocked) {
          title = 'Windows Firewall blocks Hyperlane';
          body = 'Other devices cannot see this PC or send files to it. This usually '
              'happens when the first "allow access" prompt was cancelled.';
        } else {
          title = 'Windows Firewall has not allowed Hyperlane';
          body = 'Other devices cannot see this PC or send files to it until Hyperlane '
              'is allowed on this network.';
        }

        return Padding(
          padding: const EdgeInsets.only(bottom: 24),
          child: Container(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
            decoration: BoxDecoration(
              color: p.surface,
              border: Border(left: BorderSide(color: p.error, width: 4)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(title, style: HlText.plate.copyWith(fontSize: 17, color: p.text)),
                const SizedBox(height: 8),
                Text(body, style: TextStyle(color: p.muted, fontSize: 14, height: 1.45)),
                const SizedBox(height: 16),
                if (firewall.fixing) ...[
                  const LaneTrack(lanes: 2, speed: 0.8),
                  const SizedBox(height: 10),
                  Text(
                    'Windows asks for permission now. Choose Yes to allow Hyperlane.',
                    style: TextStyle(color: p.muted, fontSize: 13),
                  ),
                ] else if (s.publicNetwork)
                  Row(
                    children: [
                      Expanded(
                        child: SignPlate(
                          onPressed: firewall.openNetworkSettings,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                          child: const Center(child: Text('Network settings')),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: SignPlate(
                          style: PlateStyle.outline,
                          onPressed: () => _fix(context, includePublic: true),
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                          child: const Center(child: Text('Allow anyway')),
                        ),
                      ),
                    ],
                  )
                else
                  SignPlate(
                    onPressed: () => _fix(context),
                    child: const Row(
                      children: [
                        Expanded(child: Text('Allow Hyperlane')),
                        Text('Admin', style: TextStyle(fontSize: 12, letterSpacing: 2)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
