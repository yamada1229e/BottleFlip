import 'dart:math' as math;
import 'dart:typed_data';

import 'capture_ports.dart';

typedef BottlePose = ({double? neckX, double? neckY, double axisY});

/// Estimates the principal axis and the narrower end of a bottle silhouette
/// against the border of the detector's box. Ambiguous ends remain unknown.
BottlePose? bottlePose(CameraFrame frame, int x0, int y0, int x1, int y1) {
  final margin = math.max(3, math.min(x1 - x0, y1 - y0) ~/ 6);
  final left = math.max(0, x0 - margin), top = math.max(0, y0 - margin);
  final cols = math.min(frame.width, x1 + margin) - left;
  final rows = math.min(frame.height, y1 + margin) - top;
  if (cols < 12 || rows < 12) return null;

  final border = [<int>[], <int>[], <int>[]];
  int offset(int x, int y) => ((top + y) * frame.width + left + x) * 4;
  void addBorder(int x, int y) {
    final pixel = offset(x, y);
    for (var c = 0; c < border.length; c++) {
      border[c].add(frame.rgba[pixel + c]);
    }
  }

  for (var x = 1; x < cols - 1; x += 2) {
    addBorder(x, 0);
    addBorder(x, rows - 1);
  }
  for (var y = 1; y < rows - 1; y += 2) {
    addBorder(0, y);
    addBorder(cols - 1, y);
  }
  final rgb = border.map((channel) {
    channel.sort();
    return channel[channel.length ~/ 2];
  }).toList();
  final spread = border.fold(0, (sum, channel) {
    final last = channel.length - 1;
    return sum + channel[(last * .8).round()] - channel[(last * .2).round()];
  });
  if (spread > 190) return null;
  final threshold = math.max(42, (spread * 1.15).round());
  final mask = Uint8List(cols * rows);
  for (var y = 0; y < rows; y++) {
    for (var x = 0; x < cols; x++) {
      final pixel = offset(x, y);
      final diff =
          (frame.rgba[pixel] - rgb[0]).abs() +
          (frame.rgba[pixel + 1] - rgb[1]).abs() +
          (frame.rgba[pixel + 2] - rgb[2]).abs();
      if (diff > threshold) mask[y * cols + x] = 1;
    }
  }

  var component = <int>[];
  for (var seed = 0; seed < mask.length; seed++) {
    if (mask[seed] == 0) continue;
    final points = [seed];
    mask[seed] = 0;
    var edge = 0;
    for (var i = 0; i < points.length; i++) {
      final p = points[i], x = p % cols, y = p ~/ cols;
      void visit(int next) {
        if (mask[next] == 0) return;
        mask[next] = 0;
        points.add(next);
      }

      if (x > 0) visit(p - 1);
      if (x < cols - 1) visit(p + 1);
      if (y > 0) visit(p - cols);
      if (y < rows - 1) visit(p + cols);
      if (x == 0 || y == 0 || x == cols - 1 || y == rows - 1) edge++;
    }
    if (edge * 16 <= points.length && points.length > component.length) {
      component = points;
    }
  }
  if (component.length < math.max(36, mask.length ~/ 20) ||
      component.length > mask.length * .84) {
    return null;
  }

  var sx = 0, sy = 0;
  for (final p in component) {
    sx += p % cols;
    sy += p ~/ cols;
  }
  final cx = sx / component.length, cy = sy / component.length;
  var xx = 0.0, xy = 0.0, yy = 0.0;
  for (final p in component) {
    final dx = p % cols - cx, dy = p ~/ cols - cy;
    xx += dx * dx;
    xy += dx * dy;
    yy += dy * dy;
  }
  final axis = math.atan2(2 * xy, xx - yy) / 2;
  final ax = math.cos(axis), ay = math.sin(axis);
  final separation = math.sqrt((xx - yy) * (xx - yy) + 4 * xy * xy);
  if (separation < (xx + yy) * .30) return null;

  final projection = <(double, double)>[];
  var lo = double.infinity, hi = -double.infinity;
  for (final p in component) {
    final dx = p % cols - cx, dy = p ~/ cols - cy;
    final along = dx * ax + dy * ay;
    lo = math.min(lo, along);
    hi = math.max(hi, along);
    projection.add((along, dy * ax - dx * ay));
  }
  final endA = <double>[], endB = <double>[];
  for (final (along, across) in projection) {
    final normalized = (along - lo) / (hi - lo);
    if (normalized >= .05 && normalized <= .25) endA.add(across);
    if (normalized >= .75 && normalized <= .95) endB.add(across);
  }
  double innerWidth(List<double> values) {
    values.sort();
    return values[(values.length * .88).floor()] -
        values[(values.length * .12).floor()];
  }

  if (endA.length < 10 || endB.length < 10) {
    return (neckX: null, neckY: null, axisY: ay.abs());
  }
  final a = innerWidth(endA), b = innerWidth(endB);
  final direction = a < b * .72
      ? -1
      : b < a * .72
      ? 1
      : null;
  return (
    neckX: direction == null ? null : ax * direction,
    neckY: direction == null ? null : ay * direction,
    axisY: ay.abs(),
  );
}
