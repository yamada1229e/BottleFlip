import 'package:material_ui/material_ui.dart';

import '../domain/models.dart';
import '../services/controller.dart';
import 'design.dart';

String homeCardLabel(BuildContext context, HomeCard card) => switch (card) {
  HomeCard.rings => context.t('アクティビティリング', 'Activity rings'),
  HomeCard.attempts => context.t('挑戦回数', 'Attempts'),
  HomeCard.upright => context.t('通常成功数・成功率', 'Upright landings and rate'),
  HomeCard.caps => context.t('キャップ成功数・成功率', 'Cap landings and rate'),
  HomeCard.matches => context.t('最近の対戦', 'Recent matches'),
  HomeCard.videos => context.t('最近の動画', 'Recent videos'),
  HomeCard.bottles => context.t('お気に入りボトル', 'Favorite bottles'),
  HomeCard.nextBadge => context.t('次の実績', 'Next badge'),
  HomeCard.ranking => context.t('週間ランキング', 'Weekly rankings'),
  HomeCard.schedule => context.t('練習予定', 'Upcoming practice'),
  HomeCard.analysis => context.t('スマート分析', 'Practice insights'),
};

Future<void> editHomeLayout(
  BuildContext context,
  FlipController controller,
  String? player,
) => showDialog<void>(
  context: context,
  builder: (_) => _LayoutEditor(controller, player),
);

class _LayoutEditor extends StatefulWidget {
  const _LayoutEditor(this.controller, this.player);
  final FlipController controller;
  final String? player;
  @override
  State<_LayoutEditor> createState() => _LayoutEditorState();
}

class _LayoutEditorState extends State<_LayoutEditor> {
  late final initial = widget.controller.data.journal.layoutFor(widget.player);
  late final order = initial.order.toList();
  late final hidden = initial.hidden.toSet();
  bool _working = false, _reset = false;

  void _move(int from, int to) {
    if (_working || to < 0 || to >= order.length) return;
    setState(() {
      order.insert(to, order.removeAt(from));
      _reset = false;
    });
  }

  Future<void> _save() async {
    setState(() => _working = true);
    final ok = await perform(context, () {
      if (_reset) return widget.controller.resetHomeLayout(widget.player);
      return widget.controller.saveHomeLayout(
        HomeLayout(widget.player, order: order, hidden: hidden),
      );
    });
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.t('ホームの表示', 'Customize home')),
    content: SizedBox(
      width: 480,
      height: MediaQuery.sizeOf(context).height * .55,
      child: ReorderableListView.builder(
        onReorderItem: _move,
        buildDefaultDragHandles: false,
        itemCount: order.length,
        itemBuilder: (context, index) {
          final item = order[index];
          final toggle = Checkbox(
              value: !hidden.contains(item),
              semanticLabel: homeCardLabel(context, item),
              onChanged: _working
                  ? null
                  : (selected) => setState(() {
                      selected == true ? hidden.remove(item) : hidden.add(item);
                      _reset = false;
                    }),
            );
          final controls = Wrap(
              children: [
                IconButton(
                  onPressed: index == 0 || _working
                      ? null
                      : () => _move(index, index - 1),
                  tooltip: context.t('上へ', 'Move up'),
                  icon: const Icon(Icons.keyboard_arrow_up),
                ),
                IconButton(
                  onPressed: index == order.length - 1 || _working
                      ? null
                      : () => _move(index, index + 1),
                  tooltip: context.t('下へ', 'Move down'),
                  icon: const Icon(Icons.keyboard_arrow_down),
                ),
                if (!_working)
                  ReorderableDragStartListener(
                    index: index,
                    child: Tooltip(
                      message: context.t('ドラッグして並べ替え', 'Drag to reorder'),
                      child: const Icon(Icons.drag_handle),
                    ),
                  ),
              ],
            );
          return LayoutBuilder(
            key: ValueKey(item),
            builder: (context, constraints) {
              if (constraints.maxWidth < MediaQuery.textScalerOf(context).scale(300)) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Row(children: [toggle, Expanded(child: Text(homeCardLabel(context, item)))]),
                    controls,
                    const Divider(height: 1),
                  ],
                );
              }
              return ListTile(
                contentPadding: EdgeInsets.zero, leading: toggle,
                title: Text(homeCardLabel(context, item)), trailing: controls,
              );
            },
          );
        },
      ),
    ),
    actions: [
      TextButton(
        onPressed: _working
            ? null
            : () => setState(() {
                order
                  ..clear()
                  ..addAll(HomeCard.values);
                hidden
                  ..clear()
                  ..addAll(HomeLayout.defaultHidden);
                _reset = true;
              }),
        child: Text(context.t('初期設定へ', 'Reset')),
      ),
      TextButton(
        onPressed: _working ? null : () => Navigator.pop(context),
        child: Text(context.t('キャンセル', 'Cancel')),
      ),
      FilledButton(
        onPressed: _working ? null : _save,
        child: Text(context.t('保存', 'Save')),
      ),
    ],
  );
}
