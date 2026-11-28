import 'dart:js_interop';

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

Widget videoView(String url, double speed, {int? startMs, int? endMs}) =>
    _WebVideoView(url, speed, startMs: startMs, endMs: endMs);

class _WebVideoView extends StatefulWidget {
  const _WebVideoView(this.url, this.speed, {this.startMs, this.endMs});
  final String url;
  final double speed;
  final int? startMs, endMs;

  @override
  State<_WebVideoView> createState() => _WebVideoViewState();
}

class _WebVideoViewState extends State<_WebVideoView>
    with WidgetsBindingObserver {
  web.HTMLVideoElement? _video;
  double? get _start => widget.startMs == null ? null : widget.startMs! / 1000;
  double? get _end => widget.endMs == null ? null : widget.endMs! / 1000;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _video?.pause();
    }
  }

  @override
  void didUpdateWidget(_WebVideoView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final video = _video;
    if (video == null) return;
    if (widget.url != oldWidget.url) video.src = widget.url;
    if (widget.speed != oldWidget.speed) video.playbackRate = widget.speed;
    if (widget.startMs != oldWidget.startMs ||
        widget.endMs != oldWidget.endMs) {
      video.pause();
      if (video.readyState > 0) video.currentTime = _start ?? 0;
    }
  }

  void _attach(Object element) {
    if (!mounted) return;
    final video = _video = element as web.HTMLVideoElement;
    video
      ..controls = true
      ..preload = 'metadata'
      ..playbackRate = widget.speed
      ..setAttribute('playsinline', '');
    video.onloadedmetadata = ((web.Event _) {
      if (_start case final start?) video.currentTime = start;
      video.playbackRate = widget.speed;
    }).toJS;
    video.onplay = ((web.Event _) {
      final start = _start, end = _end;
      if (start != null &&
          end != null &&
          (video.currentTime < start || video.currentTime >= end)) {
        video.currentTime = start;
      }
    }).toJS;
    video.ontimeupdate = ((web.Event _) {
      final end = _end;
      if (end != null && video.currentTime >= end && !video.paused) {
        video.pause();
      }
    }).toJS;
    video.style
      ..width = '100%'
      ..height = '100%'
      ..objectFit = 'contain';
    video.src = widget.url;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final video = _video;
    if (video != null) {
      video
        ..pause()
        ..onloadedmetadata = null
        ..onplay = null
        ..ontimeupdate = null
        ..removeAttribute('src')
        ..load();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      HtmlElementView.fromTagName(tagName: 'video', onElementCreated: _attach);
}
