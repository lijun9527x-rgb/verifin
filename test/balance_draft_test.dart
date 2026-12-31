import 'package:flutter_test/flutter_test.dart';
import 'package:verifin/app/veri_fin_scope.dart';
import 'package:verifin/pages/ai_chat_page.dart';
import 'package:flutter/material.dart' show Size;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:verifin/app/ledger_math.dart';
import 'package:verifin/app/models.dart';
import 'package:verifin/app/veri_fin_controller.dart';
import 'package:verifin/data/app_database.dart';
import 'package:verifin/data/ledger_repository.dart';
import 'package:verifin/local_storage/local_storage.dart';
import 'package:verifin/pages/balance_panel.dart';
import 'support/test_harness.dart';

void main() {
  useTestDatabases();
  setUpAll(sqfliteFfiInit);
  late AppDatabase db;
  late SqliteLedgerRepository repo;
  late VeriFinController c;
  Future<VeriFinController> load() =>
      VeriFinController.create(LocalKeyValueStore(), repository: repo);
  setUp(() async {
    db = await AppDatabase.open(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    repo = SqliteLedgerRepository(db);
    c = await load();
    for (final id in ['a', 'b', 'c']) {
      await c.addAccountDraft(
        Account(
          id: id,
          bookId: c.activeBook.id,
          name: id,
          type: AccountType.debitCard,
          groupId: null,
          initialBalance: 1000,
          iconCode: 'wallet',
          note: '',
          includeInAssets: true,
          hidden: false,
          currencyCode: 'CNY',
        ),
      );
    }
  });
  tearDown(() async {
    await c.flushPendingWrites();
    await db.close();
  });
  Future<void> begin() async {
    final r = AssetReview(c);
    expect(
      await c.addObservations(r, null, [
        for (final a in r.accounts)
          AssetChange(
            accountId: a.id,
            name: r.label(a),
            currency: 'CNY',
            amount: a.id == 'a'
                ? 985
                : a.id == 'b'
                ? 800
                : 1015,
          ),
      ]),
      isTrue,
    );
  }

  Future<bool> commit(BalanceDraft d) => c.commitLines(
    AssetReview(c),
    d,
    note: '资产核对补记',
    other: '其他',
    investment: '投资损益',
  );
  test('恢复、部分补记、独立投资损益、防重复、撤销', () async {
    await begin();
    c = await load();
    final d = c.balanceDraft!;
    expect(d.ready, isEmpty);
    expect(
      applyExplanation(d, '{"changes":[{"index":0,"reason":"income"}]}'),
      isNull,
    );
    final lines = applyExplanation(
      d,
      '{"changes":[{"index":0,"reason":"expense"},{"index":1,"reason":"investment"}]}',
    )!;
    expect(await c.saveLines(AssetReview(c), d, lines), isTrue);
    expect(await commit(d), isFalse);
    final edited = c.balanceDraft!;
    expect(await commit(edited), isTrue);
    expect(await commit(edited), isFalse);
    c = await load();
    expect(c.balanceDraft!.lines.single.id, 'c');
    expect(c.entries.single.note, '资产核对补记');
    expect(c.entries.single.accountId, 'a');
    expect(c.investmentTotal(DateTime.now()), -200);
    expect(budgetExpenseTotal(await repo.loadEntries()), 15);
    expect(c.assetSnapshots.single.totalInBase, 2785);
    expect(c.accounts.every((a) => a.initialBalance == 1000), isTrue);
    expect(AssetReview(c).balances['b'], 800);
    expect(await c.undoAssetReview(AssetReview(c)), isTrue);
    expect(await repo.loadEntries(), isEmpty);
    expect(c.assetSnapshots, isEmpty);
  });
  test('等额转账与中途写入失败整体回滚', () async {
    await begin();
    final d = c.balanceDraft!;
    final lines = applyExplanation(
      d,
      '{"changes":[{"index":0,"reason":"transfer","peer":2}]}',
    )!;
    expect(await c.saveLines(AssetReview(c), d, lines), isTrue);
    final edited = c.balanceDraft!;
    await db.db.execute(
      "CREATE TRIGGER fail_snapshot BEFORE INSERT ON asset_month_snapshots BEGIN SELECT RAISE(ABORT,'test'); END",
    );
    expect(await commit(edited), isFalse);
    expect(await repo.loadEntries(), isEmpty);
    expect(c.balanceDraft!.version, edited.version);
    await db.db.execute('DROP TRIGGER fail_snapshot');
    expect(await commit(edited), isTrue);
    expect(c.entries.single.type, EntryType.transfer);
    expect(c.entries.single.toAccountId, 'c');
    expect(c.balanceDraft!.lines.single.id, 'b');
  });

  test('重复截图冲突需要核实，更新后解除两端关联', () async {
    await begin();
    final d = c.balanceDraft!;
    final lines = applyExplanation(
      d,
      '{"changes":[{"index":0,"reason":"transfer","peer":2}]}',
    )!;
    expect(await c.saveLines(AssetReview(c), d, lines), isTrue);
    final r = AssetReview(c);
    final a = r.accounts.first;
    expect(
      await c.addObservations(r, c.balanceDraft, [
        AssetChange(
          accountId: a.id,
          name: r.label(a),
          currency: 'CNY',
          amount: 990,
        ),
      ]),
      isTrue,
    );
    expect(c.balanceDraft!.ready, isEmpty);
    expect(c.balanceDraft!.lines.last.conflict, 985);
    expect(await commit(c.balanceDraft!), isFalse);
    expect(c.entries, isEmpty);
  });
  test('首次纳入已有资产，不计收入；后续流水净额抵消也拒绝撤销', () async {
    final r = AssetReview(c);
    expect(
      await c.addObservations(r, null, [
        const AssetChange(name: '存款', currency: 'CNY', amount: 5000),
      ]),
      isTrue,
    );
    final d = c.balanceDraft!;
    expect(d.ready, isEmpty);
    expect(
      await c.saveLines(r, d, d.change(d.lines.single, Difference.opening)),
      isTrue,
    );
    expect(await commit(c.balanceDraft!), isTrue);
    expect(c.entries, isEmpty);
    final id = c.accounts.last.id;
    for (final type in [EntryType.expense, EntryType.income]) {
      c.addEntry(
        LedgerEntry(
          id: type.name,
          bookId: c.activeBook.id,
          accountId: id,
          categoryId: c.categories.firstWhere((x) => x.type == type).id,
          type: type,
          amount: 5,
          note: '',
          occurredAt: DateTime.now(),
        ),
      );
    }
    await c.flushPendingWrites();
    expect(AssetReview(c).balances[id], 5000);
    expect(await c.undoAssetReview(AssetReview(c)), isFalse);
  });

  testWidgets('窄屏重开核对任务展示未保存行且不自动写账', (tester) async {
    await tester.runAsync(begin);
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      VeriFinScope(
        controller: c,
        child: zhMaterialApp(home: const AiChatPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('确认更新'), findsOneWidget);
    expect(find.text('待说明'), findsWidgets);
    expect(c.entries, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
