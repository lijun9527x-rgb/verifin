// Standalone Dart: runs before Flutter setup, without package resolution.
import 'dart:convert';
import 'dart:io';

const manifest = 'pubspec.yaml';
const display = 'lib/app/app_version.dart';
const notes = 'CHANGELOG.md';

String? versionOf(String pubspec) => RegExp(
  r'^version: (\d+\.\d+\.\d+\+\d+)$',
  multiLine: true,
).firstMatch(pubspec)?.group(1);

bool onlyVersionChanges(
  String oldYaml,
  String newYaml,
  String oldDart,
  String newDart,
) {
  final old = versionOf(oldYaml);
  final next = versionOf(newYaml);
  if (old == null || next == null || old == next) return false;
  final oldLabel = "const String appVersionLabel = 'v$old';";
  return oldDart.contains(oldLabel) &&
      oldYaml.replaceFirst(
            RegExp(r'^version: \d+\.\d+\.\d+\+\d+$', multiLine: true),
            'version: $next',
          ) ==
          newYaml &&
      oldDart.replaceFirst(
            oldLabel,
            "const String appVersionLabel = 'v$next';",
          ) ==
          newDart;
}

bool eligibleFiles(Iterable<String> paths) =>
    paths.contains(manifest) &&
    paths.contains(display) &&
    paths.every(const {manifest, display, notes}.contains);

bool testedJobs(List<dynamic> jobs) =>
    const ['Format, Analyze, Test', 'Android cloud smoke'].every(
      (name) => jobs.whereType<Map>().any(
        (j) => j['name'] == name && j['conclusion'] == 'success',
      ),
    );

Future<String> command(String program, List<String> args) async {
  final result = await Process.run(program, args);
  if (result.exitCode != 0) {
    throw StateError('$program failed with exit code ${result.exitCode}');
  }
  return result.stdout as String;
}

Future<bool> metadataOnly(String base) async {
  // Compare complete files, including dependency declarations and Dart code.
  final changes = await command('git', [
    'diff',
    '--no-renames',
    '--name-only',
    '-z',
    base,
    'HEAD',
  ]);
  if (!eligibleFiles(changes.split('\x00').where((s) => s.isNotEmpty))) {
    return false;
  }
  final modes = await command('git', ['diff', '--summary', base, 'HEAD']);
  if (modes.isNotEmpty) return false;
  Future<String> read(String rev, String path) =>
      command('git', ['show', '$rev:$path']);
  return onlyVersionChanges(
    await read(base, manifest),
    await read('HEAD', manifest),
    await read(base, display),
    await read('HEAD', display),
  );
}

Future<Map> api(String path) async {
  final repo = Platform.environment['GITHUB_REPOSITORY']!;
  return jsonDecode(await command('gh', ['api', 'repos/$repo/actions/$path']))
      as Map;
}

Map? matchingRun(List<dynamic> runs, String sha) => runs
    .whereType<Map>()
    .where(
      (r) =>
          r['head_sha'] == sha &&
          r['head_branch'] == 'main' &&
          (r['event'] == 'push' || r['event'] == 'workflow_dispatch'),
    )
    .firstOrNull;

Future<Map?> latest(String sha) async {
  final data = await api(
    'workflows/ci.yml/runs?branch=main&head_sha=$sha&per_page=20',
  );
  return matchingRun(data['workflow_runs'] as List, sha);
}

Future<bool> reusable(String base) async {
  if (!RegExp(r'^[0-9a-f]{40}$').hasMatch(base) || !await metadataOnly(base)) {
    return false;
  }
  final run = await latest(base);
  if (run == null || run['conclusion'] != 'success') return false;
  final details = await api("runs/${run['id']}/jobs");
  if (!testedJobs(details['jobs'] as List)) return false;
  stdout.writeln("Reusing verified main run ${run['id']} ($base)");
  return true;
}

Future<void> main(List<String> args) async {
  final env = Platform.environment;
  if (args.single == 'plan') {
    var reuse = false;
    try {
      reuse = await reusable(env['BEFORE_SHA'] ?? '');
    } catch (e) {
      stderr.writeln('Cannot verify previous CI, running full checks: $e');
    }
    File(
      env['GITHUB_OUTPUT']!,
    ).writeAsStringSync('reuse=$reuse\n', mode: FileMode.append);
    return;
  }
  if (args.single != 'wait') throw ArgumentError('Expected plan or wait');
  final sha = env['GITHUB_SHA']!;
  final version = versionOf(File(manifest).readAsStringSync());
  if (version == null ||
      'v${version.split('+').first}' != env['GITHUB_REF_NAME'] ||
      !File(display).readAsStringSync().contains(
        "const String appVersionLabel = 'v$version';",
      )) {
    throw StateError('Tag does not match pubspec.yaml');
  }
  // A tag can arrive before GitHub registers the branch workflow.
  for (var attempt = 0; attempt < 180; attempt++) {
    final run = await latest(sha);
    if (run != null) {
      stdout.writeln("${run['html_url']} ${run['status']}");
      if (run['conclusion'] == 'success') return;
      if (run['status'] == 'completed') {
        throw StateError("Main CI: ${run['conclusion']}");
      }
    } else if (attempt >= 12) {
      throw StateError('No main CI for $sha. Run CI on main before retrying.');
    }
    await Future<void>.delayed(const Duration(seconds: 15));
  }
  throw StateError('Main CI timed out');
}
