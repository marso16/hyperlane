import 'package:material_ui/material_ui.dart';

import '../../core/connect_code.dart';
import '../../services/lan_service.dart';
import '../../services/transfer_hub.dart';
import '../format.dart';
import '../theme/palette.dart';
import '../theme/theme.dart';
import '../../services/hotspot_service.dart';
import '../../services/web_lane.dart';
import 'web_lane_screen.dart';
import '../widgets/device_plate.dart' show osName;
import '../widgets/firewall_notice.dart';
import '../widgets/glyphs.dart';
import '../widgets/markers.dart';
import '../widgets/offer_dialog.dart';
import '../widgets/qr_plate.dart';
import '../widgets/screen_frame.dart';
import '../widgets/transit_widgets.dart';
import 'hotspot_screen.dart';
import 'hotspot_scan_screen.dart';
import 'transit_screen.dart';
import '../widgets/pressable.dart';

/// Catch: files passed to you arrive here. Waiting offers come first, then
/// how other devices find this one: its name, its address and a code.
class ExitScreen extends StatelessWidget {
  const ExitScreen({
    super.key,
    required this.lan,
    required this.hub,
    this.hotspot,
    this.web,
  });

  final LanService lan;
  final TransferHub hub;
  final HotspotService? hotspot;

  /// The page for browsers (No app needed).
  final WebLane? web;

  Future<void> _answer(BuildContext context, PendingOffer offer) async {
    final t = await showOfferDialog(context, hub, offer);
    if (t != null && context.mounted) await openTransit(context, hub, t);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([lan, hub, ?web]),
      builder: (context, _) {
        final p = HlPalette.of(context);
        final wide = MediaQuery.sizeOf(context).width >= 720;
        final id = lan.identity;
        final (statusColor, statusText) = switch (lan.status) {
          LanStatus.online => (p.success, 'Visible on this network'),
          LanStatus.starting => (p.accent, 'Starting'),
          LanStatus.failed => (p.error, 'Not visible'),
        };
        final hasCode = lan.addresses.isNotEmpty;
        final addresses = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (lan.addresses.isEmpty)
              const RuleRow(label: 'Address', child: Text('No network'))
            else
              for (final a in lan.addresses)
                RuleRow(label: 'Address', child: SelectableText(a.address, style: HlText.mono.copyWith(color: p.text, fontSize: 15))),
            RuleRow(label: 'Port', child: Text('${lan.port}', style: HlText.mono.copyWith(color: p.text, fontSize: 15))),
            const SizedBox(height: 12),
            Text(
              hasCode
                  ? 'If this device does not appear on the other one, scan this code with '
                      'Hyperlane on a phone, or type the address under "Type a code or address".'
                  : 'If this device does not appear on the other one, type this address '
                      'under "Type a code or address" there.',
              style: TextStyle(color: p.muted, fontSize: 13, height: 1.45),
            ),
          ],
        );
        final qr = hasCode
            ? QrPlate(
                size: wide ? 196 : 172,
                data: ConnectCode(
                  addresses: [for (final a in lan.addresses) a.address],
                  port: lan.port,
                ).encode(),
              )
            : null;

        return ScreenFrame(
          title: 'Catch',
          caption: 'Files passed to you land here.',
          children: [
            FirewallNotice(firewall: lan.firewall),
            ..._incoming(context, p),
            const SizedBox(height: 36),
            Text('Others see you as', style: TextStyle(color: p.muted, fontSize: 14)),
            const SizedBox(height: 8),
            Text(
              id.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: HlText.display(wide ? 56 : 40).copyWith(color: p.text),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Container(width: 8, height: 8, color: statusColor),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    '$statusText, as ${osName(id.osCode)}',
                    style: TextStyle(color: p.text, fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            if (lan.status == LanStatus.failed && lan.error != null) ...[
              const SizedBox(height: 10),
              Text(lan.error!, style: TextStyle(color: p.error, fontSize: 14)),
            ],
            const SizedBox(height: 36),
            const SectionMarker('Reach this device directly'),
            if (wide && qr != null)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: addresses),
                  const SizedBox(width: 36),
                  Padding(padding: const EdgeInsets.only(top: 18), child: qr),
                ],
              )
            else ...[
              addresses,
              if (qr != null) ...[const SizedBox(height: 18), Align(alignment: Alignment.centerLeft, child: qr)],
            ],
            if (web != null) ...[
              const SizedBox(height: 36),
              const SectionMarker('No app? A browser works too'),
              ActionLine(
                label: web!.isOpen ? 'The page is open' : 'Open a page for a browser',
                detail: web!.isOpen
                    ? (web!.links.isEmpty ? 'No network yet.' : web!.links.first.replaceFirst('http://', ''))
                    : 'Any phone or computer on this network can pass you files, or take what is in your hand.',
                accent: web!.isOpen,
                onTap: () => openWebLaneScreen(context, web: web!, hub: hub),
                trailing: GlyphIcon(Glyph.arrow, size: 16, color: web!.isOpen ? p.accent : p.muted),
              ),
            ],
            const SizedBox(height: 36),
            const SectionMarker('No router? Off the grid'),
            ActionLine(
              label: 'Make a hotspot',
              detail: hotspot == null
                  ? 'Android phones can make a small Wi-Fi network of their own.'
                  : 'This phone makes a small Wi-Fi network. Others join it with a code.',
              onTap: hotspot == null ? null : () => openHotspotScreen(context, hotspot: hotspot!, lan: lan),
              trailing: hotspot == null ? null : GlyphIcon(Glyph.arrow, size: 16, color: p.muted),
            ),
            ActionLine(
              label: 'Join a hotspot by its code',
              detail: hotspot == null ? 'From an Android phone, for now.' : 'Scan the code on the phone that made it.',
              onTap: hotspot == null ? null : () => openHotspotScanScreen(context, hotspot: hotspot!, lan: lan),
              trailing: hotspot == null ? null : GlyphIcon(Glyph.arrow, size: 16, color: p.muted),
            ),
          ],
        );
      },
    );
  }

  List<Widget> _incoming(BuildContext context, HlPalette p) {
    final receiving = hub.transfers.where((t) => !t.sending).toList();
    if (hub.offers.isEmpty && receiving.isEmpty) {
      return const [LaneEmptyState(message: 'Nothing coming in. When someone passes you files, they show up here first.')];
    }
    return [
      for (final o in hub.offers) _OfferRow(offer: o, onTap: () => _answer(context, o)),
      if (receiving.isNotEmpty) const SizedBox(height: 8),
      for (final t in receiving)
        TransferStrip(transfer: t, onOpen: () => openTransit(context, hub, t)),
    ];
  }
}

/// An offer still waiting for an answer: a solid accent bar.
class _OfferRow extends StatefulWidget {
  const _OfferRow({required this.offer, required this.onTap});

  final PendingOffer offer;
  final VoidCallback onTap;

  @override
  State<_OfferRow> createState() => _OfferRowState();
}

class _OfferRowState extends State<_OfferRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final o = widget.offer;
    final fg = p.onAccent;
    return Semantics(
      button: true,
      label: 'Answer ${o.from.name}',
      excludeSemantics: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Pressable(
          onTap: widget.onTap,
          markColor: p.onAccent,
          markInset: 4,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            margin: const EdgeInsets.only(bottom: 2),
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
            color: _hover ? p.text : p.accent,
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text.rich(
                        TextSpan(children: [
                          TextSpan(text: o.from.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                          const TextSpan(text: ' wants to pass you'),
                        ]),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: _hover ? p.base : fg, fontSize: 15),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${fileCount(o.files.length)}, ${formatBytes(o.totalBytes)}',
                        style: HlText.display(26).copyWith(color: _hover ? p.base : fg),
                      ),
                    ],
                  ),
                ),
                Text('Answer', style: TextStyle(color: _hover ? p.base : fg, fontSize: 15, fontWeight: FontWeight.w600)),
                const SizedBox(width: 8),
                GlyphIcon(Glyph.arrow, size: 16, color: _hover ? p.base : fg),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
