import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../domain/analytics.dart';
import '../domain/models.dart';
import 'design.dart';

double bottleLandingAngle(Outcome outcome, double previous) =>
    switch (outcome) {
      Outcome.upright => 0,
      Outcome.cap => math.pi,
      Outcome.miss => math.pi / 2,
      Outcome.excluded || Outcome.review => previous,
    };

class BottleFlight extends StatelessWidget {
  const BottleFlight({
    super.key,
    required this.progress,
    required this.departure,
    required this.landing,
    this.outcome,
  });

  final Animation<double> progress;
  final double departure, landing;
  final Outcome? outcome;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: progress,
    builder: (context, _) {
      final t = progress.value;
      final toss = outcome?.isAttempt ?? false;
      final rotation = t == 1
          ? landing
          : toss
          ? departure +
                (2 * math.pi + landing - departure) *
                    Curves.easeInOutSine.transform(t)
          : landing + math.sin(2 * math.pi * t) * 0.08;
      final result = outcome;
      final accent = result == null
          ? flightLime
          : Color.lerp(
              flightLime,
              outcomeColor(result),
              const Interval(0.72, 1).transform(t),
            )!;
      return BottleIllustration(
        angle: rotation,
        lift: toss && t < 1 ? 47 * math.sin(math.pi * t) : 0,
        accent: accent,
        showSurface: true,
      );
    },
  );
}

class BottleIllustration extends StatelessWidget {
  const BottleIllustration({
    super.key,
    this.angle = 0.40,
    this.lift = 0,
    this.accent = flightLime,
    this.showSurface = false,
  });

  final bool showSurface;
  final double angle, lift;
  final Color accent;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final unit = math.min(size.width / 330, size.height / 285);
        final center = Offset(size.width / 2, size.height / 2);
        final floor = center.dy + 106 * unit;
        final bottleHeight = (showSurface ? 163 : 202) * unit;
        final bottleWidth = bottleHeight * 302 / 854;
        final support =
            bottleHeight * 0.489 * math.cos(angle).abs() +
            bottleWidth * 0.475 * math.sin(angle).abs();
        final bottleY = showSurface
            ? floor - support - lift * unit
            : center.dy + 3 * unit;

        return Stack(
          fit: StackFit.expand,
          children: [
            CustomPaint(
              painter: _FlightStage(
                accent: accent,
                unit: unit,
                showSurface: showSurface,
                floor: floor,
                lift: lift,
              ),
            ),
            Positioned(
              left: center.dx - bottleWidth / 2,
              top: bottleY - bottleHeight / 2,
              width: bottleWidth,
              height: bottleHeight,
              child: Transform.rotate(
                angle: angle,
                child: Image.asset(
                  'assets/images/flight-bottle.png',
                  fit: BoxFit.contain,
                  filterQuality: FilterQuality.medium,
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}

class _FlightStage extends CustomPainter {
  const _FlightStage({
    required this.accent,
    required this.unit,
    required this.showSurface,
    required this.floor,
    required this.lift,
  });

  final Color accent;
  final bool showSurface;
  final double unit, floor, lift;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final center = size.center(Offset.zero);
    canvas.translate(center.dx, center.dy);
    canvas.scale(unit);
    final field = Rect.fromCenter(center: Offset.zero, width: 320, height: 260);
    canvas.drawOval(
      field,
      Paint()
        ..shader = RadialGradient(
          colors: [
            accent.withValues(alpha: 0.18),
            const Color(0x2000dac6),
            Colors.transparent,
          ],
          stops: const [0, 0.48, 1],
        ).createShader(field),
    );

    final grid = Paint()
      ..color = const Color(0x2687997b)
      ..strokeWidth = 0.7;
    for (var x = -128.0; x <= 128; x += 16) {
      for (var y = -96.0; y <= 96; y += 16) {
        canvas.drawCircle(Offset(x, y), 0.75, grid);
      }
    }

    final guide = Paint()
      ..color = const Color(0x40777965)
      ..strokeWidth = 0.7;
    canvas.drawLine(const Offset(-140, 0), const Offset(140, 0), guide);
    canvas.drawLine(const Offset(0, -122), const Offset(0, 122), guide);

    canvas.save();
    canvas.rotate(-0.42);
    for (final (index, radius) in [147.0, 129.0, 109.0].indexed) {
      final orbit = Rect.fromCenter(
        center: Offset.zero,
        width: radius * 2,
        height: radius * 1.04,
      );
      final line = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = index == 1 ? 1.2 : 0.7;
      canvas.drawOval(orbit, line..color = accent.withValues(alpha: 0.15));
      final trail = index == 1 ? 1.94 : 1.12;
      canvas.drawArc(
        orbit,
        -2.8 + index * 1.31,
        trail,
        false,
        line
          ..shader = LinearGradient(
            colors: [
              accent.withValues(alpha: 0.06),
              accent.withValues(alpha: 0.72),
              const Color(0x85a9fff0),
            ],
          ).createShader(orbit),
      );
    }
    canvas.restore();

    for (final point in const [Offset(-117, 47), Offset(119, -48)]) {
      final mark = Paint()
        ..color = accent.withValues(alpha: 0.76)
        ..strokeWidth = 1;
      canvas.drawLine(
        point - const Offset(4, 0),
        point + const Offset(4, 0),
        mark,
      );
      canvas.drawLine(
        point - const Offset(0, 4),
        point + const Offset(0, 4),
        mark,
      );
    }

    if (showSurface) {
      final y = (floor - center.dy) / unit;
      final shadow = Rect.fromCenter(
        center: Offset(0, y + 2),
        width: 113 + lift,
        height: 15,
      );
      canvas.drawOval(
        shadow,
        Paint()
          ..shader = RadialGradient(
            colors: [
              accent.withValues(alpha: 0.32 - lift / 210),
              Colors.transparent,
            ],
          ).createShader(shadow),
      );
      final line = Rect.fromLTRB(-104, y - 1, 104, y + 1);
      canvas.drawRect(
        line,
        Paint()
          ..shader = LinearGradient(
            colors: [
              Colors.transparent,
              accent.withValues(alpha: 0.78),
              Colors.transparent,
            ],
          ).createShader(line),
      );
    }
  }

  @override
  bool shouldRepaint(_FlightStage previous) =>
      accent != previous.accent ||
      unit != previous.unit ||
      showSurface != previous.showSurface ||
      floor != previous.floor ||
      lift != previous.lift;
}

class ActivityRings extends StatelessWidget {
  const ActivityRings(
    this.stats, {
    this.targets,
    this.showCenter = true,
    super.key,
  });
  final FlipStats stats;
  final GoalTargets? targets;
  final bool showCenter;

  @override
  Widget build(BuildContext context) {
    final attempts = stats.attempts;
    final target = targets;
    double ratio(int value, int total) =>
        total == 0 ? 0.0 : (value / total).clamp(0, 1);
    final rates = target == null
        ? [
            attempts == 0 ? 0.0 : 1.0,
            ratio(stats.upright, attempts),
            ratio(stats.caps, attempts),
          ]
        : [
            ratio(stats.attempts, target.attempts),
            ratio(stats.upright, target.upright),
            ratio(stats.caps, target.caps),
          ];
    final percentage = target == null
        ? (stats.rate * 100).round()
        : (rates.reduce((a, b) => a + b) *
                  100 /
                  [
                    target.attempts,
                    target.upright,
                    target.caps,
                  ].where((value) => value > 0).length)
              .round();
    return Semantics(
      label: target == null
          ? context.t('成功率 $percentage%', '$percentage percent success rate')
          : context.t(
              '目標の進捗 $percentage%',
              '$percentage percent goal progress',
            ),
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: 172,
        child: Stack(
          alignment: Alignment.center,
          fit: StackFit.expand,
          children: [
            TweenAnimationBuilder<double>(
              key: ValueKey(rates.join(',')),
              tween: Tween(begin: 0.0, end: 1.0),
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 580),
              curve: Curves.easeOutCubic,
              builder: (context, progress, _) => CustomPaint(
                painter: _RingPainter(
                  rates.map((rate) => rate * progress).toList(),
                  context.dark,
                ),
              ),
            ),
            if (showCenter)
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '$percentage%',
                      style: const TextStyle(
                        fontSize: 32,
                        height: 1,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -1.6,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      target == null
                          ? context.t('成功率', 'SUCCESS')
                          : context.t('目標', 'GOAL'),
                      style: TextStyle(
                        fontSize: 10,
                        letterSpacing: 0.4,
                        color: context.muted,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter(this.rates, this.dark);
  final List<double> rates;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    const colors = [attemptsColor, uprightColor, capColor];
    for (var i = 0; i < rates.length; i++) {
      final radius = size.shortestSide / 2 - 7 - i * 14;
      final circle = Rect.fromCircle(center: center, radius: radius);
      final color = colors[i];
      final stroke = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 10
        ..strokeCap = StrokeCap.round;
      canvas.drawCircle(
        center,
        radius,
        stroke..color = color.withValues(alpha: dark ? 0.21 : 0.26),
      );
      if (rates[i] == 0) continue;
      canvas.drawArc(
        circle,
        -math.pi / 2,
        rates[i] * 2 * math.pi,
        false,
        stroke..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      dark != old.dark || rates != old.rates;
}

class Medal extends StatelessWidget {
  const Medal(this.progress, {super.key, this.size = 70});
  final BadgeProgress progress;
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: Stack(
      alignment: Alignment.center,
      fit: StackFit.expand,
      children: [
        CustomPaint(
          painter: _MedalPainter(
            progress.badge.metal,
            progress.unlocked,
            context.dark,
          ),
        ),
        Center(
          child: Icon(
            progress.unlocked
                ? switch (progress.badge.metric) {
                    AchievementMetric.successes => Icons.star_rounded,
                    AchievementMetric.streak => Icons.bolt_rounded,
                    AchievementMetric.caps => Icons.north_rounded,
                    AchievementMetric.capStreak => Icons.auto_awesome_rounded,
                    _ => switch (progress.badge.category) {
                      BadgeCategory.bottle => Icons.water_drop_rounded,
                      BadgeCategory.video => Icons.videocam_rounded,
                      BadgeCategory.versus => Icons.emoji_events_rounded,
                      BadgeCategory.secret => Icons.auto_awesome_rounded,
                      _ => Icons.star_rounded,
                    },
                  }
                : Icons.lock_outline_rounded,
            color: progress.unlocked ? const Color(0xff211904) : context.muted,
            size: size * 0.38,
          ),
        ),
      ],
    ),
  );
}

class _MedalPainter extends CustomPainter {
  const _MedalPainter(this.metal, this.unlocked, this.dark);
  final int metal;
  final bool unlocked, dark;

  @override
  void paint(Canvas canvas, Size size) {
    const metals = [
      [Color(0xffffd5a4), Color(0xff9a512e), Color(0xfff0b17f)],
      [Color(0xfff6fbff), Color(0xff687b8e), Color(0xffd3deea)],
      [Color(0xfffff7b4), Color(0xffad7411), Color(0xffffdf71)],
      [Color(0xffdffffa), Color(0xff5d948f), Color(0xffb4f0db)],
      [Color(0xffe9faff), Color(0xff4c81bb), Color(0xff98e6fc)],
      [Color(0xfff9e4ff), Color(0xff8256ae), Color(0xffd6adf8)],
    ];
    final palette = unlocked
        ? metals[metal]
        : dark
        ? const [Color(0xff4a4a50), Color(0xff202024), Color(0xff333339)]
        : const [Color(0xffdddddf), Color(0xffaaaab2), Color(0xffeeeeef)];
    final center = size.center(Offset.zero);
    Path hex(double radius) {
      final path = Path();
      for (var i = 0; i < 6; i++) {
        final angle = -math.pi / 2 + i * math.pi / 3;
        final p = center + Offset(math.cos(angle), math.sin(angle)) * radius;
        if (i == 0) {
          path.moveTo(p.dx, p.dy);
        } else {
          path.lineTo(p.dx, p.dy);
        }
      }
      return path..close();
    }

    final outer = hex(size.shortestSide * 0.47);
    final inner = hex(size.shortestSide * 0.38);
    final bounds = Offset.zero & size;
    canvas.drawPath(
      outer,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [palette[0], palette[1], palette[0], palette[1]],
        ).createShader(bounds),
    );
    canvas.drawPath(
      inner,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [palette[1], palette[2], palette[2], palette[1]],
        ).createShader(bounds),
    );
    canvas.drawPath(
      inner,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..color = palette[0],
    );
  }

  @override
  bool shouldRepaint(_MedalPainter old) =>
      metal != old.metal || unlocked != old.unlocked || dark != old.dark;
}

class LineGraph extends StatelessWidget {
  const LineGraph({
    super.key,
    required this.series,
    required this.colors,
    this.height = 120,
    this.symmetric = false,
  });
  final List<List<double>> series;
  final List<Color> colors;
  final double height;
  final bool symmetric;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    height: height,
    child: CustomPaint(
      painter: _LinePainter(series, colors, context.border, symmetric),
    ),
  );
}

class _LinePainter extends CustomPainter {
  const _LinePainter(this.series, this.colors, this.border, this.symmetric);
  final List<List<double>> series;
  final List<Color> colors;
  final Color border;
  final bool symmetric;

  @override
  void paint(Canvas canvas, Size size) {
    const padding = 5.0;
    final high = series
        .expand((values) => values)
        .fold(1.0, (high, value) => math.max(high, value.abs()));
    final low = symmetric ? -high : 0;
    for (var i = 0; i <= 4; i++) {
      final y = padding + (size.height - padding * 2) * i / 4;
      canvas.drawLine(
        Offset(0, y),
        Offset(size.width, y),
        Paint()
          ..color = border
          ..strokeWidth = 1,
      );
    }
    for (final (i, values) in series.indexed) {
      if (values.isEmpty) continue;
      Offset position(int index) => Offset(
        values.length == 1
            ? size.width / 2
            : padding +
                  (size.width - padding * 2) * index / (values.length - 1),
        size.height -
            padding -
            (size.height - padding * 2) * (values[index] - low) / (high - low),
      );
      final first = position(0);
      final path = Path()..moveTo(first.dx, first.dy);
      for (var j = 1; j < values.length; j++) {
        final point = position(j);
        path.lineTo(point.dx, point.dy);
      }
      final color = colors[i];
      if (values.length == 1) {
        canvas.drawCircle(first, 3, Paint()..color = color);
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(_LinePainter old) =>
      series != old.series ||
      colors != old.colors ||
      border != old.border ||
      symmetric != old.symmetric;
}
