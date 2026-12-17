import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';

/// A one-pixel rule across the width, in the text colour.
class LaneDivider extends StatelessWidget {
  const LaneDivider({super.key, this.color, this.thickness = 1});

  final Color? color;
  final double thickness;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: thickness,
      width: double.infinity,
      color: color ?? HlPalette.of(context).rule,
    );
  }
}

/// Thin lines of moving dashes: Hyperlane's "working on it".
///
/// Hyperlane never shows a circular spinner. While waiting, the dashes move
/// slowly; during a transfer [speed] follows the real throughput so the motion
/// itself carries information. With reduced motion on, they stand still.
class LaneTrack extends StatefulWidget {
  const LaneTrack({
    super.key,
    this.lanes = 3,
    this.speed = 0.25,
    this.laneHeight = 2,
    this.gap = 8,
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
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return;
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
                color: color.withValues(alpha: 1.0 - i * 0.18),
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

  static const dash = 28.0;
  static const space = 36.0;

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

/// A flat progress bar: a solid track that fills with the accent.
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
          ColoredBox(color: p.raised),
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

/// The parallel data streams of a transfer, one thin line each.
///
/// Solid colour fills each lane up to [progress]; ahead of it the lane is a
/// line of dashes moving at a pace that follows [speed], so a fast transfer
/// visibly moves faster. Lanes are slightly staggered so they read as
/// separate streams, and all meet at the end.
class TransitLanes extends StatefulWidget {
  const TransitLanes({
    super.key,
    required this.lanes,
    required this.progress,
    required this.speed,
    this.color,
    this.laneHeight = 2,
    this.gap = 9,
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
      if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return;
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
                dashColor: fill.withValues(alpha: 0.45),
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

/// The phone's In transit view: a panel that fills with [color] from the
/// bottom as the transfer moves, with one dashed lane per stream climbing
/// through it.
class TransitFlood extends StatefulWidget {
  const TransitFlood({
    super.key,
    required this.lanes,
    required this.progress,
    required this.speed,
    this.color,
    this.child,
  });

  final int lanes;
  final double progress;
  final double speed;
  final Color? color;

  /// Drawn over the flood, such as the percentage.
  final Widget? child;

  @override
  State<TransitFlood> createState() => _TransitFloodState();
}

class _TransitFloodState extends State<TransitFlood> with SingleTickerProviderStateMixin {
  late final AnimationController _clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 1),
  )..repeat();

  double _phase = 0;
  Duration _last = Duration.zero;

  double get _pace {
    final mb = widget.speed / 1e6;
    if (mb <= 0) return 0.1;
    return (0.3 + math.log(mb + 1) / math.ln10 * 0.9).clamp(0.1, 2.5);
  }

  @override
  void initState() {
    super.initState();
    _clock.addListener(() {
      if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return;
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
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: widget.progress.clamp(0.0, 1.0)),
      duration: Duration(milliseconds: still ? 0 : 400),
      curve: Curves.easeOut,
      builder: (context, level, child) => CustomPaint(
        painter: _FloodPainter(
          level: level,
          lanes: math.max(1, widget.lanes),
          phase: _phase,
          base: p.raised,
          fill: fill,
          dash: p.onAccent.withValues(alpha: 0.55),
        ),
        child: child,
      ),
      child: widget.child,
    );
  }
}

class _FloodPainter extends CustomPainter {
  _FloodPainter({
    required this.level,
    required this.lanes,
    required this.phase,
    required this.base,
    required this.fill,
    required this.dash,
  });

  final double level;
  final int lanes;
  final double phase;
  final Color base;
  final Color fill;
  final Color dash;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = base);
    final top = size.height * (1 - level);
    final flood = Rect.fromLTRB(0, top, size.width, size.height);
    canvas.drawRect(flood, Paint()..color = fill);
    canvas.save();
    canvas.clipRect(flood);
    const dashLen = 20.0, period = 48.0;
    final paint = Paint()
      ..color = dash
      ..strokeWidth = 2;
    const side = 20.0;
    final span = size.width - side * 2;
    for (var i = 0; i < lanes; i++) {
      final x = side + span * (i + 0.5) / lanes;
      final shift = ((phase + i * 0.29) % 1.0) * period;
      for (var y = size.height + period - shift; y > -period; y -= period) {
        canvas.drawLine(Offset(x, y), Offset(x, y - dashLen), paint);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FloodPainter old) =>
      old.level != level || old.phase != phase || old.fill != fill || old.base != base || old.lanes != lanes;
}
