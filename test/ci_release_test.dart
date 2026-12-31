import 'package:flutter_test/flutter_test.dart';
import '../scripts/ci_release.dart' as ci;

void main() {
  const before = 'version: 1.2.3+4\ndependencies:\n  a: 1\n';
  const after = 'version: 1.2.4+5\ndependencies:\n  a: 1\n';
  const oldLabel = "const String appVersionLabel = 'v1.2.3+4';";
  const newLabel = "const String appVersionLabel = 'v1.2.4+5';";
  test('only version edits and optional changelog are eligible', () {
    expect(ci.eligibleFiles([ci.manifest, ci.display]), isTrue);
    expect(ci.eligibleFiles([ci.manifest, ci.display, ci.notes]), isTrue);
    expect(ci.eligibleFiles([ci.notes]), isFalse);
    expect(
      ci.eligibleFiles([ci.manifest, ci.display, 'pubspec.lock']),
      isFalse,
    );
    expect(
      ci.eligibleFiles([ci.manifest, ci.display, 'lib/main.dart']),
      isFalse,
    );
    expect(ci.onlyVersionChanges(before, after, oldLabel, newLabel), isTrue);
  });
  test('reject dependency, code and inconsistent version edits', () {
    for (final (yaml, dart) in [
      (after.replaceFirst('a: 1', 'a: 2'), newLabel),
      (after, '$newLabel\nvoid f(){}'),
      (after, oldLabel),
      (before, oldLabel),
      ('bad', newLabel),
    ]) {
      expect(ci.onlyVersionChanges(before, yaml, oldLabel, dart), isFalse);
    }
  });
  test('previous verification must include both actual jobs', () {
    const verify = {'name': 'Format, Analyze, Test', 'conclusion': 'success'};
    const smoke = {'name': 'Android cloud smoke', 'conclusion': 'success'};
    expect(ci.testedJobs([verify, smoke]), isTrue);
    expect(ci.testedJobs([verify]), isFalse);
    for (final status in ['skipped', 'failure', 'cancelled', null]) {
      expect(
        ci.testedJobs([
          verify,
          {...smoke, 'conclusion': status},
        ]),
        isFalse,
      );
    }
  });
  test('require same sha on main and respect newer failures', () {
    const success = {
      'event': 'push',
      'head_branch': 'main',
      'head_sha': 'abc',
      'conclusion': 'success',
    };
    expect(ci.matchingRun([success], 'other'), isNull);
    expect(
      ci.matchingRun([
        {...success, 'head_branch': 'dev'},
      ], 'abc'),
      isNull,
    );
    expect(
      ci.matchingRun([
        {...success, 'event': 'pull_request'},
      ], 'abc'),
      isNull,
    );
    expect(
      ci.matchingRun([
        {...success, 'conclusion': 'failure'},
        success,
      ], 'abc')?['conclusion'],
      'failure',
    );
    expect(
      ci.matchingRun([
        {...success, 'event': 'workflow_dispatch'},
      ], 'abc')?['conclusion'],
      'success',
    );
  });
}
