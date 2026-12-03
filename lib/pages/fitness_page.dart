import 'dart:async';

import 'package:anchored_menu/anchored_menu.dart';
import 'package:flutter/material.dart';

import '../app/common_widgets.dart';
import '../app/fitness/fitness_controller.dart';
import '../app/fitness/fitness_plan.dart';
import '../app/veri_fin_scope.dart';
import '../l10n/app_localizations.dart';

class FitnessPage extends StatefulWidget {
  const FitnessPage({super.key, this.debugController});

  static const routeName = '/fitness';
  @visibleForTesting
  final FitnessController? debugController;

  @override
  State<FitnessPage> createState() => _FitnessPageState();
}

class _FitnessPageState extends State<FitnessPage> with WidgetsBindingObserver {
  FitnessController? _controller;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller =
        widget.debugController ?? VeriFinScope.of(context).fitness;
    controller.preparePlan(AppLocalizations.of(context));
    if (identical(controller, _controller)) return;
    _controller = controller;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(controller.refresh());
        _startPolling();
      }
    });
  }

  void _startPolling() {
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 1), (_) {
      final controller = _controller!;
      if (controller.session?.active == true) {
        unawaited(controller.refresh());
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_controller!.refresh());
      _startPolling();
    } else {
      _poll?.cancel();
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller!;
    final l = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final session = controller.session;
        final step = session?.current;
        final active = session?.active == true;
        return Scaffold(
          body: SafeArea(
            child: VeriPage(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 28),
                children: [
                  VeriHeader(
                    title: l.fitnessTitle,
                    subtitle: l.fitnessSubtitle,
                    showBack: true,
                    actions: [
                      IconButton(
                        tooltip: l.fitnessSettings,
                        onPressed: active || controller.busy
                            ? null
                            : () => Navigator.of(context).push<void>(
                                MaterialPageRoute<void>(
                                  builder: (_) => _FitnessSettingsPage(
                                    controller: controller,
                                  ),
                                ),
                              ),
                        icon: const Icon(Icons.tune),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (controller.failure != null) ...[
                    VeriCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(switch (controller.failure!) {
                            FitnessFailure.permission =>
                              l.fitnessPermissionRequired,
                            FitnessFailure.unavailable => l.fitnessUnavailable,
                            FitnessFailure.operation =>
                              l.fitnessOperationFailed,
                            FitnessFailure.save => l.saveFailed,
                          }),
                          TextButton(
                            onPressed: controller.busy
                                ? null
                                : () => controller.refresh(retry: true),
                            child: Text(l.fitnessRetry),
                          ),
                          if (controller.failure == FitnessFailure.permission)
                            TextButton(
                              onPressed: () =>
                                  controller.openNotificationSettings(),
                              child: Text(l.fitnessOpenNotifications),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (active && step != null) ...[
                    VeriCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            session!.paused
                                ? l.fitnessPaused
                                : switch (step.kind) {
                                    'warmup' => l.fitnessWarmup,
                                    'stretch' => l.fitnessStretch,
                                    'rest' => l.fitnessRest,
                                    'roundRest' => l.fitnessRoundRest,
                                    _ => l.fitnessRound(step.round),
                                  },
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            step.title,
                            style: Theme.of(context).textTheme.headlineSmall,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 14),
                          Text(
                            step.seconds > 0
                                ? fitnessCountdown(session.remainingMs)
                                : step.target,
                            key: const ValueKey('fitness_countdown'),
                            style: Theme.of(context).textTheme.displayLarge,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            step.seconds == 0
                                ? l.fitnessManualHint
                                : l.fitnessAutoHint,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 16),
                          LinearProgressIndicator(
                            value: session.index / session.steps.length,
                            semanticsLabel: l.fitnessProgress(
                              session.index,
                              session.steps.length,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            l.fitnessProgress(
                              session.index,
                              session.steps.length,
                            ),
                            textAlign: TextAlign.center,
                          ),
                          if (session.interrupted)
                            Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: Text(l.fitnessInterrupted),
                            ),
                          const SizedBox(height: 16),
                          if (!session.paused && step.seconds == 0) ...[
                            FilledButton.icon(
                              key: const ValueKey('fitness_complete'),
                              onPressed: controller.busy
                                  ? null
                                  : () => controller.command('complete'),
                              icon: const Icon(Icons.check),
                              label: Text(l.fitnessComplete),
                            ),
                            const SizedBox(height: 8),
                          ],
                          OutlinedButton.icon(
                            key: const ValueKey('fitness_pause'),
                            onPressed: controller.busy
                                ? null
                                : () => controller.command(
                                    session.paused ? 'resume' : 'pause',
                                  ),
                            icon: Icon(
                              session.paused ? Icons.play_arrow : Icons.pause,
                            ),
                            label: Text(
                              session.paused ? l.fitnessResume : l.fitnessPause,
                            ),
                          ),
                          Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            children: [
                              TextButton(
                                onPressed: controller.busy || session.paused
                                    ? null
                                    : () => controller.command('skip'),
                                child: Text(l.fitnessSkip),
                              ),
                              TextButton(
                                onPressed: controller.busy
                                    ? null
                                    : () => _stop(controller),
                                child: Text(l.fitnessStop),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (session.next case final next?)
                      VeriCard(
                        child: Text(
                          l.fitnessNext('${next.title} · ${next.target}'),
                        ),
                      ),
                    const SizedBox(height: 10),
                    VeriCard(
                      child: Material(
                        type: MaterialType.transparency,
                        child: ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          title: Text(l.fitnessInstructions),
                          children: [
                            Align(
                              alignment: Alignment.centerLeft,
                              child: Text(step.detail),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ] else ...[
                    VeriCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Icon(
                            session?.status == 'finished'
                                ? Icons.task_alt
                                : Icons.fitness_center,
                            size: 44,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            session?.status == 'finished'
                                ? l.fitnessFinished
                                : l.fitnessReady,
                            style: Theme.of(context).textTheme.headlineSmall,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            controller.settings.stage.label(l),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            l.fitnessPlanSummary(
                              controller.settings.rounds,
                              controller.settings.restSeconds,
                              controller.settings.roundRestSeconds,
                            ),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            key: const ValueKey('fitness_start'),
                            onPressed: !controller.loaded || controller.busy
                                ? null
                                : () => controller.start(l),
                            icon: const Icon(Icons.play_arrow),
                            label: Text(l.fitnessStart),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    VeriCard(child: Text(l.fitnessHowItWorks)),
                    const SizedBox(height: 10),
                    VeriCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SectionTitle(title: l.fitnessPlan),
                          for (final step in controller.previewSteps)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              title: Text(step.title),
                              subtitle: Text(step.target),
                            ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _stop(FitnessController controller) async {
    final l = AppLocalizations.of(context);
    final confirmed = await showConfirmDialog(
      context,
      title: l.fitnessStop,
      message: l.fitnessStopConfirm,
      destructive: true,
    );
    if (!mounted || !confirmed) return;
    await controller.command('stop');
  }
}

class _FitnessSettingsPage extends StatefulWidget {
  const _FitnessSettingsPage({required this.controller});
  final FitnessController controller;
  @override
  State<_FitnessSettingsPage> createState() => _FitnessSettingsPageState();
}

class _FitnessSettingsPageState extends State<_FitnessSettingsPage> {
  final _exitController = EditorExitController();
  late final FitnessSettings _initial;
  late FitnessStage _stage;
  late int _rounds;
  late int _rest;
  late int _roundRest;
  bool _saving = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _initial = widget.controller.settings;
    _stage = _initial.stage;
    _rounds = _initial.rounds;
    _rest = _initial.restSeconds;
    _roundRest = _initial.roundRestSeconds;
  }

  FitnessSettings get _draft => FitnessSettings(
    stage: _stage,
    rounds: _rounds,
    restSeconds: _rest,
    roundRestSeconds: _roundRest,
  );
  bool get _dirty => _draft.encode() != _initial.encode();

  Future<bool> _save() async {
    if (_saving) return false;
    setState(() => _saving = true);
    final saved = await widget.controller.saveSettings(_draft);
    if (!mounted) return saved;
    setState(() {
      _saving = false;
      _failed = !saved;
    });
    return saved;
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return UnsavedChangesGuard(
      isDirty: _dirty,
      onSave: _save,
      exitController: _exitController,
      child: Scaffold(
        body: SafeArea(
          child: VeriPage(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 28),
              children: [
                VeriHeader(
                  title: l.fitnessSettings,
                  showBack: true,
                  actions: [
                    SaveHeaderAction(
                      onPressed: !_dirty || _saving
                          ? null
                          : () async {
                              if (await _save() && mounted) {
                                _exitController.exit();
                              }
                            },
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                VeriCard(
                  child: Column(
                    children: [
                      _FitnessChoice<FitnessStage>(
                        title: l.fitnessStage,
                        values: FitnessStage.values,
                        selected: _stage,
                        label: (v) => v.label(l),
                        onSelected: (v) => setState(() => _stage = v),
                      ),
                      const Divider(height: 1),
                      _FitnessChoice<int>(
                        title: l.fitnessRounds,
                        values: const [2, 3],
                        selected: _rounds,
                        label: l.fitnessRoundCount,
                        onSelected: (v) => setState(() => _rounds = v),
                      ),
                      const Divider(height: 1),
                      _FitnessChoice<int>(
                        title: l.fitnessRest,
                        values: const [30, 40, 45],
                        selected: _rest,
                        label: l.fitnessSeconds,
                        onSelected: (v) => setState(() => _rest = v),
                      ),
                      const Divider(height: 1),
                      _FitnessChoice<int>(
                        title: l.fitnessRoundRest,
                        values: const [90, 120],
                        selected: _roundRest,
                        label: l.fitnessSeconds,
                        onSelected: (v) => setState(() => _roundRest = v),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Text(l.fitnessSettingsHint),
                if (_failed)
                  Text(
                    l.saveFailed,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FitnessChoice<T> extends StatelessWidget {
  const _FitnessChoice({
    required this.title,
    required this.values,
    required this.selected,
    required this.label,
    required this.onSelected,
  });
  final String title;
  final List<T> values;
  final T selected;
  final String Function(T) label;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) => AnchoredMenuChoice<T>(
    values: values,
    selected: selected,
    idOf: (v) => 'fitness_${values.indexOf(v)}',
    labelOf: label,
    onSelected: onSelected,
    semanticLabel: title,
    builder: (context, openMenu, menuOpen) => SettingsRow(
      icon: Icons.timer_outlined,
      title: title,
      trailing: label(selected),
      trailingIcon: Icons.chevron_right,
      onTap: openMenu,
    ),
  );
}
