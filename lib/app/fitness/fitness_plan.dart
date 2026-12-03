import 'dart:convert';

import '../../l10n/app_localizations.dart';

enum FitnessStage {
  foundation,
  progression;

  String label(AppLocalizations l) => switch (this) {
    FitnessStage.foundation => l.fitnessFoundation,
    FitnessStage.progression => l.fitnessProgression,
  };
}

/// Device-local preferences. Training sessions freeze these values at start.
class FitnessSettings {
  const FitnessSettings({
    this.stage = FitnessStage.foundation,
    this.rounds = 3,
    this.restSeconds = 40,
    this.roundRestSeconds = 90,
  });

  final FitnessStage stage;
  final int rounds;
  final int restSeconds;
  final int roundRestSeconds;

  static FitnessSettings decode(String? raw) {
    if (raw == null) return const FitnessSettings();
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return FitnessSettings(
        stage: json['stage'] == 'progression'
            ? FitnessStage.progression
            : FitnessStage.foundation,
        rounds: json['rounds'] == 2 ? 2 : 3,
        restSeconds: const [30, 40, 45].contains(json['restSeconds'])
            ? json['restSeconds'] as int
            : 40,
        roundRestSeconds: const [90, 120].contains(json['roundRestSeconds'])
            ? json['roundRestSeconds'] as int
            : 90,
      );
    } on FormatException {
      return const FitnessSettings();
    } on TypeError {
      return const FitnessSettings();
    }
  }

  String encode() => jsonEncode({
    'stage': stage.name,
    'rounds': rounds,
    'restSeconds': restSeconds,
    'roundRestSeconds': roundRestSeconds,
  });
}

class FitnessStep {
  const FitnessStep({
    required this.id,
    required this.kind,
    required this.title,
    required this.target,
    required this.detail,
    required this.seconds,
    this.round = 0,
  });

  final String id;
  final String kind;
  final String title;
  final String target;
  final String detail;

  /// Zero means a repetition-based exercise, never an estimated countdown.
  final int seconds;
  final int round;

  bool get isRest => kind == 'rest' || kind == 'roundRest';

  Map<String, Object> toJson() => {
    'id': id,
    'kind': kind,
    'title': title,
    'target': target,
    'detail': detail,
    'seconds': seconds,
    'round': round,
  };

  factory FitnessStep.fromJson(Map<String, dynamic> json) => FitnessStep(
    id: json['id'] as String,
    kind: json['kind'] as String,
    title: json['title'] as String,
    target: json['target'] as String,
    detail: json['detail'] as String,
    seconds: json['seconds'] as int,
    round: json['round'] as int,
  );
}

/// Ordered intervals; a round break replaces the last action break.
List<FitnessStep> buildFitnessPlan(
  FitnessSettings settings,
  AppLocalizations l,
) {
  final advanced = settings.stage == FitnessStage.progression;
  final steps = <FitnessStep>[];
  void add(
    String id,
    String kind,
    String title,
    String target,
    String detail,
    int seconds, [
    int round = 0,
  ]) {
    steps.add(
      FitnessStep(
        id: id,
        kind: kind,
        title: title,
        target: target,
        detail: detail,
        seconds: seconds,
        round: round,
      ),
    );
  }

  add(
    'march',
    'warmup',
    l.fitnessMarch,
    l.fitnessSeconds(60),
    l.fitnessMarchTip,
    60,
  );
  add(
    'arms',
    'warmup',
    l.fitnessArms,
    l.fitnessArmsTarget,
    l.fitnessArmsTip,
    0,
  );
  add(
    'hips',
    'warmup',
    l.fitnessHips,
    l.fitnessHipsTarget,
    l.fitnessHipsTip,
    0,
  );
  add(
    'shallow',
    'warmup',
    l.fitnessShallowSquat,
    l.fitnessReps(10),
    l.fitnessSquatTip,
    0,
  );
  for (var r = 1; r <= settings.rounds; r++) {
    final exercises = <FitnessStep>[];
    void exercise(
      String id,
      String title,
      String target,
      String detail, [
      int seconds = 0,
    ]) {
      exercises.add(
        FitnessStep(
          id: '${r}_$id',
          kind: 'exercise',
          title: title,
          target: target,
          detail: detail,
          seconds: seconds,
          round: r,
        ),
      );
    }

    if (advanced) {
      exercise(
        'split_left',
        l.fitnessSplitLeft,
        l.fitnessReps(8),
        l.fitnessSplitTip,
      );
      exercise(
        'split_right',
        l.fitnessSplitRight,
        l.fitnessReps(8),
        l.fitnessSplitTip,
      );
    } else {
      exercise('squat', l.fitnessSquat, l.fitnessReps(12), l.fitnessSquatTip);
    }
    exercise(
      'pushup',
      advanced ? l.fitnessLowPushup : l.fitnessWallPushup,
      l.fitnessReps(10),
      l.fitnessPushupTip,
    );
    exercise(
      'bridge',
      advanced ? l.fitnessHoldBridge : l.fitnessBridge,
      l.fitnessReps(15),
      advanced ? l.fitnessHoldBridgeTip : l.fitnessBridgeTip,
    );
    exercise('w', l.fitnessW, l.fitnessReps(advanced ? 15 : 12), l.fitnessWTip);
    exercise(
      'plank',
      advanced ? l.fitnessPlank : l.fitnessKneePlank,
      l.fitnessSeconds(advanced ? 35 : 30),
      l.fitnessPlankTip,
      advanced ? 35 : 30,
    );
    for (var i = 0; i < exercises.length; i++) {
      steps.add(exercises[i]);
      if (i < exercises.length - 1) {
        add(
          '${r}_rest_$i',
          'rest',
          l.fitnessRest,
          l.fitnessSeconds(settings.restSeconds),
          l.fitnessRestTip,
          settings.restSeconds,
          r,
        );
      } else if (r < settings.rounds) {
        add(
          '${r}_round_rest',
          'roundRest',
          l.fitnessRoundRest,
          l.fitnessSeconds(settings.roundRestSeconds),
          l.fitnessRestTip,
          settings.roundRestSeconds,
          r,
        );
      }
    }
  }
  add(
    'quad_left',
    'stretch',
    l.fitnessQuadLeft,
    l.fitnessSeconds(20),
    l.fitnessQuadTip,
    20,
  );
  add(
    'quad_right',
    'stretch',
    l.fitnessQuadRight,
    l.fitnessSeconds(20),
    l.fitnessQuadTip,
    20,
  );
  add(
    'glute_left',
    'stretch',
    l.fitnessGluteLeft,
    l.fitnessSeconds(20),
    l.fitnessGluteTip,
    20,
  );
  add(
    'glute_right',
    'stretch',
    l.fitnessGluteRight,
    l.fitnessSeconds(20),
    l.fitnessGluteTip,
    20,
  );
  add(
    'child',
    'stretch',
    l.fitnessChild,
    l.fitnessSeconds(100),
    l.fitnessChildTip,
    100,
  );
  return List.unmodifiable(steps);
}

/// Countdown formatting only; no wall-clock or date arithmetic.
String fitnessCountdown(int milliseconds) {
  final seconds = (milliseconds.clamp(0, 86400000) / 1000).ceil();
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}
