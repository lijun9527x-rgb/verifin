import 'dart:convert';
import 'package:verifin/pages/ai_asset_review.dart';
import 'package:verifin/app/ai/ai_query_tool.dart';
import 'package:verifin/l10n/app_localizations.dart';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:verifin/app/ai/ai_snapshot.dart';
import 'package:verifin/app/ai/ai_agent_message.dart';
import 'package:verifin/app/models.dart';
import 'package:verifin/app/veri_fin_controller.dart';
import 'package:verifin/data/app_database.dart';
import 'package:verifin/data/ledger_repository.dart';
import 'package:verifin/local_storage/local_storage.dart';
import 'support/test_harness.dart';

const asset = Account(
  id: 'wallet',
  bookId: 'default',
  name: '钱包',
  type: AccountType.debitCard,
  groupId: null,
  initialBalance: 80,
  iconCode: 'wallet',
  note: '',
  includeInAssets: true,
  hidden: false,
);
const change = AssetChange(
  accountId: 'wallet',
  name: '钱包',
  currency: 'CNY',
  amount: 56,
);

void main() {
  useTestDatabases();
  testWidgets('核对页默认不创建陌生资产，点击确认只返回提议', (tester) async {
    final c = await pumpApp(tester);
    c.addAccount(asset);
    await tester.pumpAndSettle();
    final ctx = tester.element(find.byType(Scaffold).first);
    final selection = Navigator.of(ctx).push<List<AssetChange>>(
      MaterialPageRoute(
        builder: (_) => AssetReviewPage(
          review: AssetReview(c),
          changes: const [
            change,
            AssetChange(name: '新资产', amount: 8, currency: 'CNY'),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('确认更新 · 1'), findsOneWidget);
    await tester.tap(find.text('确认更新 · 1'));
    await tester.pumpAndSettle();
    expect(await selection, [change]);
    expect(c.accountBalance(asset), 80);
    expect(c.assetSnapshots, isEmpty);
    final r = AssetReview(c);
    expect(await c.applyAssetReview(r, [change]), isTrue);
    final tool = const AccountsOverviewTool().run(
      AiToolContext(
        ledger: c.aiLedgerSnapshotForBook(r.book.id),
        now: r.month,
        l10n: AppLocalizations.of(ctx),
      ),
      {'snapshots': true},
    );
    expect(tool.summary, contains('56'));
    await tester.pumpAndSettle();
  });
  test('同月多次核对可恢复上一次快照，后续手工改余额禁止撤销', () async {
    final c = await makeController();
    c.addAccount(asset);
    expect(await c.applyAssetReview(AssetReview(c), [change]), isTrue);
    final reviewed = AssetReview(c);
    const second = AssetChange(
      accountId: 'wallet',
      name: '钱包',
      currency: 'CNY',
      amount: 0,
    );
    expect(await c.applyAssetReview(reviewed, [second]), isTrue);
    expect(c.assetSnapshots.single.reconciliations, hasLength(2));
    expect(await c.undoAssetReview(AssetReview(c)), isTrue);
    expect(c.assetSnapshots.single.holdings.single.balance, 56);
    expect(c.accountBalance(c.accounts.single), 56);
    expect(await c.applyAssetReview(AssetReview(c), [second]), isTrue);
    c.rebaseAccountBalance(c.accounts.single, 66);
    expect(await c.undoAssetReview(AssetReview(c)), isFalse);
    expect(c.accountBalance(c.accounts.single), 66);
  });
  test('图片以多模态消息发送，拒绝未知格式', () {
    final image = imageDataUrl(
      Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, 1, 2, 3, 4]),
    );
    final message = AiImageMessage('核对', [image, image]).toJson();
    expect(message['content'], hasLength(3));
    expect(image, startsWith('data:image/png;base64,'));
    expect(() => imageDataUrl(Uint8List(15)), throwsFormatException);
  });
  test('截图提议严格校验序号、币种、精度及冲突，不披露原余额', () async {
    final c = await makeController();
    c.addAccount(asset);
    final r = AssetReview(c);
    expect(assetImagePrompt(r), isNot(contains('wallet')));
    List<AssetChange> parse(List<Object> rows) =>
        parseAssetChanges(jsonEncode({'balances': rows}), r);
    final row = {'index': 0, 'currency': 'CNY', 'amount': 0};
    expect(parse([row]).single.amount, 0);
    expect(parse([row, row]), isEmpty);
    expect(
      parse([
        {...row, 'currency': 'USD'},
        {...row, 'index': 77},
        {...row, 'amount': 1.005},
      ]),
      isEmpty,
    );
    expect(
      parse([
        {...row, 'index': null, 'name': '新存款'},
      ]).single.accountId,
      isNull,
    );
  });
  test('SQLite 原子更新、重载、撤销，不产生交易，保留本月未涉及项目', () async {
    final db = await AppDatabase.open(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    addTearDown(db.close);
    final store = LocalKeyValueStore();
    Future<VeriFinController> load() =>
        createTestController(store, repository: SqliteLedgerRepository(db));
    final c = await load();
    c.addAccount(asset);
    c.addAccount(asset.copyWith(id: 'two', name: '存款'));
    final month = DateTime.now();
    final old = c.buildAssetSnapshot(month, balances: {'two': 120});
    expect(await c.saveAssetSnapshot(old), isTrue);
    final r = AssetReview(c);
    expect(await c.applyAssetReview(r, [change]), isTrue);
    expect(await c.applyAssetReview(r, [change]), isFalse);
    final next = await load();
    expect(next.entries, isEmpty);
    expect(next.accountBalance(next.accounts.first), 56);
    expect(next.assetSnapshotFor(month)!.holdings.map((h) => h.balance), [
      56,
      120,
    ]);
    expect(await next.undoAssetReview(AssetReview(next)), isTrue);
    final restored = await load();
    expect(restored.accountBalance(restored.accounts.first), 80);
    expect(restored.assetSnapshotFor(month)!.toJson(), old.toJson());
    await db.db.execute(
      "CREATE TRIGGER fail_month BEFORE INSERT ON asset_month_snapshots BEGIN SELECT RAISE(ABORT, 'test'); END",
    );
    expect(
      await restored.applyAssetReview(AssetReview(restored), [change]),
      isFalse,
    );
    expect(
      (await SqliteLedgerRepository(db).loadAccounts()).first.initialBalance,
      80,
    );
  });
  test('新增资产可撤销，旧提议和跨币种提议不得生效', () async {
    final c = await makeController();
    final stale = AssetReview(c);
    c.addAccount(asset);
    expect(await c.applyAssetReview(stale, [change]), isFalse);
    expect(
      await c.applyAssetReview(AssetReview(c), [
        const AssetChange(
          accountId: 'wallet',
          currency: 'USD',
          name: 'x',
          amount: 12,
          base: 80,
        ),
      ]),
      isFalse,
    );
    expect(
      await c.applyAssetReview(AssetReview(c), [
        const AssetChange(name: '基金', amount: 10, currency: 'CNY'),
      ]),
      isTrue,
    );
    expect(c.accounts, hasLength(2));
    expect(await c.undoAssetReview(AssetReview(c)), isTrue);
    expect(c.accounts, hasLength(1));
    expect(c.assetSnapshots, isEmpty);
  });
  testWidgets('独立 AI 入口可打开和返回', (tester) async {
    await pumpApp(tester);
    await tester.pumpAndSettle();
    await tester.tapAt(
      tester.getCenter(find.byKey(const ValueKey<String>('main_nav_item_2'))),
    );
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.history), findsWidgets);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('资产'), findsWidgets);
  });
}
