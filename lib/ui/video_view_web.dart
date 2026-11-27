import 'dart:js_interop';

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

Widget videoView(String url, double speed, {int? startMs, int? endMs}) =>
    HtmlElementView.fromTagName(
      tagName: 'video',
      onElementCreated: (element) {
        final video = element as web.HTMLVideoElement;
        video
          ..src = url
          ..controls = true
          ..playbackRate = speed
          ..setAttribute('playsinline', '');
        if (startMs != null && endMs != null) {
          final start = startMs / 1000, end = endMs / 1000;
          video.onloadedmetadata = ((web.Event _) {
            video.currentTime = start;
          }).toJS;
          video.onplay = ((web.Event _) {
            if (video.currentTime < start || video.currentTime >= end) {
              video.currentTime = start;
            }
          }).toJS;
          video.ontimeupdate = ((web.Event _) {
            if (video.currentTime >= end && !video.paused) video.pause();
          }).toJS;
        }
        video.style
          ..width = '100%'
          ..height = '100%'
          ..objectFit = 'contain';
      },
    );
