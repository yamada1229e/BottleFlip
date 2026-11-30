import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../domain/analytics.dart';
import '../domain/models.dart';
import '../domain/video_scenes.dart';
import '../services/capture_ports.dart';
import '../services/controller.dart';
import 'design.dart';
import 'history.dart';
import 'video_view.dart';

class VideosPage extends StatefulWidget {
  const VideosPage(
    this.controller, {
    this.relatedSession,
    this.day,
    this.player,
    super.key,
  });
  final FlipController controller;
  final String? relatedSession, player;
  final DateTime? day;

  @override
  State<VideosPage> createState() => _VideosPageState();
}

class _VideosPageState extends State<VideosPage> {
  VideoLibrary get library => widget.controller.videos;
  late Future<VideoCatalog> _items = _inspect();

  Future<VideoCatalog> _inspect() {
    unawaited(widget.controller.reconcileVideoCredits());
    return library.inspect();
  }

  bool _onlyFavorites = false;
  bool _busy = false;
  Outcome? _outcome;

  Iterable<FlipRecord> _related(VideoEntry entry) => entry.sessionId == null
      ? const []
      : widget.controller.data.records.where(
          (record) =>
              record.sessionId == entry.sessionId &&
              !record.at.isBefore(entry.created) &&
              !record.at.isAfter(
                entry.created.add(Duration(milliseconds: entry.durationMs)),
              ),
        );

  Future<void> _run(
    Future<void> Function() action, {
    bool refresh = false,
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    await perform(context, action);
    if (mounted) {
      setState(() {
        _busy = false;
        if (refresh) _items = _inspect();
      });
    }
  }

  Future<void> _play(VideoEntry entry) => _run(() async {
    final media = await library.play(entry.id);
    try {
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => _Player(
            entry,
            media,
            _related(entry).toList(),
            widget.controller,
          ),
        ),
      );
    } finally {
      media.release();
    }
  }, refresh: true);

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.t('動画ライブラリ', 'Video library'))),
    body: FutureBuilder<VideoCatalog>(
      future: _items,
      builder: (context, snapshot) {
        final problems = snapshot.data?.problems ?? const <VideoProblem>[];
        final videos = (snapshot.data?.entries ?? const <VideoEntry>[])
            .where(
              (item) =>
                  (widget.relatedSession == null ||
                      item.sessionId == widget.relatedSession) &&
                  (widget.day == null ||
                      dayOf(item.created) == dayOf(widget.day!)) &&
                  (widget.player == null || item.playerId == widget.player) &&
                  (!_onlyFavorites || item.favorite) &&
                  (_outcome == null ||
                      _related(item)
                          .any((record) => record.outcome == _outcome)),
            )
            .toList();
        return PageBody(
          storageKey: 'videos',
          slivers: [
            SliverList.builder(
              itemCount: problems.length,
              itemBuilder: (context, index) =>
                  _problemEntry(context, problems[index], index),
            ),
            SliverList.builder(
              itemCount: videos.length,
              itemBuilder: (context, index) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _entry(context, videos[index]),
              ),
            ),
          ],
          children: [
            Text(
              context.t(
                '動画はこの端末に保存され、計測用の JSON バックアップには含まれません。',
                'Videos stay on this device and are outside measurement JSON backups.',
              ),
            ),
            SwitchListTile(
              value: _onlyFavorites,
              title: Text(context.t('お気に入りのみ', 'Favorites only')),
              onChanged: (value) => setState(() => _onlyFavorites = value),
            ),
            DropdownButtonFormField<Outcome>(
              isExpanded: true,
              initialValue: _outcome,
              decoration: InputDecoration(
                labelText: context.t('関連する判定', 'Related outcomes'),
              ),
              items: [
                DropdownMenuItem(
                  value: null,
                  child: Text(context.t('すべて', 'All')),
                ),
                for (final value in const [
                  Outcome.upright,
                  Outcome.cap,
                  Outcome.miss,
                ])
                  DropdownMenuItem(
                    value: value,
                    child: Text(context.outcome(value)),
                  ),
              ],
              onChanged: (value) => setState(() => _outcome = value),
            ),
            if (snapshot.hasError) ...[
              Text(context.t('動画を読み込めませんでした', 'Could not load videos')),
              TextButton(
                onPressed: () => setState(() => _items = _inspect()),
                child: Text(context.t('再試行', 'Retry')),
              ),
            ] else if (!snapshot.hasData)
              const LinearProgressIndicator()
            else if (videos.isEmpty && problems.isEmpty)
              Text(context.t('動画がありません', 'No matching videos')),
            ListenableBuilder(
              listenable: widget.controller,
              builder: (context, _) {
                final count = widget.controller.videoCreditProblems;
                if (count == 0) return const SizedBox.shrink();
                return Text(
                  context.t(
                    '??????? $count ???????????????????????????',
                    '$count video history updates could not be read. Other videos remain available.',
                  ),
                );
              },
            ),
            if (problems.isNotEmpty)
              Text(
                context.t(
                  '読み込めない動画は端末に残っています。元データを保存して復旧を試せます。',
                  'Unreadable videos remain on this device. Save their original bytes to attempt recovery.',
                ),
              ),
          ],
        );
      },
    ),
  );

  Widget _problemEntry(BuildContext context, VideoProblem problem, int index) {
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.warning_amber_rounded),
            title: Text(
              context.t(
                '?? ${index + 1} ???????????',
                'Video ${index + 1} metadata is unreadable',
              ),
            ),
            subtitle: Text(
              problem.id ?? context.t('?????', 'Unknown ID'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (problem.storageReference != null)
            Wrap(
              spacing: 6,
              children: [
                TextButton.icon(
                  onPressed: _busy
                      ? null
                      : () => _run(
                          () => library.downloadRecovery(problem),
                          refresh: true,
                        ),
                  icon: const Icon(Icons.download_outlined),
                  label: Text(context.t('???????', 'Save recovered bytes')),
                ),
                TextButton.icon(
                  onPressed: _busy
                      ? null
                      : () => _confirmDamagedDeletion(problem),
                  icon: const Icon(Icons.delete_outline),
                  label: Text(context.t('???????', 'Delete this item')),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Future<void> _confirmDamagedDeletion(VideoProblem problem) async {
    final accepted = await confirm(
      context,
      context.t('???????????', 'Delete unreadable video'),
      context.t(
        '????????????????????????????????????',
        'Delete this item only. Save its original bytes first if you need them.',
      ),
    );
    if (!accepted || !mounted) return;
    await _run(() async {
      await library.deleteDamaged(problem);
      await widget.controller.reconcileVideoCredits();
    }, refresh: true);
  }

  Widget _thumbnail(String? value) {
    const placeholder = Icon(Icons.ondemand_video, size: 40);
    if (value == null || value.length > 18000) return placeholder;
    try {
      return Image.memory(
        base64Decode(value),
        width: 76,
        height: 48,
        fit: BoxFit.cover,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => placeholder,
      );
    } on FormatException {
      return placeholder;
    }
  }

  Widget _entry(BuildContext context, VideoEntry entry) {
    final controller = widget.controller;
    final player = controller.player(entry.playerId)?.name;
    final bottle =
        controller.bottle(entry.bottleId)?.name ??
        _related(entry).firstOrNull?.bottleName;
    final duration = (entry.durationMs / 1000).toStringAsFixed(1);
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: _thumbnail(entry.thumbnail),
            title: Text(context.dateTime(entry.created)),
            subtitle: Text(
              [
                '$duration s',
                ?player,
                ?bottle,
                entry.extension.toUpperCase(),
              ].join(' · '),
            ),
            onTap: _busy ? null : () => _play(entry),
            trailing: IconButton(
              icon: Icon(entry.favorite ? Icons.star : Icons.star_border),
              tooltip: context.t('お気に入り', 'Favorite'),
              onPressed: _busy
                  ? null
                  : () => _run(
                      () => library.favorite(entry.id, !entry.favorite),
                      refresh: true,
                    ),
            ),
          ),
          if (entry.id.startsWith('interrupted-'))
            Text(
              context.t(
                '中断から回収した録画です。保存された区間を再生・書き出しできますが、途中終了で再生できない場合があります。',
                'Recovered recording. Saved data can be exported. An interrupted file may not play.',
              ),
            ),
          Wrap(
            spacing: 6,
            children: [
              TextButton.icon(
                onPressed: _busy
                    ? null
                    : () => _run(() => library.download(entry.id)),
                icon: const Icon(Icons.download_outlined),
                label: Text(context.t('端末に保存', 'Download')),
              ),
              if (entry.sessionId != null)
                TextButton.icon(
                  onPressed: _busy
                      ? null
                      : () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => Scaffold(
                              appBar: AppBar(
                                title: Text(
                                  context.t('関連する計測履歴', 'Related flips'),
                                ),
                              ),
                              body: ListenableBuilder(
                                listenable: controller,
                                builder: (context, _) => HistoryPage(
                                  controller: controller,
                                  unassignedOnly: false,
                                  relatedSession: entry.sessionId,
                                ),
                              ),
                            ),
                          ),
                        ),
                  icon: const Icon(Icons.history),
                  label: Text(context.t('計測履歴', 'Flip history')),
                ),
              TextButton.icon(
                onPressed: _busy
                    ? null
                    : () async {
                        final accepted = await confirm(
                          context,
                          context.t('動画を削除', 'Delete video'),
                          context.t(
                            '動画を削除します。関連する計測記録は保持されます。',
                            'Delete this video. Related flip records are kept.',
                          ),
                        );
                        if (accepted && mounted) {
                          await _run(
                            () => widget.controller.deleteVideo(
                              entry.id,
                              expectedRevision: entry.storageRevision,
                            ),
                            refresh: true,
                          );
                        }
                      },
                icon: const Icon(Icons.delete_outline),
                label: Text(context.t('削除', 'Delete')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Player extends StatefulWidget {
  const _Player(this.entry, this.media, this.records, this.controller);
  final VideoEntry entry;
  final MediaLink media;
  final List<FlipRecord> records;
  final FlipController controller;

  @override
  State<_Player> createState() => _PlayerState();
}

class _PlayerState extends State<_Player> {
  double _speed = 1;
  bool _overlay = false;
  VideoScene? _scene;
  bool _exporting = false;

  Future<void> _saveScene(VideoScene scene) async {
    setState(() => _exporting = true);
    final saved = await perform(context, () async {
      await widget.controller.saveVideoClip(
        widget.entry,
        scene.startMs,
        scene.endMs,
      );
    });
    if (!mounted) return;
    setState(() => _exporting = false);
    if (saved) {
      message(context, context.t('別の動画として保存しました', 'Saved as a separate video'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scenes = videoScenes(
      widget.records,
      widget.entry.created,
      widget.entry.durationMs,
    );
    final successes = widget.records
        .where((record) => record.outcome.isSuccess)
        .length;
    final attempts = widget.records
        .where((record) => record.outcome.isAttempt)
        .length;
    final percent = attempts == 0
        ? '—'
        : '${(successes * 100 / attempts).toStringAsFixed(0)}%';
    return Scaffold(
      appBar: AppBar(title: Text(context.t('動画再生', 'Play video'))),
      body: PageBody(
        storageKey: 'video-playback',
        children: [
          AspectRatio(
            aspectRatio:
                (widget.entry.width ?? 16) / (widget.entry.height ?? 9),
            child: Stack(
              children: [
                Positioned.fill(
                  child: videoView(
                    widget.media.url,
                    _speed,
                    startMs: _scene?.startMs,
                    endMs: _scene?.endMs,
                  ),
                ),
                if (_overlay)
                  Positioned(
                    top: 10,
                    left: 10,
                    child: StatusPill(
                      context.t(
                        '$successes 回成功 · $percent',
                        '$successes successful · $percent',
                      ),
                      color: uprightColor,
                    ),
                  ),
              ],
            ),
          ),
          if (scenes.isNotEmpty)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: Text(context.t('動画全体', 'Full video')),
                  selected: _scene == null,
                  onSelected: (_) => setState(() => _scene = null),
                ),
                for (final scene in scenes)
                  ChoiceChip(
                    label: Text(
                      '${context.outcome(scene.outcome)} · ${(scene.startMs / 1000).toStringAsFixed(1)} s',
                    ),
                    selected: scene == _scene,
                    onSelected: (_) => setState(() => _scene = scene),
                  ),
              ],
            ),
          if (_scene case final scene?)
            FilledButton.icon(
              onPressed: _exporting || !widget.controller.videos.canCut
                  ? null
                  : () => _saveScene(scene),
              icon: const Icon(Icons.content_cut),
              label: Text(
                _exporting
                    ? context.t('動画を生成中', 'Exporting clip')
                    : context.t(
                        'この場面を別動画に保存',
                        'Save this scene as a separate video',
                      ),
              ),
            ),
          if (_exporting) const LinearProgressIndicator(),
          DropdownButtonFormField<double>(
            isExpanded: true,
            initialValue: _speed,
            decoration: InputDecoration(
              labelText: context.t('再生速度', 'Playback speed'),
            ),
            items: [
              for (final rate in const [.25, .5, 1.0])
                DropdownMenuItem(value: rate, child: Text('$rate ×')),
            ],
            onChanged: (rate) {
              if (rate != null) setState(() => _speed = rate);
            },
          ),
          SwitchListTile(
            value: _overlay,
            title: Text(context.t('関連セッションの統計を表示', 'Show session statistics')),
            onChanged: (value) => setState(() => _overlay = value),
          ),
        ],
      ),
    );
  }
}
