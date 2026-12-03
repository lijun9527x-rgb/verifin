import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verifin/app/fitness/fitness_controller.dart';
import 'package:verifin/app/fitness/fitness_plan.dart';
import 'package:verifin/l10n/app_localizations_zh.dart';
import 'package:verifin/local_storage/local_storage.dart';
import 'package:verifin/pages/fitness_page.dart';

import 'support/test_harness.dart';

class _FitnessPort implements FitnessPort {
  bool allowed = true;
  String? state;
  final commands = <Map<String, Object?>>[];
  Completer<String?>? pendingLoad;

  @override
  Future<bool> requestPermission() async => allowed;
  @override
  Future<String?> load() => pendingLoad?.future ?? Future.value(state);
  @override
  Future<String?> command(Map<String, Object?> arguments) async {
    commands.add(arguments);
    if (arguments['command'] == 'start') {
      state = jsonEncode({
        'id': 'session',
        'status': 'running',
        'index': 0,
        'remainingMs': 60000,
        'steps': arguments['steps'],
      });
    }
    return state;
  }
}

class _FailingStore extends LocalKeyValueStore {
  @override
  Future<void> writeAndFlush(String key, String value) async =>
      throw StateError('Storage unavailable');
}

String _state(
  List<FitnessStep> steps, {
  int index = 0,
  String status = 'running',
  int remainingMs = 30000,
  bool interrupted = false,
}) => jsonEncode({
  'id': 'session',
  'status': status,
  'index': index,
  'remainingMs': remainingMs,
  'interrupted': interrupted,
  'steps': steps.map((e) => e.toJson()).toList(),
});

void main() {
  useTestDatabases();
  final l = AppLocalizationsZh();

  test('运动偏好不进账目备份，账目初始化保留运动偏好', () async {
    final store = LocalKeyValueStore();
    final controller = await makeController(store);
    const settings = FitnessSettings(rounds: 2, restSeconds: 45);
    await controller.fitness.saveSettings(settings);
    expect(controller.exportDataJson(), isNot(contains('fitness')));
    expect(await controller.resetAllData(), isTrue);
    expect(store.read(fitnessSettingsKey), settings.encode());
    expect(controller.fitness.settings.encode(), settings.encode());
    controller.dispose();
    final restored = await makeController(store);
    expect(restored.fitness.settings.encode(), settings.encode());
    restored.dispose();
  });

  test('基础计划：次数动作不猜测时间、轮间休息替代动作间休息、末轮直接拉伸', () {
    final steps = buildFitnessPlan(const FitnessSettings(), l);
    expect(steps.first.seconds, 60);
    expect(
      steps.where((s) => s.kind == 'warmup' && s.seconds == 0),
      hasLength(3),
    );
    expect(
      steps.where((s) => s.kind == 'exercise' && s.seconds == 0),
      hasLength(12),
    );
    expect(steps.where((s) => s.kind == 'rest'), hasLength(12));
    expect(steps.where((s) => s.kind == 'roundRest'), hasLength(2));
    expect(
      steps.where((s) => s.id.endsWith('_plank')).map((s) => s.seconds),
      everyElement(30),
    );
    expect(
      steps
          .where((s) => s.kind == 'stretch')
          .fold<int>(0, (n, s) => n + s.seconds),
      180,
    );
    final lastPlank = steps.indexWhere((s) => s.id == '3_plank');
    expect(steps[lastPlank + 1].kind, 'stretch');
    expect(steps.map((s) => s.id).toSet().length, steps.length);
    for (final s in steps) {
      expect(FitnessStep.fromJson(s.toJson()).toJson(), s.toJson());
    }
  });

  test('进阶计划分别确认左右腿，使用已选轮数和休息间隔', () {
    final steps = buildFitnessPlan(
      const FitnessSettings(
        stage: FitnessStage.progression,
        rounds: 2,
        restSeconds: 45,
        roundRestSeconds: 120,
      ),
      l,
    );
    expect(steps.where((s) => s.id.endsWith('split_left')), hasLength(2));
    expect(steps.where((s) => s.id.endsWith('split_right')), hasLength(2));
    expect(
      steps
          .where((s) => s.kind == 'exercise' && s.seconds > 0)
          .map((s) => s.seconds),
      everyElement(35),
    );
    expect(
      steps.where((s) => s.kind == 'rest').map((s) => s.seconds),
      everyElement(45),
    );
    expect(steps.where((s) => s.kind == 'roundRest').single.seconds, 120);
    expect(steps.any((s) => s.round == 3), isFalse);
  });

  test('偏好冷启动恢复、损坏值回默认、倒计时向上取整且不显示负数', () {
    const settings = FitnessSettings(
      stage: FitnessStage.progression,
      rounds: 2,
      restSeconds: 30,
      roundRestSeconds: 120,
    );
    expect(
      FitnessSettings.decode(settings.encode()).encode(),
      settings.encode(),
    );
    for (final raw in [null, 'bad', '[]', '{"restSeconds":"oops"}']) {
      expect(
        FitnessSettings.decode(raw).encode(),
        const FitnessSettings().encode(),
      );
    }
    expect(fitnessCountdown(30001), '0:31');
    expect(fitnessCountdown(-1), '0:00');
    expect(fitnessCountdown(90000), '1:30');
  });

  test('拒绝通知授权不开始；轮询不清掉权限说明', () async {
    final port = _FitnessPort()..allowed = false;
    final c = FitnessController(store: LocalKeyValueStore(), port: port);
    addTearDown(c.dispose);
    await c.refresh();
    await c.start(l);
    expect(c.failure, FitnessFailure.permission);
    expect(port.commands, isEmpty);
    await c.refresh();
    expect(c.failure, FitnessFailure.permission);
  });

  test('已保存设置冷启动读取，保存失败保留原设置', () async {
    final store = LocalKeyValueStore();
    final c = FitnessController(store: store, port: _FitnessPort());
    const changed = FitnessSettings(rounds: 2, restSeconds: 45);
    expect(await c.saveSettings(changed), isTrue);
    final next = FitnessController(store: store, port: _FitnessPort());
    expect(next.settings.encode(), changed.encode());
    final failed = FitnessController(
      store: _FailingStore(),
      port: _FitnessPort(),
    );
    expect(await failed.saveSettings(changed), isFalse);
    expect(failed.settings.rounds, 3);
    expect(failed.failure, FitnessFailure.save);
    c.dispose();
    next.dispose();
    failed.dispose();
  });

  test('原生快照是计时权威，完成命令携带会话与步骤以拒绝重复点击', () async {
    final port = _FitnessPort();
    final c = FitnessController(store: LocalKeyValueStore(), port: port);
    addTearDown(c.dispose);
    await c.refresh();
    await c.start(l);
    final steps = c.session!.steps;
    final squat = steps.indexWhere((s) => s.id == '1_squat');
    port.state = _state(steps, index: squat, remainingMs: 0);
    await c.refresh();
    expect(c.session!.current!.id, '1_squat');
    await c.command('complete');
    expect(port.commands.last, {
      'command': 'complete',
      'sessionId': 'session',
      'index': squat,
    });
    // No Dart countdown advances a native step on its own.
    await c.refresh();
    expect(c.session!.index, squat);
  });

  test('较早的状态读取不能覆盖较新的开始命令', () async {
    final port = _FitnessPort();
    final c = FitnessController(store: LocalKeyValueStore(), port: port);
    addTearDown(c.dispose);
    await c.refresh();
    port.pendingLoad = Completer<String?>();
    final reading = c.refresh();
    await c.start(l);
    expect(c.session?.status, 'running');
    port.pendingLoad!.complete(null);
    await reading;
    expect(c.session?.status, 'running');
  });

  testWidgets('窄屏训练页：次数动作完成、计时动作自动、暂停与恢复', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 760);
    addTearDown(tester.view.reset);
    final steps = buildFitnessPlan(const FitnessSettings(), l);
    final squat = steps.indexWhere((s) => s.id == '1_squat');
    final port = _FitnessPort()
      ..state = _state(steps, index: squat, remainingMs: 0);
    final c = FitnessController(store: LocalKeyValueStore(), port: port);
    await tester.pumpWidget(
      zhMaterialApp(home: FitnessPage(debugController: c)),
    );
    await tester.pumpAndSettle();
    expect(find.text('徒手深蹲'), findsOneWidget);
    expect(find.byKey(const ValueKey('fitness_complete')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('fitness_complete')));
    await tester.pumpAndSettle();
    expect(port.commands.last['command'], 'complete');
    port.state = _state(steps, index: squat + 1, remainingMs: 40000);
    await c.refresh();
    await tester.pumpAndSettle();
    expect(find.text('0:40'), findsOneWidget);
    expect(find.byKey(const ValueKey('fitness_complete')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('fitness_pause')));
    await tester.pumpAndSettle();
    expect(port.commands.last['command'], 'pause');
    port.state = _state(
      steps,
      index: squat + 1,
      status: 'paused',
      interrupted: true,
    );
    await c.refresh();
    await tester.pumpAndSettle();
    expect(find.text(l.fitnessInterrupted), findsOneWidget);
    expect(find.text('继续训练'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    c.dispose();
  });

  testWidgets('Android 权限错误清晰显示，可重试；页面销毁取消轮询', (tester) async {
    final port = _FitnessPort()..allowed = false;
    final c = FitnessController(store: LocalKeyValueStore(), port: port);
    await tester.pumpWidget(
      zhMaterialApp(home: FitnessPage(debugController: c)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('fitness_start')));
    await tester.pumpAndSettle();
    expect(find.text(l.fitnessPermissionRequired), findsOneWidget);
    expect(find.text(l.fitnessOpenNotifications), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    c.dispose();
  });

  testWidgets('动作说明能在实色卡片中展开并显示当前动作内容', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 760);
    addTearDown(tester.view.reset);
    final steps = buildFitnessPlan(const FitnessSettings(), l);
    final squat = steps.indexWhere((step) => step.id == '1_squat');
    final port = _FitnessPort()
      ..state = _state(steps, index: squat, remainingMs: 0);
    final c = FitnessController(store: LocalKeyValueStore(), port: port);
    await tester.pumpWidget(
      zhMaterialApp(home: FitnessPage(debugController: c)),
    );
    await tester.pumpAndSettle();
    final instructions = find.text(l.fitnessInstructions);
    await tester.ensureVisible(instructions);
    await tester.pumpAndSettle();
    await tester.tap(instructions);
    await tester.pumpAndSettle();
    expect(find.text(steps[squat].detail), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    c.dispose();
  });
}
