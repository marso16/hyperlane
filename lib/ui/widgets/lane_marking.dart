import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';

/// A static dashed separator, painted like a lane marking.
class LaneDivider extends StatelessWidget {
  const LaneDivider({super.key, this.color, this.thickness = 2});

  final Color? color;
  final double thickness;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: thickness,
      width: double.infinity,
      child: CustomPaint(
        painter: _DashPainter(
          color: color ?? HlPalette.of(context).line,
          offset: 0,
        ),
      ),
    );
  }
}

/// Lanes with scrolling road-paint dashes.
///
/// Hyperlane never shows a circular spinner. While waiting, the dashes scroll
/// slowly; during a transfer [speed] follows the real throughput so the motion
/// itself carries information.
class LaneTrack extends StatefulWidget {
  const LaneTrack({
    super.key,
    this.lanes = 3,
    this.speed = 0.25,
    this.laneHeight = 3,
    this.gap = 10,
    this.color,
  });

  /// Number of horizontal lanes.
  final int lanes;

  /// Scroll speed in dash periods per second.
  final double speed;

  final double laneHeight;
  final double gap;
  final Color? color;

  @override
  State<LaneTrack> createState() => _LaneTrackState();
}

class _LaneTrackState extends State<LaneTrack>
    with SingleTickerProviderStateMixin {
  late final AnimationController _clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 1),
  )..repeat();

  double _phase = 0;
  Duration _last = Duration.zero;

  @override
  void initState() {
    super.initState();
    _clock.addListener(_tick);
  }

  void _tick() {
    final now = _clock.lastElapsedDuration ?? Duration.zero;
    final dt = (now - _last).inMicroseconds / 1e6;
    _last = now;
    if (dt > 0 && dt < 0.5) {
      setState(() => _phase = (_phase + dt * widget.speed) % 1.0);
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final color = widget.color ?? p.accent;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < widget.lanes; i++) ...[
          if (i > 0) SizedBox(height: widget.gap),
          SizedBox(
            height: widget.laneHeight,
            width: double.infinity,
            child: CustomPaint(
              painter: _DashPainter(
                color: color.withValues(alpha: 1.0 - i * 0.22),
                // Stagger lanes so they don't move in lockstep.
                offset: (_phase + i * 0.37) % 1.0,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _DashPainter extends CustomPainter {
  _DashPainter({required this.color, required this.offset});

  static const dash = 18.0;
  static const space = 12.0;

  final Color color;

  /// Fraction of one dash period (0..1) to shift the pattern by.
  final double offset;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    const period = dash + space;
    var x = offset * period - period;
    while (x < size.width) {
      final left = x.clamp(0.0, size.width);
      final right = (x + dash).clamp(0.0, size.width);
      if (right > left) {
        canvas.drawRect(Rect.fromLTRB(left, 0, right, size.height), paint);
      }
      x += period;
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) =>
      old.color != color || old.offset != offset;
}

/// A flat progress bar: a dashed lane that fills with solid paint.
class LaneProgress extends StatelessWidget {
  const LaneProgress({super.key, required this.value, this.height = 6, this.color});

  /// 0..1
  final double value;
  final double height;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return SizedBox(
      height: height,
      width: double.infinity,
      child: Stack(
        fit: StackFit.expand,
        children: [
          CustomPaint(painter: _DashPainter(color: p.line, offset: 0)),
          FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: value.clamp(0.0, 1.0),
            child: ColoredBox(color: color ?? p.accent),
          ),
        ],
      ),
    );
  }
}

/// The parallel data streams of a transfer, one lane each.
///
/// Solid paint fills each lane up to [progress]; the rest of the lane is
/// dashed, and the dashes scroll at a pace that follows [speed], so a fast
/// transfer visibly moves faster. Lanes are slightly staggered so they read
/// as separate streams, and all meet at the end.
class TransitLanes extends StatefulWidget {
  const TransitLanes({
    super.key,
    required this.lanes,
    required this.progress,
    required this.speed,
    this.color,
    this.laneHeight = 8,
    this.gap = 10,
  });

  final int lanes;

  /// 0..1
  final double progress;

  /// Bytes per second; 0 when idle.
  final double speed;

  /// Fill color; defaults to the accent.
  final Color? color;
  final double laneHeight;
  final double gap;

  @override
  State<TransitLanes> createState() => _TransitLanesState();
}

class _TransitLanesState extends State<TransitLanes> with SingleTickerProviderStateMixin {
  late final AnimationController _clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 1),
  )..repeat();

  double _phase = 0;
  Duration _last = Duration.zero;

  /// Dash periods per second: about 0.15 when idle, up to 3 at full speed.
  double get _pace {
    final mb = widget.speed / 1e6;
    if (mb <= 0) return 0.15;
    return (0.4 + math.log(mb + 1) / math.ln10 * 1.1).clamp(0.15, 3.0);
  }

  @override
  void initState() {
    super.initState();
    _clock.addListener(() {
      final now = _clock.lastElapsedDuration ?? Duration.zero;
      final dt = (now - _last).inMicroseconds / 1e6;
      _last = now;
      if (dt > 0 && dt < 0.5) setState(() => _phase = (_phase + dt * _pace) % 1.0);
    });
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final fill = widget.color ?? p.accent;
    final n = math.max(1, widget.lanes);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < n; i++) ...[
          if (i > 0) SizedBox(height: widget.gap),
          SizedBox(
            height: widget.laneHeight,
            width: double.infinity,
            child: CustomPaint(
              painter: _LanePainter(
                // Each lane leads or trails a little, but all reach the end.
                fill: _stagger(widget.progress, i, n),
                fillColor: fill,
                dashColor: p.line,
                offset: (_phase + i * 0.37) % 1.0,
              ),
            ),
          ),
        ],
      ],
    );
  }

  static double _stagger(double v, int i, int n) {
    if (v <= 0 || v >= 1 || n == 1) return v.clamp(0.0, 1.0);
    final spread = 0.04 * (i - (n - 1) / 2);
    return (v + spread * math.sin(v * math.pi)).clamp(0.0, 1.0);
  }
}

class _LanePainter extends CustomPainter {
  _LanePainter({
    required this.fill,
    required this.fillColor,
    required this.dashColor,
    required this.offset,
  });

  final double fill;
  final Color fillColor;
  final Color dashColor;
  final double offset;

  @override
  void paint(Canvas canvas, Size size) {
    final split = size.width * fill;
    canvas.drawRect(Rect.fromLTWH(0, 0, split, size.height), Paint()..color = fillColor);
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(split, 0, size.width, size.height));
    _DashPainter(color: dashColor, offset: offset).paint(canvas, size);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LanePainter old) =>
      old.fill != fill ||
      old.offset != offset ||
      old.fillColor != fillColor ||
      old.dashColor != dashColor;
}
