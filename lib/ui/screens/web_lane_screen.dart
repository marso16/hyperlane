import 'package:material_ui/material_ui.dart';

import '../../services/transfer_hub.dart';
import '../../services/web_lane.dart';
import '../format.dart';
import '../theme/palette.dart';
import '../theme/theme.dart';
import '../widgets/glyphs.dart';
import '../widgets/markers.dart';
import '../widgets/plate_toggle.dart';
import '../widgets/pressable.dart';
import '../widgets/qr_plate.dart';
import '../widgets/screen_frame.dart';

/// Opens the browser page screen over the current one.
Future<void> openWebLaneScreen(BuildContext context, {required WebLane web, required TransferHub hub}) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => WebLaneScreen(web: web, hub: hub),
    ),
  );
}

/// No app needed: opens a page on this network that any browser can use to
/// take what is in your hand and pass you files.
class WebLaneScreen extends StatelessWidget {
  const WebLaneScreen({super.key, required this.web, required this.hub});

  final WebLane web;
  final TransferHub hub;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Scaffold(
      backgroundColor: p.base,
      body: ListenableBuilder(
        listenable: Listenable.merge([web, hub, hub.lan]),
        builder: (context, _) => ScreenFrame(
          leading: _BackLink(onTap: () => Navigator.of(context).maybePop()),
          title: 'Open in a browser',
          caption: 'For a device without Hyperlane, on this network.',
          children: web.isOpen ? _open(context, p) : _closed(context, p),
        ),
      ),
    );
  }

  List<Widget> _closed(BuildContext context, HlPalette p) {
    return [
      Text(
        'Hyperlane opens a small page on this device. A phone, tablet or computer on the same Wi-Fi '
        'opens it in its browser, with no app. It can take what is in your hand, and pass you files: '
        'you still choose Catch it or Not now.',
        style: TextStyle(color: p.text, fontSize: 16, height: 1.5),
      ),
      const SizedBox(height: 22),
      ActionLine(
        label: 'Open the page',
        detail: 'It stays open until you close it here, or close Hyperlane.',
        accent: true,
        autofocus: true,
        onTap: web.open,
        trailing: GlyphIcon(Glyph.arrow, size: 16, color: p.accent),
      ),
      if (web.error != null) ...[
        const SizedBox(height: 12),
        Text(web.error!, style: TextStyle(color: p.error, fontSize: 14)),
      ],
      const SizedBox(height: 28),
      Text(
        'A browser is slower than the app: one connection instead of several, and no picking up '
        'where it left off if the Wi-Fi drops.',
        style: TextStyle(color: p.muted, fontSize: 13.5, height: 1.45),
      ),
    ];
  }

  List<Widget> _open(BuildContext context, HlPalette p) {
    final wide = MediaQuery.sizeOf(context).width >= 720;
    final links = web.links;
    final hand = hub.ramp;
    final handBytes = hub.rampBytes;
    final (n, unit) = splitBytes(handBytes);

    final address = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Type this into its browser', style: TextStyle(color: p.muted, fontSize: 14)),
        const SizedBox(height: 8),
        if (links.isEmpty)
          Text('No network. Join a Wi-Fi network first.', style: TextStyle(color: p.error, fontSize: 15))
        else
          SelectableText(
            links.first.replaceFirst('http://', ''),
            style: HlText.mono.copyWith(color: p.text, fontSize: wide ? 26 : 19, fontWeight: FontWeight.w600),
          ),
        for (final l in links.skip(1)) ...[
          const SizedBox(height: 6),
          SelectableText(
            'or ${l.replaceFirst('http://', '')}',
            style: HlText.mono.copyWith(color: p.muted, fontSize: 14),
          ),
        ],
        const SizedBox(height: 12),
        Text(
          'Or scan the code with its camera. The last part of the address is a one-time code: '
          'without it, the page does not open.',
          style: TextStyle(color: p.muted, fontSize: 13.5, height: 1.45),
        ),
      ],
    );
    final qr = links.isEmpty
        ? null
        : QrPlate(data: links.first, size: wide ? 196 : 172, label: 'QR code that opens the page');

    final visitors = web.visitors.entries.toList()..sort((a, b) => b.value.compareTo(a.value));

    return [
      if (wide && qr != null)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: address),
            const SizedBox(width: 36),
            qr,
          ],
        )
      else ...[
        address,
        if (qr != null) ...[const SizedBox(height: 18), Align(alignment: Alignment.centerLeft, child: qr)],
      ],
      const SizedBox(height: 36),
      const SectionMarker('What the page can do'),
      _Switch(
        label: 'Take what is in your hand',
        detail: hand.isEmpty
            ? 'Your hand is empty. Add files on Pass and they show up on the page.'
            : 'Now: ${fileCount(hand.length)}, $n $unit.',
        value: web.allowTake,
        onChanged: web.setAllowTake,
      ),
      _Switch(
        label: 'Pass you files',
        detail: 'Each time, you choose Catch it or Not now.',
        value: web.allowGive,
        onChanged: web.setAllowGive,
      ),
      const SizedBox(height: 36),
      const SectionMarker('Opened by'),
      if (visitors.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text('Nobody yet.', style: TextStyle(color: p.muted, fontSize: 14)),
        )
      else
        for (final v in visitors)
          RuleRow(
            label: formatAgo(v.value),
            labelWidth: 110,
            child: Text(v.key, style: HlText.mono.copyWith(color: p.text, fontSize: 15)),
          ),
      const SizedBox(height: 28),
      Text(
        'Plain HTTP, not encrypted. Anyone on this network who has the link can use the page while '
        'it is open, so close it when you are done.',
        style: TextStyle(color: p.muted, fontSize: 13.5, height: 1.45),
      ),
      const SizedBox(height: 12),
      ActionLine(label: 'Close the page', onTap: web.close),
    ];
  }
}

class _Switch extends StatelessWidget {
  const _Switch({required this.label, required this.detail, required this.value, required this.onChanged});

  final String label;
  final String detail;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.line)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(color: p.text, fontSize: 16, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(detail, style: TextStyle(color: p.muted, fontSize: 13.5, height: 1.4)),
              ],
            ),
          ),
          const SizedBox(width: 16),
          PlateToggle(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _BackLink extends StatelessWidget {
  const _BackLink({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Align(
      alignment: Alignment.centerLeft,
      child: Semantics(
        button: true,
        label: 'Back',
        excludeSemantics: true,
        child: Pressable(
          markInset: -5,
          onTap: onTap,
          child: SizedBox(
            height: 44,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                GlyphIcon(Glyph.back, size: 18, color: p.text),
                const SizedBox(width: 8),
                Text(
                  'Back',
                  style: TextStyle(color: p.text, fontSize: 15, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
