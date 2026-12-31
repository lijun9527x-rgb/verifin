import 'dart:io';

const app = 'top.talyra42.verifin';
const out = 'cloud-report';

Future<String> adb(List<String> args) async {
  final result = await Process.run('adb', ['-e', ...args]);
  if (result.exitCode != 0) {
    throw ProcessException(
      'adb',
      args,
      result.stderr.toString() + result.stdout.toString(),
      result.exitCode,
    );
  }
  return result.stdout as String;
}

Future<void> capture(String name) async {
  await adb(['shell', 'screencap', '-p', '/sdcard/screen.png']);
  await adb(['pull', '/sdcard/screen.png', '$out/$name.png']);
}

// 从系统无障碍树取实际坐标，避免依赖固定分辨率。
Future<void> screen(String name, List<String> labels, {bool tap = true}) async {
  final watch = Stopwatch()..start();
  while (watch.elapsed.inSeconds < 55) {
    await Future<void>.delayed(const Duration(seconds: 1));
    final dump = await adb([
      'shell',
      'uiautomator',
      'dump',
      '/sdcard/view.xml',
    ]);
    if (!dump.contains('dumped')) continue;
    final xml = await adb(['shell', 'cat', '/sdcard/view.xml']);
    File('$out/$name.xml').writeAsStringSync(xml);
    for (final node in xml.split('<node ').reversed) {
      if (!node.contains('package="$app"')) continue;
      final texts = RegExp(r'(?:text|content-desc)="([^"]*)"').allMatches(node);
      if (!texts.any(
        (m) =>
            labels.any((s) => m[1]!.startsWith(s) || m[1]!.endsWith('&#10;$s')),
      )) {
        continue;
      }
      final bounds = RegExp(
        r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',
      ).firstMatch(node);
      if (bounds == null) continue;
      String mid(int i) =>
          ((int.parse(bounds[i]!) + int.parse(bounds[i + 2]!)) ~/ 2).toString();
      await capture(name);
      stdout.writeln('PASS $name');
      File(
        '$out/steps.txt',
      ).writeAsStringSync('PASS $name\n', mode: FileMode.append);
      if (tap) await adb(['shell', 'input', 'tap', mid(1), mid(2)]);
      return;
    }
  }
  throw StateError('$name missing $labels');
}

Future<void> main() async {
  if (Platform.environment['GITHUB_ACTIONS'] != 'true') {
    throw StateError('Only run on an ephemeral GitHub Actions emulator');
  }
  Directory(out).createSync();
  try {
    await adb(['install', 'app-github-debug.apk']);
    await adb(['logcat', '-c']);
    Future<void> launch() async {
      stdout.write(
        await adb(['shell', 'am', 'start', '-W', '-n', '$app/.MainActivity']),
      );
    }

    await launch();
    await screen('01-consent', ['Agree and continue', '同意并继续']);
    await screen('02-onboarding', ['Skip', '跳过']);
    await screen('03-home', ['Assets', '资产']);
    await screen('04-assets', ['Monthly asset comparison', '月度资产对照']);
    await screen('05-monthly', ['Reconcile balances', '核对余额']);
    await screen('06-editor', ['Save', '保存']);
    const saved = ['Saved', '已保存'];
    await screen('07-saved', saved, tap: false);
    await adb(['shell', 'am', 'force-stop', app]);
    await launch();
    await screen('08-restart', ['Assets', '资产']);
    await screen('09-assets', ['Monthly asset comparison', '月度资产对照']);
    await screen('10-persisted', saved, tap: false);
    await adb(['shell', 'am', 'force-stop', app]);
    await launch();
    await screen('11-ai-entry', ['AI']);
    await screen('12-ai-chat', ['Configure AI', '去配置 AI']);
    await screen('13-ai-settings', ['AI settings', 'AI 设置'], tap: false);
  } catch (error) {
    stderr.writeln(error);
    exitCode = 1;
    await capture('failure');
  } finally {
    File(
      '$out/logcat.txt',
    ).writeAsStringSync(await adb(['logcat', '-d', '-t', '1500']));
  }
}
