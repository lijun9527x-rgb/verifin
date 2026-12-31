import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Locale, ImageByteFormat;

import 'package:flutter/material.dart' as ui;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:verifin/app/ai/ai_agent_engine.dart';
import 'package:verifin/app/ai/ai_agent_event.dart';
import 'package:verifin/app/ai/ai_agent_message.dart';
import 'package:verifin/app/ai/ai_completion_event.dart';
import 'package:verifin/app/ai/ai_draft_tool.dart';
import 'package:verifin/app/ai/ai_query_tool.dart';
import 'package:verifin/app/ai/ai_settings.dart';
import 'package:verifin/app/app_theme.dart';
import 'package:verifin/app/attachments/attachment_store.dart';
import 'package:verifin/app/ledger_math.dart';
import 'package:verifin/app/models.dart';
import 'package:verifin/app/veri_fin_controller.dart';
import 'package:verifin/app/veri_fin_scope.dart';
import 'package:verifin/data/app_database.dart';
import 'package:verifin/data/ledger_repository.dart';
import 'package:verifin/l10n/app_localizations.dart';
import 'package:verifin/local_storage/local_storage.dart';
import 'package:verifin/pages/ai_chat_page.dart';

import 'support/test_harness.dart';

void main() {
  useTestDatabases();
  setUpAll(sqfliteFfiInit);
  late AppDatabase db;
  late SqliteLedgerRepository repo;
  late VeriFinController c;
  late String bank, web;
  final l = lookupAppLocalizations(const Locale('zh'));
  Future<VeriFinController> load() =>
      VeriFinController.create(LocalKeyValueStore(), repository: repo);
  setUp(() async {
    db = await AppDatabase.open(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    repo = SqliteLedgerRepository(db);
    c = await load();
    await c.addAccountGroup('招商银行');
    await c.addAccountGroup('网商银行');
    bank = c.accountGroups.firstWhere((g) => g.name == '招商银行').id;
    web = c.accountGroups.firstWhere((g) => g.name == '网商银行').id;
    for (final (id, name, group, amount, kind) in [
      ('cash', '活期存款', bank, 4015.0, AssetClass.demandDeposit),
      ('fund', '基金', bank, 10000.0, AssetClass.equityFund),
      ('fixed', '定期存款', bank, 50000.0, AssetClass.fixedDeposit),
      ('web', '活期存款', web, 3000.0, AssetClass.demandDeposit),
    ]) {
      await c.addAccountDraft(
        Account(
          id: id,
          bookId: c.activeBook.id,
          name: name,
          type: AccountType.debitCard,
          groupId: group,
          initialBalance: amount,
          assetClass: kind,
          iconCode: 'wallet',
          note: '',
          includeInAssets: true,
          hidden: false,
        ),
      );
    }
  });
  tearDown(() async {
    await c.flushPendingWrites();
    await db.close();
  });
  Future<Map<String, Object?>> cmd(
    String name,
    Map<String, Object?> args, {
    String user = '招商银行 15 元吃饭，1000 元申购基金，200 元亏损',
  }) => c.aiDraftCommand(c.activeBook.id, name, {
    'version': c.balanceDraft?.version ?? '',
    ...args,
  }, userContext: user);
  Future<void> ok(
    String name,
    Map<String, Object?> args, {
    String user = '招商银行 15 元吃饭，1000 元申购基金，200 元亏损',
  }) async {
    final r = await cmd(name, args, user: user);
    expect(r['ok'], true, reason: jsonEncode(r));
  }

  Future<void> observe(
    String id,
    String name,
    double amount, {
    String platform = '招商银行',
    String source = 'user',
    bool total = false,
  }) async {
    if (c.balanceDraft?.hasReview != true) {
      await ok('reviewTask', {'action': 'start'});
    }
    await ok('observeAsset', {
      'id': id,
      'name': name,
      'amount': amount,
      'platform': platform,
      'platformSource': source,
      'total': total,
    });
  }

  Future<void> match(String id, String account, {String? platform}) =>
      ok('matchAsset', {
        'action': 'match',
        'observationId': id,
        'accountId': account,
        'platform': ?platform,
      });
  Future<void> operation(
    String id,
    String account,
    String type,
    double amount, {
    String? to,
    bool investment = false,
    String? category,
  }) => ok('reviewOperation', {
    'action': 'upsert',
    'id': id,
    'accountId': account,
    'type': type,
    'amount': amount,
    'toAccountId': ?to,
    'investment': investment,
    'categoryId': ?category,
    'explanation': investment ? '用户确认亏损' : '用户确认补记',
    'userEvidence': investment
        ? '200 元亏损'
        : type == 'transfer'
        ? '1000 元申购基金'
        : '15 元吃饭',
  });
  Future<bool> commit() => c.commitLines(
    AssetReview(c),
    c.balanceDraft!,
    note: '资产核对补记',
    other: '其他',
    investment: '投资损益',
  );

  test('C07: 新平台与首次纳入资产仅在确认事务中创建，撤销后暂停重核', () async {
    await ok('reviewTask', {'action': 'start'});
    await ok('newReviewPlatform', {'name': '交通银行'}, user: '这笔原本就有的定期属于交通银行');
    final group = c.balanceDraft!.groups.single;
    await ok('observeAsset', {
      'id': 'new',
      'name': '定期',
      'amount': 5000,
      'platform': '交通银行',
      'platformSource': 'user',
      'kind': 'fixedDeposit',
    }, user: '交通银行原有定期5000');
    await ok('newReviewAsset', {
      'observationId': 'new',
      'groupId': group.id,
      'opening': true,
      'explanation': '原本持有首次纳入',
    });
    expect(c.accountGroups.any((g) => g.id == group.id), false);
    final initial = c.balanceDraft!.lines.single;
    c = await load();
    expect(c.balanceDraft!.groups.single.id, group.id);
    expect(await commit(), true);
    expect(await repo.loadEntries(), isEmpty);
    expect(c.accountGroups.any((g) => g.id == group.id), true);
    expect(
      c.accounts.singleWhere((a) => a.id == initial.id).initialBalance,
      5000,
    );
    expect(await c.undoAssetReview(AssetReview(c)), true);
    expect(c.accountGroups.any((g) => g.id == group.id), false);
    expect(c.balanceDraft!.status, 'revoked');
    expect(c.balanceDraft!.ready, isEmpty);
  });

  test('C04 C07: 新转入资产起始金额为0，与转出端整组提交', () async {
    await observe('cash-ob', '活期存款', 3015);
    await match('cash-ob', 'cash');
    await observe('new-ob', '新基金', 1000);
    await ok('newReviewAsset', {
      'observationId': 'new-ob',
      'groupId': bank,
      'opening': false,
      'explanation': '从活期转入',
    });
    final newId = c.balanceDraft!.lines
        .singleWhere((x) => x.newName != null)
        .id;
    await operation('buy-new', 'cash', 'transfer', 1000, to: newId);
    expect(c.balanceDraft!.ready.length, 2);
    expect(await commit(), true);
    expect(c.accounts.singleWhere((a) => a.id == newId).initialBalance, 0);
    expect(
      c.accountBalance(c.accounts.singleWhere((a) => a.id == newId)),
      1000,
    );
    expect(c.entries.single.type, EntryType.transfer);
  });

  test('D05 D10: 切换账本隔离任务，备份恢复使未完成任务失效', () async {
    await observe('o', '活期存款', 3000);
    final book = c.activeBook.id;
    final task = c.balanceDraft!.taskId;
    c.addLedgerBook('另一个账本');
    await c.flushPendingWrites();
    final other = c.ledgerBooks.firstWhere((b) => b.id != book).id;
    c.switchLedgerBook(other);
    expect(c.balanceDraft, isNull);
    expect(c.draftBook, book);
    expect(
      (await c.aiDraftCommand(other, 'reviewTask', {
        'version': '',
        'action': 'start',
      }))['error'],
      isNotNull,
    );
    c.switchLedgerBook(book);
    expect(c.balanceDraft!.taskId, task);
    final backup = c.exportDataJson();
    expect(backup.contains('observationId'), false);
    await c.importDataJson(backup);
    expect(c.balanceDraft, isNull);
  });

  test('D17: 批量命令共用参数校验和版本，不能调用正式确认', () async {
    final tools = buildAiDraftTools(
      read: () => c.aiDraftState(c.activeBook.id),
      edit: (n, a) =>
          c.aiDraftCommand(c.activeBook.id, n, a, userContext: '招商银行'),
      requestImages: () {},
    );
    final batch = tools.singleWhere((t) => t.name == 'reviewBatch');
    final ctx = AiToolContext(
      ledger: c.aiLedgerSnapshotForBook(c.activeBook.id),
      now: DateTime.now(),
      l10n: l,
    );
    final result = await batch.run(ctx, {
      'version': '',
      'itemsJson': jsonEncode([
        {
          'command': 'reviewTask',
          'args': {'action': 'start'},
        },
        {
          'command': 'observeAsset',
          'args': {
            'id': 'o',
            'name': '活期存款',
            'amount': 3000,
            'platform': '招商银行',
            'platformSource': 'user',
            'kind': 'demandDeposit',
          },
        },
        {
          'command': 'matchAsset',
          'args': {
            'action': 'match',
            'observationId': 'o',
            'accountId': 'cash',
          },
        },
      ]),
    });
    expect(result.succeeded, true);
    expect(c.balanceDraft!.lines.single.id, 'cash');
    final denied = await batch.run(ctx, {
      'version': c.balanceDraft!.version,
      'itemsJson': '[{"command":"commitLines","args":{}}]',
    });
    expect(denied.succeeded, false);
    expect(await repo.loadEntries(), isEmpty);
  });

  test('D12: 原图使用文件存储，重启和回收保留引用，取消后删除', () async {
    final dir = await Directory.systemTemp.createTemp('verifin-review-');
    addTearDown(() => dir.delete(recursive: true));
    final storage = FileAttachmentStore(root: dir);
    c = await VeriFinController.create(
      LocalKeyValueStore(),
      repository: repo,
      attachmentStore: storage,
    );
    final ids = await c.stageAiReviewImages([List<int>.filled(20, 1)]);
    await c.maintainAttachmentFiles();
    expect(await storage.exists(ids.single), true);
    expect(
      (await c.aiDraftCommand(c.activeBook.id, 'reviewTask', {
        'version': '',
        'action': 'start',
      }, imageIds: ids))['ok'],
      true,
    );
    await c.releaseAiReviewImages(ids);
    c = await VeriFinController.create(
      LocalKeyValueStore(),
      repository: repo,
      attachmentStore: storage,
    );
    await c.maintainAttachmentFiles();
    expect(await storage.exists(ids.single), true);
    expect(c.balanceDraft!.images, ids);
    await ok('reviewTask', {'action': 'cancel'});
    expect(await storage.exists(ids.single), false);
    expect(c.balanceDraft, isNull);
  });

  test('D01 D04: 旧截图暂缓，独立的当天项目仍可部分确认', () async {
    await observe('cash-ob', '活期存款', 4000);
    await match('cash-ob', 'cash');
    await observe('fund-ob', '基金', 9800);
    await match('fund-ob', 'fund');
    final d = c.balanceDraft!;
    final today = DateTime.now();
    final oldDay = reviewDay(DateTime(today.year, today.month, today.day - 1));
    await c.saveLines(AssetReview(c), d, [
      for (final x in d.lines)
        if (x.id == 'cash')
          x.choose(Difference.expense)
        else
          BalanceLine(
            x.id,
            x.label,
            x.before,
            x.target,
            oldDay,
            reason: Difference.investment,
          ),
    ]);
    expect(await commit(), true);
    expect(c.balanceDraft!.lines.single.id, 'fund');
    expect((await repo.loadEntries()).single.accountId, 'cash');
  });

  test('差额操作必须保留真实用户依据，剩余损益由本地计算', () async {
    await observe('cash-ob', '活期存款', 3000);
    await match('cash-ob', 'cash');
    await observe('fund-ob', '基金', 10800);
    await match('fund-ob', 'fund');
    expect(
      (await cmd('reviewOperation', {
        'action': 'upsert',
        'accountId': 'cash',
        'type': 'expense',
        'amount': 1015,
        'explanation': '模型推测余额减少就是支出',
        'userEvidence': '截图余额减少1015',
      }))['error'],
      isNotNull,
    );
    await operation('buy', 'cash', 'transfer', 1000, to: 'fund');
    await operation('forgot', 'cash', 'expense', 15);
    await ok('reviewOperation', {
      'action': 'upsert',
      'id': 'loss',
      'accountId': 'fund',
      'type': 'expense',
      'useRemainder': true,
      'investment': true,
      'explanation': '用户确认剩余差额是亏损',
      'userEvidence': '基金剩余是亏损',
    }, user: '基金剩余是亏损');
    expect(
      c.balanceDraft!.operations.singleWhere((op) => op.id == 'loss').amount,
      200,
    );
    expect(c.balanceDraft!.ready.length, 2);
    final tool = buildAiQueryTools().singleWhere(
      (t) => t.name == 'assetHistory',
    );
    expect(await commit(), true);
    final result = tool.run(
      AiToolContext(
        ledger: c.aiLedgerSnapshotForBook(c.activeBook.id),
        now: DateTime.now(),
        l10n: l,
      ),
      {'accountId': 'fund'},
    );
    final data = jsonDecode(result.summary) as Map;
    expect((data['entries'] as List).length, 2);
    expect((data['snapshots'] as List).length, 1);
    expect(
      tool.run(
        AiToolContext(
          ledger: c.aiLedgerSnapshotForBook(c.activeBook.id),
          now: DateTime.now(),
          l10n: l,
        ),
        {'accountId': 'unknown'},
      ).succeeded,
      false,
    );
  });

  test('C01: 漏记工资3000仅生成收入，不修改已有资产初始余额', () async {
    await observe('salary-ob', '活期存款', 7015);
    await match('salary-ob', 'cash');
    final category = c.categories.firstWhere(
      (cat) => cat.type == EntryType.income && cat.label == '工资',
    );
    await ok('reviewOperation', {
      'action': 'upsert',
      'id': 'salary',
      'accountId': 'cash',
      'type': 'income',
      'amount': 3000,
      'categoryId': category.id,
      'explanation': '漏记工资',
      'userEvidence': '工资3000漏记了',
    }, user: '工资3000漏记了');
    expect(await commit(), true);
    expect(c.entries.single.type, EntryType.income);
    expect(c.entries.single.amount, 3000);
    final account = c.accounts.singleWhere((a) => a.id == 'cash');
    expect(account.initialBalance, 4015);
    expect(c.accountBalance(account), 7015);
  });

  test('普通付款遵从统一支出账户，资产核对补记保持对应账户', () async {
    c.setDefaultAccountId('web');
    await ok('transactionDraft', {
      'action': 'upsert',
      'id': 'payment-default',
      'accountId': 'cash',
      'type': 'expense',
      'amount': 32,
      'currency': 'CNY',
      'explanation': '午餐付款',
      'userEvidence': '帮我记一下',
    }, user: '帮我记一下');
    final d = c.balanceDraft!;
    expect(d.payments.single.accountId, 'web');
    expect(
      await c.confirmAiPayment(
        d.version,
        'payment-default',
        note: '午餐',
        other: '其他',
        investment: '投资',
      ),
      true,
    );
    expect(c.entries.single.accountId, 'web');
    expect(
      c.accountBalance(c.accounts.singleWhere((a) => a.id == 'cash')),
      4015,
    );
  });

  test('外币付款保留原币，复用普通记账写入，保存后中断恢复不重复入账', () async {
    await c.addAccountDraft(
      c.accounts.first.copyWith(
        id: 'usd',
        name: '美元活期',
        currencyCode: 'USD',
        initialBalance: 100,
      ),
    );
    final category = c.categories.firstWhere(
      (cat) => cat.type == EntryType.expense && cat.label == '餐饮',
    );
    await ok('transactionDraft', {
      'action': 'upsert',
      'id': 'foreign-payment',
      'accountId': 'usd',
      'type': 'expense',
      'amount': 32,
      'currency': 'USD',
      'categoryId': category.id,
      'note': '午餐',
      'explanation': '付款凭证',
      'userEvidence': '记32美元午餐',
    }, user: '记32美元午餐');
    final op = c.balanceDraft!.payments.single;
    expect(op.currencyCode, 'USD');
    expect(op.entryId, isNotEmpty);
    expect(
      await c.confirmAiPayment(
        c.balanceDraft!.version,
        op.id,
        note: '',
        other: '其他',
        investment: '投资',
      ),
      false,
    );
    final entry = LedgerEntry(
      id: op.entryId,
      bookId: c.activeBook.id,
      type: EntryType.expense,
      amount: 32,
      currencyCode: 'USD',
      accountAmount: 32,
      baseAmount: 224,
      conversionSource: ConversionSource.manual,
      categoryId: category.id,
      accountId: 'usd',
      note: '午餐',
      occurredAt: DateTime.now(),
    );
    expect(
      (await c.saveEntryAggregateDraftResult(
        entry: entry,
        isNew: true,
      )).isSuccess,
      true,
    );
    // Simulate termination after the ordinary editor committed and before UI cleanup.
    c = await load();
    expect(c.balanceDraft, isNull);
    expect((await repo.loadEntries()).single.currencyCode, 'USD');
    expect(
      (await c.saveEntryAggregateDraftResult(
        entry: entry,
        isNew: true,
      )).isSuccess,
      false,
    );
    expect((await repo.loadEntries()).length, 1);
  });

  for (final platform in ['中国工商银行', '中国建设银行', '星湖合作社']) {
    test('通用平台匹配：$platform 与相似资产隔离', () async {
      await c.addAccountGroup(platform);
      final group = c.accountGroups.singleWhere((g) => g.name == platform);
      await c.addAccountDraft(
        c.accounts.first.copyWith(
          id: 'generic',
          name: '随用资金',
          groupId: group.id,
          initialBalance: 3700,
        ),
      );
      await ok('reviewTask', {'action': 'start'});
      await ok('observeAsset', {
        'id': 'generic-ob',
        'name': '活期存款',
        'amount': 3000,
        'kind': 'demandDeposit',
        'platform': platform,
        'platformSource': 'user',
      }, user: '这张图属于$platform');
      await ok('matchAsset', {
        'action': 'match',
        'observationId': 'generic-ob',
        'accountId': 'generic',
      });
      expect(c.balanceDraft!.lines.single.id, 'generic');
      expect(
        (await cmd('matchAsset', {
          'action': 'match',
          'observationId': 'generic-ob',
          'accountId': 'web',
        }))['error'],
        isNotNull,
      );
      expect(await repo.loadEntries(), isEmpty);
    });
  }

  testWidgets('同一聊天列表展示可确认组合操作，窄屏无溢出', (tester) async {
    await tester.runAsync(() async {
      await observe('cash-ob', '活期存款', 3000);
      await match('cash-ob', 'cash');
      await observe('fund-ob', '基金', 10800);
      await match('fund-ob', 'fund');
      await operation('buy', 'cash', 'transfer', 1000, to: 'fund');
      await operation('forgot', 'cash', 'expense', 15);
      await operation('loss', 'fund', 'expense', 200, investment: true);
      c.setAiSettings(
        const AiSettings(
          baseUrl: 'https://example.invalid/v1',
          model: 'synthetic',
          apiKey: 'fixture-value',
        ),
      );
      final iconFont = Platform.environment['VERIFIN_TEST_ICON_FONT'];
      if (iconFont != null) {
        final icons = FontLoader('MaterialIcons')
          ..addFont(
            File(iconFont).readAsBytes().then((b) => ByteData.sublistView(b)),
          );
        await icons.load();
      }
      final font = Platform.environment['VERIFIN_TEST_FONT'];
      if (font != null) {
        final loader = FontLoader('Roboto')
          ..addFont(
            File(font).readAsBytes().then((b) => ByteData.sublistView(b)),
          );
        await loader.load();
      }
    });
    await tester.binding.setSurfaceSize(const ui.Size(393, 852));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const key = ui.Key('review-capture');
    await tester.pumpWidget(
      ui.RepaintBoundary(
        key: key,
        child: VeriFinScope(
          controller: c,
          child: ui.MaterialApp(
            debugShowCheckedModeBanner: false,
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: buildVeriFinTheme(ui.Brightness.light),
            home: const AiChatPage(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('确认更新'),
      250,
      scrollable: find.byType(ui.Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(c.entries, isEmpty);
    final output = Platform.environment['VERIFIN_TEST_SCREENSHOT'];
    if (output != null) {
      await tester.runAsync(() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(key),
        );
        final image = await boundary.toImage(pixelRatio: 2);
        final bytes = await image.toByteData(format: ImageByteFormat.png);
        await File(output).writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }
  });

  test('B01-B03 B07 B09: 无归属不能跨银行匹配，问答后恢复并可纠正归属', () async {
    await observe('o', '活期存款', 3000, platform: '', source: 'unknown');
    expect(
      (await cmd('matchAsset', {
        'action': 'match',
        'observationId': 'o',
        'accountId': 'web',
      }))['error'],
      isNotNull,
    );
    expect(c.balanceDraft!.lines, isEmpty);
    expect(c.entries, isEmpty);
    c = await load();
    await match('o', 'cash', platform: '招商银行');
    expect(c.balanceDraft!.lines.single.id, 'cash');
    expect(
      (await cmd('matchAsset', {
        'action': 'match',
        'observationId': 'o',
        'accountId': 'web',
      }))['error'],
      isNotNull,
    );
    final r = await cmd('matchAsset', {
      'action': 'match',
      'observationId': 'o',
      'accountId': 'web',
      'platform': '网商银行',
    }, user: '刚才归属说错了，是网商银行');
    expect(r['ok'], true);
    expect(c.balanceDraft!.lines.single.id, 'web');
    expect(c.accounts.firstWhere((a) => a.id == 'cash').initialBalance, 4015);
  });
  test('B04-B06 B08: 跨图重复、总额、金额冲突与同一观察修正', () async {
    await observe('o', '活期存款', 3000);
    await match('o', 'cash');
    await observe('repeat', '活期存款', 3000);
    expect(c.balanceDraft!.observations.length, 1);
    await observe('conflict', '活期存款', 3100);
    expect(c.balanceDraft!.observations.single.alternatives, [3100]);
    expect(c.balanceDraft!.ready, isEmpty);
    await ok('observeAsset', {
      'id': 'o',
      'name': '活期存款',
      'amount': 3000,
      'platform': '招商银行',
      'platformSource': 'user',
      'resolveConflict': true,
      'amountEvidence': '正确金额3000',
    }, user: '招商银行 正确金额3000');
    expect(c.balanceDraft!.observations.single.alternatives, isEmpty);
    await observe('total', '总资产', 53000, total: true);
    expect(
      (await cmd('matchAsset', {
        'action': 'match',
        'observationId': 'total',
        'accountId': 'fixed',
      }))['error'],
      isNotNull,
    );
    expect(c.balanceDraft!.lines.length, 1);
  });
  test('C02-C05 C08 C09: 转账加漏记加亏损，原操作改分类，确认只写三笔', () async {
    c.setDefaultAccountId('web');
    await observe('cash-ob', '活期存款', 3000);
    await match('cash-ob', 'cash');
    await observe('fund-ob', '基金', 10800);
    await match('fund-ob', 'fund');
    await operation('buy', 'cash', 'transfer', 1000, to: 'fund');
    expect(c.balanceDraft!.ready, isEmpty);
    await operation('forgot', 'cash', 'expense', 15);
    expect(c.balanceDraft!.ready, isEmpty);
    await operation('loss', 'fund', 'expense', 200, investment: true);
    expect(c.balanceDraft!.ready.length, 2);
    final category = c.categories.firstWhere(
      (x) => x.type == EntryType.expense && x.key == 'dining',
    );
    await operation('forgot', 'cash', 'expense', 15, category: category.id);
    expect(c.balanceDraft!.operations.length, 3);
    expect(c.entries, isEmpty);
    c = await load();
    final initial = c.accounts.map((a) => a.initialBalance).toList();
    expect(await commit(), true);
    expect((await repo.loadEntries()).length, 3);
    expect(
      c.accountBalance(c.accounts.firstWhere((a) => a.id == 'cash')),
      3000,
    );
    expect(
      c.accountBalance(c.accounts.firstWhere((a) => a.id == 'fund')),
      10800,
    );
    expect(c.investmentTotal(DateTime.now()), -200);
    expect(budgetExpenseTotal(await repo.loadEntries()), 15);
    expect(c.accounts.map((a) => a.initialBalance), initial);
    expect(
      c.entries.singleWhere((e) => e.type == EntryType.expense).categoryId,
      category.id,
    );
    expect(
      c.assetSnapshots.single.holdings
          .firstWhere((h) => h.accountId == 'fixed')
          .balance,
      50000,
    );
    expect(c.balanceDraft, isNull);
  });
  test('C06 D06: 已存在流水拦截，旧确认版本失效', () async {
    await observe('o', '活期存款', 4000);
    await match('o', 'cash');
    await operation('expense', 'cash', 'expense', 15);
    final displayed = c.balanceDraft!;
    await operation('expense', 'cash', 'expense', 15);
    expect(
      await c.commitLines(
        AssetReview(c),
        displayed,
        note: '补记',
        other: '其他',
        investment: '投资',
      ),
      false,
    );
    expect(await commit(), true);
    expect(
      (await cmd('transactionDraft', {
        'action': 'upsert',
        'accountId': 'cash',
        'type': 'expense',
        'amount': 15,
        'explanation': '重复截图',
      }))['error'],
      isNotNull,
    );
    expect((await repo.loadEntries()).length, 1);
  });
  test('A03 D16: 付款生成独立交易草稿，聊天无提交工具，按钮写入一次', () async {
    final tools = buildAiDraftTools(
      read: () => c.aiDraftState(c.activeBook.id),
      edit: (n, a) => c.aiDraftCommand(c.activeBook.id, n, a),
      requestImages: () {},
    );
    expect(
      tools.any(
        (t) =>
            t.name.toLowerCase().contains('commit') ||
            t.name.toLowerCase().contains('confirm'),
      ),
      false,
    );
    await ok('transactionDraft', {
      'action': 'upsert',
      'id': 'pay',
      'accountId': 'cash',
      'type': 'expense',
      'amount': 32,
      'explanation': '付款截图',
      'userEvidence': '15 元吃饭',
      'note': '午餐',
    });
    expect(c.balanceDraft!.hasReview, false);
    expect(c.entries, isEmpty);
    c = await load();
    final version = c.balanceDraft!.version;
    expect(
      await c.confirmAiPayment(
        version,
        'pay',
        note: '补记',
        other: '其他',
        investment: '投资',
      ),
      true,
    );
    expect(
      await c.confirmAiPayment(
        version,
        'pay',
        note: '补记',
        other: '其他',
        investment: '投资',
      ),
      false,
    );
    expect(c.entries.single.note, '午餐');
  });
  test('D07: 组合操作写入失败时所有表及草稿回滚，可重试', () async {
    await observe('o', '活期存款', 4000);
    await match('o', 'cash');
    await operation('expense', 'cash', 'expense', 15);
    final version = c.balanceDraft!.version;
    await db.db.execute(
      "CREATE TRIGGER fail_review BEFORE INSERT ON asset_month_snapshots BEGIN SELECT RAISE(ABORT,'test'); END",
    );
    expect(await commit(), false);
    expect(await repo.loadEntries(), isEmpty);
    expect(await repo.loadAssetSnapshots(), isEmpty);
    expect(c.balanceDraft!.version, version);
    await db.db.execute('DROP TRIGGER fail_review');
    expect(await commit(), true);
  });
  test('A06 D03: 暂停禁止操作但保留状态，恢复不依赖旧聊天', () async {
    await observe('o', '活期存款', 3000);
    await match('o', 'cash');
    await ok('reviewTask', {
      'action': 'pause',
      'question': '差额原因？',
      'facts': '招商银行截图',
    });
    c = await load();
    expect(c.balanceDraft!.question, '差额原因？');
    expect(c.balanceDraft!.ready, isEmpty);
    await ok('reviewTask', {'action': 'resume'});
    expect(c.balanceDraft!.observations.single.id, 'o');
  });
  test('D04: 旧截图不自动转为当天，确认有效后刷新并保留原因', () async {
    final yesterday = DateTime.now();
    final r = AssetReview(c);
    await c.addObservations(r, null, [
      AssetChange(
        accountId: 'cash',
        name: r.label(c.accounts.firstWhere((a) => a.id == 'cash')),
        currency: 'CNY',
        amount: 4000,
      ),
    ]);
    final d = c.balanceDraft!;
    await c.saveLines(r, d, [
      BalanceLine(
        'cash',
        d.lines.single.label,
        4015,
        4000,
        DateTime(
          yesterday.year,
          yesterday.month,
          yesterday.day - 1,
        ).toIso8601String(),
        reason: Difference.expense,
      ),
    ]);
    expect(await commit(), false);
    expect(
      (await cmd('refreshReview', {
        'amountsStillValid': true,
        'evidence': '仍有效',
      }, user: '继续'))['error'],
      isNotNull,
    );
    await ok('refreshReview', {
      'amountsStillValid': true,
      'evidence': '金额仍有效',
    }, user: '金额仍有效');
    expect(await commit(), true);
  });
  test('D13: 20项中17项一起确认，3项待答留存', () async {
    final r = AssetReview(c);
    for (var i = 0; i < 16; i++) {
      await c.addAccountDraft(
        r.accounts.first.copyWith(
          id: 'more$i',
          name: '存款$i',
          initialBalance: 100,
        ),
      );
    }
    final review = AssetReview(c);
    await c.addObservations(review, null, [
      for (final a in review.accounts)
        AssetChange(
          accountId: a.id,
          name: review.label(a),
          currency: 'CNY',
          amount: c.accountBalance(a) - 1,
        ),
    ]);
    final d = c.balanceDraft!;
    await c.saveLines(review, d, [
      for (final (i, x) in d.lines.indexed)
        i < 17 ? x.choose(Difference.expense) : x,
    ]);
    expect(await commit(), true);
    expect(c.balanceDraft!.lines.length, 3);
    expect((await repo.loadEntries()).length, 17);
  });

  for (final mode in [AiToolCallMode.native, AiToolCallMode.prompt]) {
    test('A08 D17 D18: ${mode.name} 图文同轮，异步工具保存后继续，后续仍带原图', () async {
      var calls = 0;
      var persisted = false;
      final tools = buildAiDraftTools(
        read: () => c.aiDraftState(c.activeBook.id),
        edit: (n, a) async {
          await Future<void>.delayed(const Duration(milliseconds: 5));
          final result = await c.aiDraftCommand(c.activeBook.id, n, a);
          persisted = result['ok'] == true;
          return result;
        },
        requestImages: () {},
      );
      final url =
          'data:image/png;base64,${base64Encode(List.filled(300000, 0))}';
      final events = await AiAgentEngine(tools: buildAiQueryTools())
          .run(
            mode: mode,
            context: AiToolContext(
              ledger: c.aiLedgerSnapshotForBook(c.activeBook.id),
              now: DateTime.now(),
              l10n: l,
            ),
            priorMessages: [const AiTextMessage.user('下一张是招商银行')],
            userInput: '帮我核对这张图',
            imageUrls: [url],
            additionalTools: tools,
            streamTransport: (messages, definitions) async* {
              expect(
                messages.whereType<AiImageMessage>().single.text,
                '帮我核对这张图',
              );
              expect(messages.whereType<AiImageMessage>().single.urls, [url]);
              expect(
                messages.whereType<AiTextMessage>().any(
                  (m) => m.content.contains('下一张是招商银行'),
                ),
                true,
              );
              if (calls++ == 0) {
                if (mode == AiToolCallMode.prompt) {
                  yield const AiContentDelta(
                    'VERIFIN_TOOL\n{"tool":"reviewTask","args":{"version":"","action":"start"}}',
                  );
                } else {
                  yield const AiToolCallDelta(
                    index: 0,
                    id: 't',
                    name: 'reviewTask',
                    arguments: '{"version":"","action":"start"}',
                  );
                }
                yield AiCompletionFinished(
                  mode == AiToolCallMode.prompt
                      ? AiFinishReason.stop
                      : AiFinishReason.toolCalls,
                );
              } else {
                expect(persisted, true);
                yield AiContentDelta(
                  mode == AiToolCallMode.prompt
                      ? 'VERIFIN_ANSWER\n请说明截图归属'
                      : '请说明截图归属',
                );
                yield const AiCompletionFinished(AiFinishReason.stop);
              }
              yield const AiStreamDone();
            },
          )
          .toList();
      expect(events.whereType<AiAgentFailed>(), isEmpty);
      expect(calls, 2);
      expect(c.balanceDraft!.hasReview, true);
      expect(c.entries, isEmpty);
    });
  }
}
