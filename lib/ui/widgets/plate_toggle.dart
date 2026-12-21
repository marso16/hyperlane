import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import '../theme/theme.dart';
import 'pressable.dart';

/// On/off switch drawn as a rectangle with a square slider and an On/Off
/// label. Used instead of Material's rounded switch.
class PlateToggle extends StatelessWidget {
  const PlateToggle({super.key, required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Semantics(
      toggled: value,
      button: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Pressable(
          onTap: () => onChanged(!value),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: 64,
            height: 28,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: value ? p.accent : Colors.transparent,
              border: Border.all(color: value ? p.accent : p.rule),
            ),
            child: Stack(
              children: [
                AnimatedAlign(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  alignment: value ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    width: 20,
                    color: value ? p.onAccent : p.muted,
                  ),
                ),
                Align(
                  alignment: value ? Alignment.centerLeft : Alignment.centerRight,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text(
                      value ? 'On' : 'Off',
                      style: HlText.marker.copyWith(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: value ? p.onAccent : p.muted,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
