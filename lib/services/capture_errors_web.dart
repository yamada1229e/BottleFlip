import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'capture_ports.dart';

CaptureIssue? browserSupport(String feature) {
  if (!web.window.isSecureContext) return CaptureIssue.secureContext;
  return web.window.navigator
          .getProperty<JSAny?>(feature.toJS)
          .isUndefinedOrNull
      ? CaptureIssue.unavailable
      : null;
}

CaptureException browserFailure(
  Object error, [
  CaptureIssue fallback = CaptureIssue.invalidData,
]) {
  if (error is CaptureException) return error;
  final description = error.toString();
  return CaptureException(
    description.contains('NotAllowedError') ||
            description.contains('SecurityError')
        ? CaptureIssue.permission
        : description.contains('NotFoundError')
        ? CaptureIssue.noCamera
        : description.contains('NotReadableError')
        ? CaptureIssue.busy
        : description.contains('OverconstrainedError')
        ? CaptureIssue.constraints
        : description.contains('NetworkError')
        ? CaptureIssue.disconnected
        : fallback,
  );
}
