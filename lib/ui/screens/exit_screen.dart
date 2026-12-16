import 'package:material_ui/material_ui.dart';

import '../../core/connect_code.dart';
import '../../services/lan_service.dart';
import '../../services/transfer_hub.dart';
import '../format.dart';
import '../theme/palette.dart';
import '../theme/theme.dart';
import '../../services/hotspot_service.dart';
import '../widgets/firewall_notice.dart';
import '../widgets/glyphs.dart';
import '../widgets/markers.dart';
import '../widgets/offer_dialog.dart';
import '../widgets/qr_plate.dart';
import '../widgets/screen_frame.dart';
import '../widgets/sign_plate.dart';
import '../widgets/transit_widgets.dart';
import 'hotspot_screen.dart';
import 'hotspot_scan_screen.dart';
import 'transit_screen.dart';

/// Exit: where incoming transfers leave the lane. Shows how other devices
/// can find this one.
class ExitScreen extends StatelessWidget {
  const ExitScreen({
    super.key,
    required this.lan,
    required this.hub,
    this.hotspot,
  });

  final LanService lan;
  final TransferHub hub;
  final HotspotService? hotspot;

  Future<void> _answer(BuildContext context, PendingOffer offer) async {
    final t = await showOfferDialog(context, hub, offer);
    if (t != null && context.mounted) await openTransit(context, hub, t);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([lan, hub]),
      builder: (context, _) {
        final p = HlPalette.of(context);
        final id = lan.identity;
        final (statusColor, statusText) = switch (lan.status) {
          LanStatus.online => (p.success, 'VISIBLE ON THIS NETWORK'),
          LanStatus.starting => (p.accent, 'STARTING'),
          LanStatus.failed => (p.error, 'NOT VISIBLE'),
        };
        return ScreenFrame(
          title: 'Exit',
          caption: 'Incoming files leave the lane here.',
          children: [
            FirewallNotice(firewall: lan.firewall),
            SignPlate(
              style: PlateStyle.panel,
              chamfer: 18,
              padding: const EdgeInsets.all(22),
              child: Row(
                children: [
                  CodeTag(id.osCode, inverted: true, size: 52),
                  const SizedBox(width: 18),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('VISIBLE AS', style: HlText.marker.copyWith(color: p.muted)),
                        const SizedBox(height: 4),
                        Text(
                          id.name,
                          style: HlText.sign.copyWith(fontSize: 30, color: p.text),
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Container(width: 10, height: 10, color: statusColor),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                statusText,
                                style: HlText.marker.copyWith(color: p.text, letterSpacing: 1.5),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (lan.status == LanStatus.failed && lan.error != null) ...[
              const SizedBox(height: 10),
              Text(lan.error!, style: TextStyle(color: p.error, fontSize: 14)),
            ],
            const SizedBox(height: 28),
            const SectionMarker('Direct address'),
            const SizedBox(height: 12),
            if (lan.addresses.isEmpty)
              const _AddressRow(label: 'IP', value: 'no network')
            else
              for (final a in lan.addresses)
                _AddressRow(label: 'IP', value: a.address, selectable: true),
            _AddressRow(label: 'PORT', value: '${lan.port}'),
            const SizedBox(height: 8),
            Text(
              lan.addresses.isEmpty
                  ? 'On a network where devices do not appear by themselves, type this '
                      'address into Connect by IP on the other device.'
                  : 'On a network where devices do not appear by themselves, scan this '
                      'code with Hyperlane on a phone, or type the address into Connect '
                      'by IP on the other device.',
              style: TextStyle(color: p.muted, fontSize: 13, height: 1.4),
            ),
            if (lan.addresses.isNotEmpty) ...[
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerLeft,
                child: QrPlate(
                  data: ConnectCode(
                    addresses: [for (final a in lan.addresses) a.address],
                    port: lan.port,
                  ).encode(),
                ),
              ),
            ],
            const SizedBox(height: 28),
            const SectionMarker('Off the grid'),
            const SizedBox(height: 12),
            SignPlate(
              style: PlateStyle.outline,
              onPressed: hotspot == null
                  ? null
                  : () => openHotspotScreen(context, hotspot: hotspot!, lan: lan),
              child: const Row(
                children: [
                  Expanded(child: Text('CREATE LOCAL HOTSPOT')),
                  GlyphIcon(Glyph.plus, size: 20),
                ],
              ),
            ),
            const SizedBox(height: 10),
            SignPlate(
              style: PlateStyle.outline,
              onPressed: hotspot == null
                  ? null
                  : () => openHotspotScanScreen(context, hotspot: hotspot!, lan: lan),
              child: const Row(
                children: [
                  Expanded(child: Text('SCAN HOTSPOT CODE')),
                  GlyphIcon(Glyph.arrow, size: 20),
                ],
              ),
            ),
            const SizedBox(height: 28),
            const SectionMarker('Incoming'),
            const SizedBox(height: 12),
            ..._incoming(context, p),
          ],
        );
      },
    );
  }

  List<Widget> _incoming(BuildContext context, HlPalette p) {
    final receiving = hub.transfers.where((t) => !t.sending).toList();
    if (hub.offers.isEmpty && receiving.isEmpty) {
      return const [LaneEmptyState(message: 'Nothing incoming. Files sent here show up first.')];
    }
    return [
      for (final o in hub.offers) ...[
        SignPlate(
          onPressed: () => _answer(context, o),
          semanticLabel: 'Answer ${o.from.name}',
          chamfer: 10,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  border: Border.all(color: p.onAccent, width: 1.5),
                  borderRadius: const BorderRadius.all(Radius.circular(2)),
                ),
                child: Text(o.from.os, style: HlText.marker.copyWith(fontSize: 11.5, letterSpacing: 0.8)),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      o.from.name.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: HlText.plate.copyWith(fontSize: 17),
                    ),
                    Text(
                      '${fileCount(o.files.length)} · ${formatBytes(o.totalBytes)} · WAITING FOR YOU',
                      style: HlText.mono.copyWith(fontSize: 12, color: p.onAccent),
                    ),
                  ],
                ),
              ),
              const GlyphIcon(Glyph.arrow, size: 20),
            ],
          ),
        ),
        const SizedBox(height: 8),
      ],
      for (final t in receiving) ...[
        TransferStrip(transfer: t, onOpen: () => openTransit(context, hub, t)),
        const SizedBox(height: 8),
      ],
    ];
  }
}

class _AddressRow extends StatelessWidget {
  const _AddressRow({required this.label, required this.value, this.selectable = false});

  final String label;
  final String value;
  final bool selectable;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final style = HlText.mono.copyWith(color: p.text, fontSize: 15);
    return Container(
      margin: const EdgeInsets.only(bottom: 2),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      color: p.surface,
      child: Row(
        children: [
          SizedBox(
            width: 64,
            child: Text(label, style: HlText.marker.copyWith(color: p.muted)),
          ),
          Expanded(
            child: selectable ? SelectableText(value, style: style) : Text(value, style: style),
          ),
        ],
      ),
    );
  }
}
