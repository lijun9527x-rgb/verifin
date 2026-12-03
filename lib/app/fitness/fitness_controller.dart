import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../l10n/app_localizations.dart';
import '../../local_storage/local_storage.dart';
import '../logging/app_logger.dart';
import '../platform_bridge.dart';
import 'fitness_plan.dart';

const fitnessSettingsKey = 'verifin.fitness_settings.v1';

enum FitnessFailure { permission, unavailable, operation, save }

class FitnessSession {
  FitnessSession.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      status = json['status'] as String,
      index = json['index'] as int,
      remainingMs = json['remainingMs'] as int,
      interrupted = json['interrupted'] as bool? ?? false,
      steps = (json['steps'] as List<dynamic>)
          .map((e) => FitnessStep.fromJson(e as Map<String, dynamic>))
          .toList(growable: false);

  final String id;
  final String status;
  final int index;
  final int remainingMs;
  final bool interrupted;
  final List<FitnessStep> steps;
  bool get active => status == 'running' || status == 'paused';
  bool get paused => status == 'paused';
  FitnessStep? get current => index < steps.length ? steps[index] : null;
  FitnessStep? get next => index + 1 < steps.length ? steps[index + 1] : null;
}

abstract interface class FitnessPort {
  Future<bool> requestPermission();
  Future<String?> load();
  Future<String?> command(Map<String, Object?> arguments);
}

class AndroidFitnessPort implements FitnessPort {
  const AndroidFitnessPort();

  @override
  Future<bool> requestPermission() => AppFitnessBridge.requestPermission();
  @override
  Future<String?> load() => AppFitnessBridge.load();
  @override
  Future<String?> command(Map<String, Object?> arguments) =>
      AppFitnessBridge.command(arguments);
}

/// Owned by VeriFinController. UI never reads storage or drives countdowns.
/// Android is the only session clock; polling merely refreshes the projection.
class FitnessController extends ChangeNotifier {
  FitnessController({
    required LocalKeyValueStore store,
    AppLogger? logger,
    FitnessPort port = const AndroidFitnessPort(),
  }) : settings = FitnessSettings.decode(store.read(fitnessSettingsKey)),
       // Preserve a public injection seam for the Android port and focused tests.
       // ignore: prefer_initializing_formals
       _port = port,
       // Keep the public named argument independent of the private storage field.
       // ignore: prefer_initializing_formals
       _store = store,
       // Keep logger injection consistent with the root controller's public API.
       // ignore: prefer_initializing_formals
       _logger = logger;

  final LocalKeyValueStore _store;
  final AppLogger? _logger;
  final FitnessPort _port;
  FitnessSettings settings;
  FitnessSession? session;
  FitnessFailure? failure;
  bool busy = false;
  bool loaded = false;
  bool _refreshing = false;
  bool _disposed = false;
  int _generation = 0;
  AppLocalizations? _planLocale;
  List<FitnessStep> _plan = const [];
  List<FitnessStep> previewSteps = const [];

  /// Prepare on dependency/settings changes, outside the widget render path.
  void preparePlan(AppLocalizations l) {
    _planLocale = l;
    _plan = buildFitnessPlan(settings, l);
    previewSteps = List.unmodifiable(
      _plan.where((step) => step.round <= 1 && !step.isRest),
    );
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  void _accept(String? raw) {
    session = raw == null
        ? null
        : FitnessSession.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    loaded = true;
  }

  Future<void> refresh({bool retry = false}) async {
    if (busy || _refreshing || _disposed) return;
    if (retry) failure = null;
    final generation = _generation;
    _refreshing = true;
    try {
      final raw = await _port.load();
      if (generation == _generation) _accept(raw);
    } catch (error, stack) {
      if (generation != _generation) return;
      if (failure == null) {
        _logger?.error(
          '运动状态读取失败',
          source: 'fitness',
          error: error,
          stackTrace: stack,
        );
      }
      failure = error is MissingPluginException
          ? FitnessFailure.unavailable
          : FitnessFailure.operation;
    } finally {
      _refreshing = false;
      _changed();
    }
  }

  Future<bool> saveSettings(FitnessSettings value) async {
    try {
      await _store.writeAndFlush(fitnessSettingsKey, value.encode());
      settings = value;
      if (_planLocale case final locale?) preparePlan(locale);
      failure = null;
      _changed();
      return true;
    } catch (error, stack) {
      _logger?.error(
        '运动设置保存失败',
        source: 'fitness',
        error: error,
        stackTrace: stack,
      );
      failure = FitnessFailure.save;
      _changed();
      return false;
    }
  }

  Future<void> start(AppLocalizations l) async {
    if (busy || !loaded || session?.active == true) return;
    await _run(() async {
      if (!await _port.requestPermission()) {
        failure = FitnessFailure.permission;
        return;
      }
      preparePlan(l);
      _accept(
        await _port.command({
          'command': 'start',
          'steps': _plan.map((e) => e.toJson()).toList(),
          'labels': {
            'title': l.fitnessTitle,
            'rest': l.fitnessCueRest,
            'move': l.fitnessCueMove,
            'warmup': l.fitnessCueWarmup,
            'stretch': l.fitnessCueStretch,
            'finished': l.fitnessFinished,
            'paused': l.fitnessPaused,
            'complete': l.fitnessComplete,
            'pause': l.fitnessPause,
            'resume': l.fitnessResume,
            'stop': l.fitnessStop,
            'channel': l.fitnessNotificationChannel,
            'alerts': l.fitnessAlertChannel,
            'interrupted': l.fitnessInterrupted,
          },
        }),
      );
    });
  }

  Future<void> command(String command) async {
    if (busy || session == null) return;
    final expected = session!;
    await _run(() async {
      if (command == 'resume' && !await _port.requestPermission()) {
        failure = FitnessFailure.permission;
        return;
      }
      _accept(
        await _port.command({
          'command': command,
          'sessionId': expected.id,
          'index': expected.index,
        }),
      );
    });
  }

  Future<void> openNotificationSettings() =>
      _run(AppFitnessBridge.openNotificationSettings);

  Future<void> _run(Future<void> Function() action) async {
    _generation++;
    busy = true;
    failure = null;
    _changed();
    try {
      await action();
    } catch (error, stack) {
      _logger?.error(
        '运动操作失败',
        source: 'fitness',
        error: error,
        stackTrace: stack,
      );
      failure = switch (error) {
        MissingPluginException() => FitnessFailure.unavailable,
        PlatformException(code: 'NOTIFICATIONS_DISABLED') =>
          FitnessFailure.permission,
        _ => FitnessFailure.operation,
      };
    } finally {
      busy = false;
      _changed();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
