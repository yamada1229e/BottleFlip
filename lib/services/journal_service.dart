part of 'controller.dart';

extension PracticeJournal on FlipController {
  Future<void> saveHomeLayout(HomeLayout layout) => _write((data) {
    final checked = HomeLayout.fromJson(layout.toJson());
    final remaining = data.journal.layouts.where(
      (item) => item.playerId != checked.playerId,
    );
    return data.copyWith(
      journal: data.journal.copyWith(layouts: [...remaining, checked]),
    );
  });

  Future<void> resetHomeLayout(String? player) => _write(
    (data) => data.copyWith(
      journal: data.journal.copyWith(
        layouts: data.journal.layouts.where((item) => item.playerId != player),
      ),
    ),
  );

  Future<void> saveGoal(
    String? player,
    GoalPeriod period,
    int weekday,
    GoalTargets target,
  ) => _write((data) {
    final start = nextGoalEffective(
      data.journal.goals,
      player,
      period,
      weekday,
      now,
    );
    final rule = GoalRule.fromJson(
      GoalRule(_id(), player, period, weekday, start, target).toJson(),
    );
    final previous = data.journal.goals.where(
      (item) =>
          item.playerId != player ||
          item.period != period ||
          item.weekday != weekday ||
          !item.effective.isAtSameMomentAs(start),
    );
    return data.copyWith(
      journal: data.journal.copyWith(goals: [...previous, rule]),
    );
  }, checkGoals: true);

  Future<void> savePractice({
    String? id,
    String? player,
    required String title,
    required DateTime at,
    required ScheduleRepeat repeat,
    int? remindMinutes,
  }) => _write((data) {
    final item = ScheduledPractice.fromJson(
      ScheduledPractice(
        id: id ?? _id(),
        title: title,
        at: at,
        playerId: player,
        repeat: repeat,
        remindMinutes: remindMinutes,
      ).toJson(),
    );
    final before = data.journal.schedules.where((other) => other.id != item.id);
    return data.copyWith(
      journal: data.journal.copyWith(schedules: [...before, item]),
    );
  });

  Future<void> deletePractice(String id) => _write(
    (data) => data.copyWith(
      journal: data.journal.copyWith(
        schedules: data.journal.schedules.where((item) => item.id != id),
      ),
    ),
  );

  Future<void> checkPracticeReminders() async {
    if (!preferences.notices.contains(Notice.schedule) ||
        !data.journal.schedules.any((item) => dueReminder(item, now) != null)) {
      return;
    }
    final names = <String>[];
    try {
      await _write((data) {
        final at = now;
        final updated = [
          for (final item in data.journal.schedules)
            if (dueReminder(item, at) case final due?)
              (item.mark(due), item.title)
            else
              (item, null),
        ];
        names.addAll(updated.map((item) => item.$2).nonNulls);
        if (names.isEmpty) return data;
        return data.copyWith(
          journal: data.journal.copyWith(
            schedules: updated.map((item) => item.$1),
          ),
        );
      });
      if (!_disposed && names.isNotEmpty) {
        _events.add(
          AppEvent(notice: Notice.schedule, detail: names.take(3).join(' · ')),
        );
      }
    } catch (_) {
      // A failing storage transaction must not mark reminders as delivered.
    }
  }

  Future<void> reconcileVideoCredits() {
    if (_disposed || !videos.supported) return Future.value();
    final work = (_videoReconciliation ?? Future<void>.value()).then((_) async {
      if (_disposed) return;
      for (var attempt = 0; attempt < 2 && !_disposed; attempt++) {
        try {
          final pending = await videos.pendingChanges();
          if (_disposed) return;
          if (_videoCreditProblems != pending.damaged) {
            _videoCreditProblems = pending.damaged;
            _changed();
          }
          if (pending.changes.isEmpty) return;
          await _write(
            (data) => applyVideoCredits(data, pending.changes),
            announce: true,
            videoChanges: pending.changes,
          );
          return;
        } on SnapshotConflict {
          // _write refreshed the snapshot. Read the current receipts again.
        } on VideoChangesConflict {
          // Another tab replaced or consumed a receipt before this commit.
        } catch (_) {
          // Storage failures leave the receipts available for a later retry.
          return;
        }
      }
    });
    _videoReconciliation = work;
    return work.whenComplete(() {
      if (identical(_videoReconciliation, work)) _videoReconciliation = null;
    });
  }

  Future<void> deleteVideo(String id, {String? expectedRevision}) async {
    await videos.delete(id, expectedRevision: expectedRevision);
    await reconcileVideoCredits();
  }
}
