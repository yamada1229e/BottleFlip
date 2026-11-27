part of 'models.dart';

enum HomeCard {
  rings,
  attempts,
  upright,
  caps,
  matches,
  videos,
  bottles,
  nextBadge,
  ranking,
  schedule,
  analysis,
}

class HomeLayout {
  HomeLayout(
    this.playerId, {
    Iterable<HomeCard>? order,
    Iterable<HomeCard> hidden = const [],
  }) : order = List.unmodifiable(order ?? HomeCard.values),
       hidden = Set.unmodifiable(hidden);
  final String? playerId;
  final List<HomeCard> order;
  final Set<HomeCard> hidden;
  static const defaultHidden = {
    HomeCard.attempts,
    HomeCard.upright,
    HomeCard.caps,
  };

  factory HomeLayout.fromJson(Json json) {
    final order = _boundedList(
      json['order'],
      HomeCard.values.length,
    ).map((value) => HomeCard.values.byName(value as String)).toList();
    final hidden = _boundedList(
      json['hidden'],
      HomeCard.values.length,
    ).map((value) => HomeCard.values.byName(value as String)).toSet();
    if (order.toSet().length != order.length) {
      throw const FormatException('Duplicate home card');
    }
    return HomeLayout(
      _optionalId(json['player']),
      order: [
        ...order,
        ...HomeCard.values.where((card) => !order.contains(card)),
      ],
      hidden: hidden,
    );
  }

  Json toJson() => {
    'player': playerId,
    'order': order.map((card) => card.name).toList(),
    'hidden': hidden.map((card) => card.name).toList(),
  };
}

enum GoalPeriod { daily, weekly, monthly, yearly }

class GoalTargets {
  const GoalTargets(this.attempts, this.upright, this.caps);
  final int attempts, upright, caps;
  bool get isEmpty => attempts == 0 && upright == 0 && caps == 0;

  factory GoalTargets.fromJson(Json json) {
    final goal = GoalTargets(
      _intRange(json['attempts'], 0, 1000000),
      _intRange(json['upright'], 0, 1000000),
      _intRange(json['caps'], 0, 1000000),
    );
    if (goal.isEmpty) throw const FormatException('Empty goal');
    return goal;
  }

  Json toJson() => {'attempts': attempts, 'upright': upright, 'caps': caps};
}

class GoalRule {
  const GoalRule(
    this.id,
    this.playerId,
    this.period,
    this.weekday,
    this.effective,
    this.targets,
  );
  final String id;
  final String? playerId;
  final GoalPeriod period;
  final int weekday;
  final DateTime effective;
  final GoalTargets targets;

  factory GoalRule.fromJson(Json json) {
    final rule = GoalRule(
      _id(json['id']),
      _optionalId(json['player']),
      GoalPeriod.values.byName(json['period'] as String),
      _intRange(json['weekday'], 0, 7),
      _archiveDate(json['effective']),
      GoalTargets.fromJson(json['targets'] as Json),
    );
    if (rule.period != GoalPeriod.daily && rule.weekday != 0) {
      throw const FormatException('Invalid goal weekday');
    }
    return rule;
  }

  Json toJson() => {
    'id': id,
    'player': playerId,
    'period': period.name,
    'weekday': weekday,
    'effective': effective.toUtc().toIso8601String(),
    'targets': targets.toJson(),
  };
}

class GoalHit {
  const GoalHit(
    this.playerId,
    this.period,
    this.start,
    this.reachedAt,
    this.targets,
  );
  final String? playerId;
  final GoalPeriod period;
  final DateTime start, reachedAt;
  final GoalTargets targets;

  Object get key => (playerId, period, start.millisecondsSinceEpoch);

  factory GoalHit.fromJson(Json json) {
    final start = _archiveDate(json['start']);
    final reached = _archiveDate(json['reached']);
    if (reached.isBefore(start)) {
      throw const FormatException('Invalid goal hit');
    }
    return GoalHit(
      _optionalId(json['player']),
      GoalPeriod.values.byName(json['period'] as String),
      start,
      reached,
      GoalTargets.fromJson(json['targets'] as Json),
    );
  }

  Json toJson() => {
    'player': playerId,
    'period': period.name,
    'start': start.toUtc().toIso8601String(),
    'reached': reachedAt.toUtc().toIso8601String(),
    'targets': targets.toJson(),
  };
}

enum ScheduleRepeat { once, daily, weekly, monthly }

class ScheduledPractice {
  const ScheduledPractice({
    required this.id,
    required this.title,
    required this.at,
    this.playerId,
    this.repeat = ScheduleRepeat.once,
    this.remindMinutes,
    this.remindedAt,
  });
  final String id, title;
  final String? playerId;
  final DateTime at;
  final ScheduleRepeat repeat;
  final int? remindMinutes;
  final DateTime? remindedAt;

  ScheduledPractice mark(DateTime occurrence) => ScheduledPractice(
    id: id,
    title: title,
    at: at,
    playerId: playerId,
    repeat: repeat,
    remindMinutes: remindMinutes,
    remindedAt: occurrence,
  );

  factory ScheduledPractice.fromJson(Json json) => ScheduledPractice(
    id: _id(json['id']),
    title: _text(json['title'], 80),
    at: _archiveDate(json['at']),
    playerId: _optionalId(json['player']),
    repeat: ScheduleRepeat.values.byName(json['repeat'] as String),
    remindMinutes: json['remind'] == null
        ? null
        : _intRange(json['remind'], 0, 60),
    remindedAt: json['remindedAt'] == null
        ? null
        : _archiveDate(json['remindedAt']),
  );

  Json toJson() => {
    'id': id,
    'title': title,
    'player': playerId,
    'at': at.toUtc().toIso8601String(),
    'repeat': repeat.name,
    'remind': remindMinutes,
    'remindedAt': remindedAt?.toUtc().toIso8601String(),
  };
}

class VideoCredit {
  const VideoCredit(this.id, this.at, this.playerId, this.clip);
  final String id;
  final String? playerId;
  final DateTime at;
  final bool clip;

  factory VideoCredit.fromJson(Json json) => VideoCredit(
    _id(json['id']),
    _archiveDate(json['at']),
    _optionalId(json['player']),
    json['clip'] as bool,
  );

  Json toJson() => {
    'id': id,
    'at': at.toUtc().toIso8601String(),
    'player': playerId,
    'clip': clip,
  };
}

class BadgeAnnouncement {
  const BadgeAnnouncement(this.playerId, this.badge);
  final String? playerId;
  final String badge;
  (String?, String) get key => (playerId, badge);

  factory BadgeAnnouncement.fromJson(Json json) =>
      BadgeAnnouncement(_optionalId(json['player']), _text(json['badge'], 64));
  Json toJson() => {'player': playerId, 'badge': badge};
}

class ActivityJournal {
  const ActivityJournal({
    this.layouts = const [],
    this.goals = const [],
    this.hits = const [],
    this.schedules = const [],
    this.videos = const [],
    this.announcements = const [],
  });
  final List<HomeLayout> layouts;
  final List<GoalRule> goals;
  final List<GoalHit> hits;
  final List<ScheduledPractice> schedules;
  final List<VideoCredit> videos;
  final List<BadgeAnnouncement> announcements;

  bool get isEmpty =>
      layouts.isEmpty &&
      goals.isEmpty &&
      hits.isEmpty &&
      schedules.isEmpty &&
      videos.isEmpty &&
      announcements.isEmpty;

  static const sections = {
    'layouts',
    'goals',
    'goalHits',
    'schedules',
    'videoCredits',
    'badgeAnnouncements',
  };

  Map<String, Iterable<Json>> get fields => {
    if (layouts.isNotEmpty) 'layouts': layouts.map((item) => item.toJson()),
    if (goals.isNotEmpty) 'goals': goals.map((item) => item.toJson()),
    if (hits.isNotEmpty) 'goalHits': hits.map((item) => item.toJson()),
    if (schedules.isNotEmpty)
      'schedules': schedules.map((item) => item.toJson()),
    if (videos.isNotEmpty) 'videoCredits': videos.map((item) => item.toJson()),
    if (announcements.isNotEmpty)
      'badgeAnnouncements': announcements.map((item) => item.toJson()),
  };

  HomeLayout layoutFor(String? player) =>
      layouts.where((layout) => layout.playerId == player).firstOrNull ??
      HomeLayout(player, hidden: HomeLayout.defaultHidden);

  ActivityJournal copyWith({
    Iterable<HomeLayout>? layouts,
    Iterable<GoalRule>? goals,
    Iterable<GoalHit>? hits,
    Iterable<ScheduledPractice>? schedules,
    Iterable<VideoCredit>? videos,
    Iterable<BadgeAnnouncement>? announcements,
  }) => ActivityJournal(
    layouts: layouts == null ? this.layouts : List.unmodifiable(layouts),
    goals: goals == null ? this.goals : List.unmodifiable(goals),
    hits: hits == null ? this.hits : List.unmodifiable(hits),
    schedules: schedules == null
        ? this.schedules
        : List.unmodifiable(schedules),
    videos: videos == null ? this.videos : List.unmodifiable(videos),
    announcements: announcements == null
        ? this.announcements
        : List.unmodifiable(announcements),
  );

  factory ActivityJournal.fromJson(Json json) {
    List<T> parse<T>(
      String key,
      T Function(Json) decode,
      Object? Function(T) identity,
    ) {
      final list = json[key] as List? ?? const [];
      final ids = <Object?>{};
      final results = <T>[];
      for (final value in list) {
        final item = decode(value as Json);
        if (!ids.add(identity(item))) {
          throw FormatException('Duplicate journal item in $key');
        }
        results.add(item);
      }
      return List.unmodifiable(results);
    }

    return ActivityJournal(
      layouts: parse('layouts', HomeLayout.fromJson, (item) => item.playerId),
      goals: parse('goals', GoalRule.fromJson, (item) => item.id),
      hits: parse('goalHits', GoalHit.fromJson, (item) => item.key),
      schedules: parse(
        'schedules',
        ScheduledPractice.fromJson,
        (item) => item.id,
      ),
      videos: parse('videoCredits', VideoCredit.fromJson, (item) => item.id),
      announcements: parse(
        'badgeAnnouncements',
        BadgeAnnouncement.fromJson,
        (item) => item.key,
      ),
    );
  }
}
