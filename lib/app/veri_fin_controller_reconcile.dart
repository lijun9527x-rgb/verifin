part of 'veri_fin_controller.dart';

/// 图片请求与确认之间可能有交易、账本切换或手动核对。以请求开始时的版本为准。
class AssetReview {
  AssetReview(VeriFinController c)
    : book = c.activeBook,
      month = DateTime.now(),
      accounts = [
        for (final a in c.accounts)
          if (a.includeInAssets && !a.hidden) a,
      ],
      balances = {for (final a in c.accounts) a.id: c.accountBalance(a)},
      groups = {for (final g in c.accountGroups) g.id: g.name},
      previous = c.assetSnapshotFor(DateTime.now()),
      entryStamp = c._stamp(c._entries, c.accounts.map((a) => a.id).toSet());
  final LedgerBook book;
  final DateTime month;
  final List<Account> accounts;
  final Map<String, double> balances;
  final Map<String, String> groups;
  final AssetMonthSnapshot? previous;
  final String entryStamp;
  String label(Account a) => [
    if (groups.containsKey(a.groupId)) groups[a.groupId]!,
    a.name,
    a.currencyCode,
  ].join(' · ');
  bool current(VeriFinController c) {
    final now = AssetReview(c);
    return entryStamp == now.entryStamp &&
        book.id == now.book.id &&
        book.baseCurrencyCode == now.book.baseCurrencyCode &&
        month.year == now.month.year &&
        month.month == now.month.month &&
        identical(previous, now.previous) &&
        listEquals(accounts, now.accounts) &&
        mapEquals(groups, now.groups) &&
        mapEquals(balances, now.balances);
  }
}

class AssetChange {
  const AssetChange({
    this.accountId,
    required this.name,
    required this.currency,
    required this.amount,
    this.base,
  });
  final String? accountId;
  final String name, currency;
  final double amount;
  final double? base;
}

extension AssetReconciliation on VeriFinController {
  Future<bool> applyAssetReview(
    AssetReview review,
    List<AssetChange> selected,
  ) => _queueReview(review, List.of(selected));
  Future<bool> undoAssetReview(AssetReview review) =>
      _queueReview(review, null);

  Future<bool> _queueReview(AssetReview review, List<AssetChange>? updates) {
    final result = _assetSnapshotSaveTail.then((_) async {
      try {
        if (!review.current(this)) return false;
        return await _writeReview(review, updates);
      } catch (_) {
        logger?.warning('Asset reconciliation rejected', source: 'assets');
        return false;
      }
    });
    _assetSnapshotSaveTail = result.then<void>((_) {});
    return result;
  }

  Future<bool> _writeReview(AssetReview r, List<AssetChange>? updates) async {
    final next = List.of(_accounts);
    final old = r.previous;
    final code = r.book.baseCurrencyCode;
    AssetMonthSnapshot? snapshot;
    if (updates == null) {
      final undo = old?.undoState;
      if (undo?['batch'] != null) return _undoDraftBatch(r, undo!);
      if (old == null ||
          undo == null ||
          old.reconciliations.isEmpty ||
          jsonEncode(old.reconciliations.last['items']) !=
              jsonEncode(undo['changes'])) {
        return false;
      }
      for (final item in undo['changes'] as List) {
        final change = item as Map;
        final id = change['id'] as String;
        final a = r.accounts.singleWhere((a) => a.id == id);
        if (r.balances[id] != change['after'] ||
            a.initialBalance != change['newInitial'] ||
            a.baseValuation != change['newBase'] ||
            a.currencyCode != change['currency'] ||
            a.name != change['name']) {
          return false;
        }
        if (change['created'] == true) {
          final expected = _newReviewAccount(
            id,
            a.name,
            a.currencyCode,
            a.initialBalance,
            a.baseValuation,
          );
          if (jsonEncode(expected.toJson()) != jsonEncode(a.toJson()) ||
              defaultAccountId == id ||
              _entries.any((e) => entryTouchesAccount(e, id)) ||
              _recurringRules.any(
                (e) => e.accountId == id || e.toAccountId == id,
              ) ||
              _assetSnapshots.any(
                (s) => s != old && s.holdings.any((h) => h.accountId == id),
              )) {
            return false;
          }
          next.remove(a);
        } else {
          final initial = (change['initial'] as num).toDouble();
          final base = (change['base'] as num?)?.toDouble();
          if (!initial.isFinite || (base != null && !base.isFinite)) {
            return false;
          }
          next[next.indexOf(a)] = a.copyWith(
            initialBalance: initial,
            baseValuation: base,
            clearBaseValuation: base == null,
          );
        }
      }
      if (undo['previous'] != null) {
        snapshot = AssetMonthSnapshot.fromJson(
          Map<String, Object?>.from(undo['previous'] as Map),
        );
        if (snapshot.id != old.id) return false;
      }
    } else {
      if (updates.isEmpty) return false;
      final changes = <Map<String, dynamic>>[];
      final holdings = {
        for (final h
            in old?.holdings ??
                buildAssetSnapshot(
                  r.month,
                  baseBalances: {
                    for (final a in r.accounts)
                      if (a.baseValuation != null) a.id: a.baseValuation!,
                  },
                ).holdings)
          h.accountId: h,
      };
      final seen = <String>{};
      for (final u in updates) {
        bool valid(double value, String currency) =>
            value.isFinite &&
            value.abs() < 1e13 &&
            normalizeCurrencyAmount(value, currency) == value;
        if ((u.currency != code && u.base == null) ||
            !CurrencyCatalog.isSupported(u.currency) ||
            !valid(u.amount, u.currency) ||
            (u.base != null && !valid(u.base!, code))) {
          return false;
        }
        final created = u.accountId == null;
        final id = u.accountId ?? _generateId('account');
        if (!seen.add(id)) return false;
        if (created &&
            (u.name.trim().isEmpty ||
                u.name.length > 80 ||
                next.any(
                  (a) =>
                      a.id == id ||
                      (a.bookId == r.book.id &&
                          a.name == u.name.trim() &&
                          a.currencyCode == u.currency),
                ))) {
          return false;
        }
        final a = created
            ? _newReviewAccount(id, u.name.trim(), u.currency, 0, null)
            : r.accounts.singleWhere((a) => a.id == id);
        if (a.currencyCode != u.currency || !_isAccountCurrencyAllowed(a)) {
          return false;
        }
        final before = r.balances[id] ?? 0;
        final initial = normalizeCurrencyAmount(
          a.initialBalance + (u.amount - before),
          u.currency,
        );
        final base = u.currency == code ? null : u.base;
        final updated = a.copyWith(
          initialBalance: initial,
          baseValuation: base,
          clearBaseValuation: base == null,
        );
        if (created) {
          next.add(updated);
        } else {
          next[next.indexOf(a)] = updated;
        }
        changes.add({
          'id': id,
          'name': a.name,
          'currency': a.currencyCode,
          'before': before,
          'after': u.amount,
          'initial': a.initialBalance,
          'newInitial': initial,
          'base': a.baseValuation,
          'newBase': base,
          'created': created,
        });
        holdings[id] = AssetHoldingSnapshot(
          accountId: id,
          name: a.name,
          bankName: r.groups[a.groupId] ?? '',
          bankId: a.groupId ?? '',
          assetClass: a.assetClass,
          currencyCode: a.currencyCode,
          balance: u.amount,
          rateToBase: u.currency == code ? 1 : null,
          baseBalance: u.currency == code ? u.amount : base,
        );
      }
      final now = DateTime.now();
      final prior = old?.toJson()?..remove('undoState');
      snapshot = AssetMonthSnapshot(
        bookId: r.book.id,
        month: r.month,
        recordedAt: now,
        baseCurrencyCode: code,
        holdings: holdings.values.toList(),
        reconciliations: [
          ...?old?.reconciliations,
          {'time': now.toIso8601String(), 'items': changes},
        ],
        undoState: {'previous': prior, 'changes': changes},
      );
    }
    if (snapshot != null &&
        (!validAssetSnapshot(snapshot, ledgerBooks) ||
            snapshot.bookId != activeBook.id)) {
      return false;
    }
    final months = [
      for (final s in _assetSnapshots)
        if (s != old) s,
      ?snapshot,
    ];
    if (!await _runTrackedWrite(
      () => _repository.reconcileAssets(next, months),
    )) {
      return false;
    }
    _accounts
      ..clear()
      ..addAll(next);
    _assetSnapshots
      ..clear()
      ..addAll(months);
    _markWidgetProjectionChanged();
    notifyListeners();
    return true;
  }

  Account _newReviewAccount(
    String id,
    String name,
    String currency,
    double initial,
    double? base,
  ) => Account(
    id: id,
    bookId: activeBook.id,
    name: name,
    type: AccountType.debitCard,
    groupId: null,
    initialBalance: initial,
    iconCode: 'wallet',
    note: '',
    includeInAssets: true,
    hidden: false,
    currencyCode: currency,
    baseValuation: base,
  );
}
