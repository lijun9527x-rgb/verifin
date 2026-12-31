part of 'veri_fin_controller.dart';

enum Difference {
  pending,
  matched,
  expense,
  income,
  investment,
  transfer,
  opening,
}

class BalanceLine {
  const BalanceLine(
    this.id,
    this.label,
    this.before,
    this.target,
    this.day, {
    this.reason = Difference.pending,
    this.peer,
    this.conflict,
    this.newName,
    this.groupId,
    this.kind = AssetClass.other,
  });
  final String id, label, day;
  final String? peer, newName, groupId;
  final AssetClass kind;
  BalanceLine classify(String? group, AssetClass assetClass) => BalanceLine(
    id,
    label,
    before,
    target,
    day,
    reason: reason,
    newName: newName,
    groupId: group,
    kind: assetClass,
    conflict: conflict,
  );
  final double before, target;
  final double? conflict;
  final Difference reason;
  int get cents => (target * 100).round() - (before * 100).round();
  bool get ready => conflict == null && reason != Difference.pending;
  BalanceLine choose(Difference value, {String? other}) => BalanceLine(
    id,
    label,
    before,
    target,
    day,
    reason: value,
    peer: other,
    newName: newName,
    groupId: groupId,
    kind: kind,
    conflict: conflict,
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'label': label,
    'day': day,
    'before': before,
    'target': target,
    'reason': reason.name,
    'peer': peer,
    'conflict': conflict,
    'newName': newName,
    'group': groupId,
    'kind': kind.name,
  };
  factory BalanceLine.read(Map m) => BalanceLine(
    m['id'],
    m['label'],
    m['before'],
    m['target'],
    m['day'],
    reason: Difference.values.byName(m['reason']),
    peer: m['peer'],
    conflict: m['conflict'],
    newName: m['newName'],
    groupId: m['group'],
    kind: AssetClass.fromStorage(m['kind']),
  );
}

String reviewDay(DateTime d) =>
    DateTime(d.year, d.month, d.day).toIso8601String();

class BalanceDraft {
  BalanceDraft(
    this.version,
    this.book,
    this.lines, {
    this.taskId = '',
    this.status = 'active',
    this.question = '',
    this.observations = const [],
    this.operations = const [],
    this.payments = const [],
    this.images = const [],
    this.groups = const [],
    this.facts = '',
  });
  final String taskId, status, question, facts;
  final List<AiAssetObservation> observations;
  final List<AiBalanceOperation> operations, payments;
  final List<String> images;
  final List<AccountGroup> groups;
  bool get hasReview => taskId.isNotEmpty || lines.isNotEmpty;
  BalanceDraft copy({
    List<BalanceLine>? lines,
    List<AiAssetObservation>? observations,
    List<AiBalanceOperation>? operations,
    List<AiBalanceOperation>? payments,
    List<String>? images,
    List<AccountGroup>? groups,
    String? taskId,
    String? status,
    String? question,
    String? facts,
  }) => BalanceDraft(
    version,
    book,
    lines ?? this.lines,
    taskId: taskId ?? this.taskId,
    status: status ?? this.status,
    question: question ?? this.question,
    facts: facts ?? this.facts,
    observations: observations ?? this.observations,
    operations: operations ?? this.operations,
    payments: payments ?? this.payments,
    images: images ?? this.images,
    groups: groups ?? this.groups,
  );
  Map<String, Object?> toJson() => {
    'version': version,
    'book': book,
    'lines': [for (final x in lines) x.toJson()],
    'taskId': taskId,
    'status': status,
    'question': question,
    'facts': facts,
    'observations': [for (final x in observations) x.toJson()],
    'operations': [for (final x in operations) x.toJson()],
    'payments': [for (final x in payments) x.toJson()],
    'images': images,
    'groups': [for (final g in groups) g.toJson()],
  };
  final String version, book;
  final List<BalanceLine> lines;
  Iterable<BalanceLine> get ready {
    if (status == 'paused' || status == 'revoked') return const [];
    if (operations.isEmpty) return lines.where((x) => x.ready);
    final candidates = lines
        .where(
          (x) =>
              x.conflict == null &&
              (x.newName != null && x.reason == Difference.opening
                  ? operations.fold<int>(0, (n, op) => n + op.delta(x.id)) == 0
                  : operations.fold<int>(0, (n, op) => n + op.delta(x.id)) ==
                        x.cents),
        )
        .map((x) => x.id)
        .toSet();
    // Remove incomplete linked groups until reaching a fixed point.
    var changed = true;
    while (changed) {
      changed = false;
      for (final op in operations) {
        if (op.accounts.any(candidates.contains) &&
            !candidates.containsAll(op.accounts)) {
          for (final id in op.accounts) {
            changed = candidates.remove(id) || changed;
          }
        }
      }
    }
    return lines.where((x) => candidates.contains(x.id));
  }

  List<BalanceLine> peers(BalanceLine x) => lines
      .where(
        (y) =>
            y.id != x.id &&
            y.newName == null &&
            y.conflict == null &&
            y.cents == -x.cents &&
            y.cents != 0 &&
            (y.reason == Difference.pending || y.peer == x.id),
      )
      .toList();

  List<BalanceLine> change(
    BalanceLine x,
    Difference value, {
    BalanceLine? peer,
    double? amount,
    bool drop = false,
  }) {
    return [
      for (final y in lines)
        if (y.id == x.id) ...[
          if (!drop)
            if (amount != null)
              BalanceLine(
                x.id,
                x.label,
                x.before,
                amount,
                x.day,
                newName: x.newName,
                groupId: x.groupId,
                kind: x.kind,
                reason: x.newName == null && amount == x.before
                    ? Difference.matched
                    : Difference.pending,
              )
            else
              x.choose(value, other: peer?.id),
        ] else if (y.id == peer?.id)
          y.choose(Difference.transfer, other: x.id)
        else if (y.peer == x.id)
          y.choose(Difference.pending)
        else
          y,
    ];
  }
}

/// Exclude stale independent rows while retaining complete transfer groups.
List<BalanceLine> confirmableBalanceLines(
  BalanceDraft draft,
  AssetReview review,
  DateTime now,
) {
  final ids = draft.ready
      .where(
        (x) =>
            x.day == reviewDay(now) &&
            (x.newName != null ||
                review.balances[x.id] == x.before &&
                    review.accounts.any(
                      (a) => a.id == x.id && review.label(a) == x.label,
                    )),
      )
      .map((x) => x.id)
      .toSet();
  var changed = true;
  while (changed) {
    changed = false;
    for (final op in draft.operations) {
      if (op.accounts.any(ids.contains) && !ids.containsAll(op.accounts)) {
        for (final id in op.accounts) {
          changed = ids.remove(id) || changed;
        }
      }
    }
    for (final x in draft.lines.where(
      (x) => x.reason == Difference.transfer && ids.contains(x.id),
    )) {
      if (!ids.contains(x.peer)) {
        changed = ids.remove(x.id) || changed;
      }
    }
  }
  return draft.lines.where((x) => ids.contains(x.id)).toList();
}

extension BalanceReviewOps on VeriFinController {
  BalanceDraft? get balanceDraft {
    final raw = _draftJson;
    if (raw == null || draftBook != activeBook.id) return null;
    final m = jsonDecode(raw) as Map<String, dynamic>;
    return BalanceDraft(
      m['version'],
      m['book'],
      [for (final row in m['lines'] as List) BalanceLine.read(row)],
      taskId: m['taskId'] as String? ?? '',
      status: m['status'] as String? ?? 'active',
      question: m['question'] as String? ?? '',
      facts: m['facts'] as String? ?? '',
      observations: [
        for (final row in m['observations'] as List? ?? [])
          AiAssetObservation.fromJson(Map<String, Object?>.from(row as Map)),
      ],
      operations: [
        for (final row in m['operations'] as List? ?? [])
          AiBalanceOperation.fromJson(Map<String, Object?>.from(row as Map)),
      ],
      payments: [
        for (final row in m['payments'] as List? ?? [])
          AiBalanceOperation.fromJson(Map<String, Object?>.from(row as Map)),
      ],
      images: List<String>.from(m['images'] as List? ?? []),
      groups: [
        for (final row in m['groups'] as List? ?? [])
          AccountGroup.fromJson(Map<String, Object?>.from(row as Map)),
      ],
    );
  }

  double investmentTotal(DateTime month) => normalizeCurrencyAmount(
    _entries
        .where(
          (e) =>
              e.bookId == activeBook.id &&
              e.investmentMark &&
              e.occurredAt.year == month.year &&
              e.occurredAt.month == month.month,
        )
        .fold<double>(0, (v, e) => v + accountDeltaForEntry(e, e.accountId)),
    'CNY',
  );

  Future<bool> _draftQueue(Future<bool> Function() work) {
    final result = _assetSnapshotSaveTail.then((_) async {
      try {
        return await work();
      } catch (_) {
        logger?.warning('Draft rejected', source: 'assets');
        return false;
      }
    });
    _assetSnapshotSaveTail = result.then<void>((_) {});
    return result;
  }

  String? _encodeDraft(List<BalanceLine> lines, {BalanceDraft? state}) {
    final draft = state ?? balanceDraft;
    if (lines.isEmpty &&
        (draft == null || draft.taskId.isEmpty && draft.payments.isEmpty)) {
      return null;
    }
    return jsonEncode({
      ...?draft?.copy(lines: lines).toJson(),
      'version': _generateId('review'),
      'book': activeBook.id,
      'lines': [for (final x in lines) x.toJson()],
    });
  }

  Future<bool> saveLines(
    AssetReview review,
    BalanceDraft? prior,
    List<BalanceLine> lines,
  ) {
    final frozen = List.of(lines);
    return _draftQueue(() async {
      if (!review.current(this) ||
          draftBook != null && draftBook != activeBook.id ||
          prior?.version != balanceDraft?.version ||
          frozen.length > 150) {
        return false;
      }
      if (frozen.isEmpty) {
        final next = balanceDraft?.copy(
          taskId: '',
          observations: [],
          operations: [],
          images: [],
          groups: [],
          question: '',
          status: 'active',
        );
        return _writeDraft(_encodeDraft([], state: next));
      }
      return _writeDraft(_encodeDraft(frozen));
    });
  }

  Future<bool> addObservations(
    AssetReview review,
    BalanceDraft? prior,
    List<AssetChange> changes,
  ) {
    if (review.book.baseCurrencyCode != 'CNY' ||
        changes.isEmpty ||
        changes.any((x) => x.currency != 'CNY')) {
      return Future.value(false);
    }
    var lines = List<BalanceLine>.of(prior?.lines ?? []);
    for (final change in changes) {
      final name = change.accountId == null ? change.name.trim() : null;
      final old = lines
          .where(
            (x) => name == null ? x.id == change.accountId : x.newName == name,
          )
          .firstOrNull;
      final id = change.accountId ?? old?.id ?? _generateId('account');
      final before = review.balances[id] ?? 0;
      final today = reviewDay(review.month);
      if (old != null) {
        if (old.label == change.name &&
            old.target == change.amount &&
            old.day == today &&
            old.before == before) {
          continue;
        }
        lines = BalanceDraft(
          '',
          review.book.id,
          lines,
        ).change(old, Difference.pending, drop: true);
      }
      lines.add(
        BalanceLine(
          id,
          change.name,
          before,
          change.amount,
          today,
          newName: name,
          conflict: old != null && old.target != change.amount
              ? old.target
              : null,
          reason: name == null && before == change.amount
              ? Difference.matched
              : Difference.pending,
        ),
      );
    }
    return saveLines(review, prior, lines);
  }

  Future<bool> _writeDraft(String? next, {LedgerDataSnapshot? batch}) async {
    final repo = _repository;
    if (repo is! SqliteLedgerRepository) return false;
    final expectedLedger = batch == null ? null : _ledgerDataSnapshot();
    if (!await _runTrackedWrite(
      () => repo.writeDraft(
        _draftJson,
        next,
        batch: batch,
        expectedLedger: expectedLedger,
      ),
    )) {
      return false;
    }
    final oldImages = _draftJson == null
        ? <String>[]
        : List<String>.from(
            (jsonDecode(_draftJson!) as Map)['images'] as List? ?? [],
          );
    _draftJson = next;
    await releaseAiReviewImages(oldImages);
    if (batch != null) {
      _entries
        ..clear()
        ..addAll(batch.entries);
      _categories
        ..clear()
        ..addAll(batch.categories);
      _accounts
        ..clear()
        ..addAll(batch.accounts);
      _accountGroups
        ..clear()
        ..addAll(batch.accountGroups);
      _assetSnapshots
        ..clear()
        ..addAll(batch.assetSnapshots);
      _markWidgetProjectionChanged();
    }
    notifyListeners();
    if (batch != null) onEntryAdded?.call();
    return true;
  }

  // Keep a change detector, never a second copy of account/card details.
  String _accountStamp(Iterable<Account> accounts, Set<String> ids) => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            for (final a in accounts)
              if (ids.contains(a.id)) a.toJson(),
          ]),
        ),
      )
      .toString();

  String _stamp(Iterable<LedgerEntry> all, Set<String> ids) => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            for (final e in all)
              if (ids.contains(e.accountId) || ids.contains(e.toAccountId))
                {
                  ...e.toJson(),
                  'occurredAt': e.occurredAt.millisecondsSinceEpoch,
                  'settledAt': e.settledAt?.millisecondsSinceEpoch,
                },
          ]),
        ),
      )
      .toString();

  Future<bool> commitLines(
    AssetReview r,
    BalanceDraft displayed, {
    required String note,
    required String other,
    required String investment,
  }) => _draftQueue(() async {
    final draft = balanceDraft;
    final now = DateTime.fromMillisecondsSinceEpoch(
      DateTime.now().millisecondsSinceEpoch,
    );
    final eligible = draft == null
        ? <BalanceLine>[]
        : confirmableBalanceLines(draft, r, now);
    if (!r.current(this) ||
        r.book.baseCurrencyCode != 'CNY' ||
        draft == null ||
        draft.version != displayed.version ||
        eligible.isEmpty ||
        reviewDay(now) != reviewDay(r.month)) {
      return false;
    }
    if (draft.lines.map((x) => x.id).toSet().length != draft.lines.length) {
      return false;
    }
    final ids = eligible.map((x) => x.id).toSet();
    if (ids.length != eligible.length) return false;
    final accounts = List.of(_accounts);
    final categories = List.of(_categories);
    final groups = List.of(_accountGroups);
    final createdGroups = <String>[];
    final added = <LedgerEntry>[];
    final created = <String>[];
    final book = activeBook.id;
    final old = r.previous;
    final holdings = {
      for (final h
          in (old ??
                  buildAssetSnapshot(
                    now,
                    baseBalances: {
                      for (final a in r.accounts)
                        if (a.baseValuation != null) a.id: a.baseValuation!,
                    },
                  ))
              .holdings)
        h.accountId: h,
    };
    if (draft.operations.isNotEmpty) {
      for (final op in draft.operations.where(
        (op) => ids.containsAll(op.accounts),
      )) {
        final entry = _reviewEntry(op, categories, note, other, investment);
        if (entry == null || _reviewDuplicate(entry)) return false;
        added.add(entry);
      }
    }
    for (final x in eligible) {
      if (x.day != reviewDay(now) ||
          !x.target.isFinite ||
          x.target.abs() >= 1e13 ||
          normalizeCurrencyAmount(x.target, 'CNY') != x.target) {
        return false;
      }
      Account a;
      if (x.newName != null) {
        if ((x.reason != Difference.opening && draft.operations.isEmpty) ||
            x.before != 0 ||
            x.newName!.isEmpty ||
            x.newName!.length > 80 ||
            accounts.any(
              (a) =>
                  a.id == x.id ||
                  a.bookId == book && a.name.trim() == x.newName,
            )) {
          return false;
        }
        if (x.groupId != null &&
            !groups.any((g) => g.id == x.groupId && g.bookId == book)) {
          final g = draft.groups
              .where((g) => g.id == x.groupId && g.bookId == book)
              .firstOrNull;
          if (g == null || g.name.trim().isEmpty) return false;
          groups.add(g);
          createdGroups.add(g.id);
        }
        a = _newReviewAccount(
          x.id,
          x.newName!,
          'CNY',
          x.reason == Difference.opening ? x.target : 0,
          null,
        ).copyWith(groupId: x.groupId, assetClass: x.kind);
        accounts.add(a);
        created.add(a.id);
      } else {
        a = r.accounts.singleWhere((a) => a.id == x.id);
        if (a.currencyCode != 'CNY' ||
            r.balances[x.id] != x.before ||
            r.label(a) != x.label) {
          return false;
        }
        if (draft.operations.isNotEmpty) {
          // Validated by the shared operation trial and final per-account deltas.
        } else if (x.cents == 0) {
          if (x.reason != Difference.matched) return false;
        } else {
          final gain = x.cents > 0;
          final transfer = x.reason == Difference.transfer;
          final mark = x.reason == Difference.investment;
          if (transfer) {
            final y = eligible.singleWhere((y) => y.id == x.peer);
            if (y.peer != x.id ||
                y.reason != Difference.transfer ||
                y.cents != -x.cents) {
              return false;
            }
          } else if (!mark &&
              x.reason != (gain ? Difference.income : Difference.expense)) {
            return false;
          }
          if (!transfer || !gain) {
            final type = transfer
                ? EntryType.transfer
                : gain
                ? EntryType.income
                : EntryType.expense;
            final label = mark ? investment : other;
            final matching = categories.where(
              (c) => c.type == type && c.bookId == book && !c.isBalanceAdjust,
            );
            var cat = transfer
                ? matching.where((c) => c.key == 'transfer_out').firstOrNull
                : matching
                      .where(
                        (c) =>
                            normalizedCategoryLabel(c.label) ==
                            normalizedCategoryLabel(label),
                      )
                      .firstOrNull;
            if (cat == null) {
              if (transfer) return false;
              cat = Category(
                id: _generateId('category'),
                bookId: book,
                label: label,
                type: type,
                iconCode: 'wallet',
              );
              categories.add(cat);
            }
            final e = LedgerEntry(
              id: _generateId('entry'),
              bookId: book,
              type: type,
              amount: x.cents.abs() / 100,
              currencyCode: 'CNY',
              categoryId: cat.id,
              accountId: a.id,
              toAccountId: transfer ? x.peer : null,
              note: mark ? investment : note,
              occurredAt: now,
              investmentMark: mark,
              excludedFromBudget: mark,
            );
            if (!_validEntryCurrencyAmounts(e, activeBook)) return false;
            added.add(e);
          }
        }
      }
      holdings[a.id] = AssetHoldingSnapshot(
        accountId: a.id,
        name: a.name,
        bankId: a.groupId ?? '',
        bankName:
            groups.where((g) => g.id == a.groupId).firstOrNull?.name ?? '',
        assetClass: a.assetClass,
        currencyCode: 'CNY',
        balance: x.target,
        baseBalance: x.target,
        rateToBase: 1,
      );
    }
    for (final x in eligible) {
      final expectedCents = x.newName != null && x.reason == Difference.opening
          ? 0
          : x.cents;
      if (added.fold<int>(
            0,
            (sum, e) => sum + (accountDeltaForEntry(e, x.id) * 100).round(),
          ) !=
          expectedCents) {
        return false;
      }
    }
    final entries = [...added, ..._entries]..sort(_compareEntriesLatestFirst);
    final prior = old?.toJson()?..remove('undoState');
    final nextDraftJson = _encodeDraft(
      draft.lines.where((x) => !ids.contains(x.id)).toList(),
      state: draft.copy(
        groups: draft.groups
            .where((g) => !createdGroups.contains(g.id))
            .toList(),
        taskId:
            draft.lines.every((x) => ids.contains(x.id)) &&
                draft.observations.every(
                  (o) =>
                      o.excluded ||
                      o.total ||
                      o.accountId != null && ids.contains(o.accountId),
                )
            ? ''
            : draft.taskId,
        observations: draft.observations
            .where((o) => !ids.contains(o.accountId))
            .toList(),
        operations: draft.operations
            .where((op) => !ids.containsAll(op.accounts))
            .toList(),
        images: draft.lines.every((x) => ids.contains(x.id))
            ? []
            : draft.images,
      ),
    );
    final snapshot = AssetMonthSnapshot(
      bookId: book,
      month: now,
      recordedAt: now,
      baseCurrencyCode: 'CNY',
      holdings: holdings.values.toList(),
      reconciliations: [
        ...?old?.reconciliations,
        {
          'time': now.toIso8601String(),
          'batch': draft.version,
          'items': [
            for (final x in eligible)
              {
                'id': x.id,
                'name': x.label,
                'currency': 'CNY',
                'before': x.before,
                'after': x.target,
                'reason': x.reason.name,
                'operations': [
                  for (final op in draft.operations.where(
                    (op) => op.accounts.contains(x.id),
                  ))
                    op.toJson(),
                ],
              },
          ],
        },
      ],
      undoState: {
        'batch': draft.version,
        'remainingDraftStamp': sha256
            .convert(utf8.encode(nextDraftJson ?? ''))
            .toString(),
        'restoredDraft': {
          'taskId': draft.taskId,
          'lines': [for (final x in eligible) x.toJson()],
          'observations': [
            for (final o in draft.observations.where(
              (o) => ids.contains(o.accountId),
            ))
              o.toJson(),
          ],
          'operations': [
            for (final op in draft.operations.where(
              (op) => ids.containsAll(op.accounts),
            ))
              op.toJson(),
          ],
          'groups': [
            for (final g in draft.groups.where(
              (g) => createdGroups.contains(g.id),
            ))
              g.toJson(),
          ],
        },
        'previous': prior,
        'created': created,
        'createdGroups': createdGroups,
        'createdCategories': [
          for (final cat in categories)
            if (!_categories.any((c) => c.id == cat.id)) cat.id,
        ],
        'groupIds': [
          for (final group in groups)
            if (accounts.any(
              (a) => ids.contains(a.id) && a.groupId == group.id,
            ))
              group.id,
        ],
        'groupStamp': sha256
            .convert(
              utf8.encode(
                jsonEncode([
                  for (final group in groups)
                    if (accounts.any(
                      (a) => ids.contains(a.id) && a.groupId == group.id,
                    ))
                      group.toJson(),
                ]),
              ),
            )
            .toString(),
        'entries': added.map((e) => e.id).toList(),
        'ids': ids.toList(),
        'stamp': _stamp(entries, ids),
        'accountStamp': _accountStamp(accounts, ids),
      },
    );
    if (!validAssetSnapshot(snapshot, ledgerBooks)) return false;
    return _writeDraft(
      nextDraftJson,
      batch: _ledgerDataSnapshot(
        accounts: accounts,
        accountGroups: groups,
        categories: categories,
        entries: entries,
        months: [..._assetSnapshots.where((s) => s != old), snapshot],
      ),
    );
  });

  Future<bool> _undoDraftBatch(AssetReview r, Map undo) async {
    final ids = Set<String>.from(undo['ids']);
    final created = Set<String>.from(undo['created']);
    final entries = Set<String>.from(undo['entries']);
    final createdGroups = Set<String>.from(
      undo['createdGroups'] as List? ?? [],
    );
    final createdCategories = Set<String>.from(
      undo['createdCategories'] as List? ?? [],
    );
    final groupIds = Set<String>.from(undo['groupIds'] as List? ?? []);
    if (undo['groupStamp'] is String &&
        sha256
                .convert(
                  utf8.encode(
                    jsonEncode([
                      for (final group in _accountGroups)
                        if (groupIds.contains(group.id)) group.toJson(),
                    ]),
                  ),
                )
                .toString() !=
            undo['groupStamp']) {
      return false;
    }
    if (_entries.any(
          (e) =>
              !entries.contains(e.id) &&
              createdCategories.contains(e.categoryId),
        ) ||
        _recurringRules.any((r) => createdCategories.contains(r.categoryId)) ||
        _categories.any((cat) => createdCategories.contains(cat.parentId)) ||
        _categoryBudgets.keys.any(
          (key) => createdCategories.any((id) => key.endsWith(':$id')),
        )) {
      return false;
    }
    if (_accounts.any(
      (a) => createdGroups.contains(a.groupId) && !created.contains(a.id),
    )) {
      return false;
    }
    if (!ids.containsAll(created) ||
        _stamp(_entries, ids) != undo['stamp'] ||
        _accountStamp(_accounts, ids) != undo['accountStamp']) {
      return false;
    }
    if (_entries
            .where((e) => entries.contains(e.id))
            .any((e) => e.bookId != r.book.id || !ids.contains(e.accountId)) ||
        _entries.any((e) => entries.contains(e.refundOf)) ||
        _attachments.any((a) => entries.contains(a.entryId))) {
      return false;
    }
    for (final id in created) {
      if (defaultAccountId == id ||
          _recurringRules.any(
            (e) => e.accountId == id || e.toAccountId == id,
          ) ||
          _assetSnapshots.any(
            (s) => s != r.previous && s.holdings.any((h) => h.accountId == id),
          )) {
        return false;
      }
    }
    final previous = undo['previous'] == null
        ? null
        : AssetMonthSnapshot.fromJson(undo['previous']);
    if (previous != null &&
        (previous.id != r.previous!.id ||
            !validAssetSnapshot(previous, ledgerBooks))) {
      return false;
    }
    String? restoredJson = _draftJson;
    if (undo['remainingDraftStamp'] is String) {
      if (sha256.convert(utf8.encode(_draftJson ?? '')).toString() !=
          undo['remainingDraftStamp']) {
        return false;
      }
      final m = Map<String, Object?>.from(undo['restoredDraft'] as Map);
      final pending = balanceDraft ?? BalanceDraft('', r.book.id, []);
      final restored = pending.copy(
        taskId: pending.taskId.isEmpty
            ? (m['taskId'] as String? ?? _generateId('task'))
            : pending.taskId,
        status: 'revoked',
        lines: [
          ...pending.lines,
          for (final row in m['lines'] as List) BalanceLine.read(row as Map),
        ],
        observations: [
          ...pending.observations,
          for (final row in m['observations'] as List)
            AiAssetObservation.fromJson(Map<String, Object?>.from(row as Map)),
        ],
        operations: [
          ...pending.operations,
          for (final row in m['operations'] as List)
            AiBalanceOperation.fromJson(Map<String, Object?>.from(row as Map)),
        ],
        groups: [
          ...pending.groups,
          for (final row in m['groups'] as List)
            AccountGroup.fromJson(Map<String, Object?>.from(row as Map)),
        ],
      );
      restoredJson = _encodeDraft(restored.lines, state: restored);
    }
    return _writeDraft(
      restoredJson,
      batch: _ledgerDataSnapshot(
        accounts: _accounts.where((a) => !created.contains(a.id)).toList(),
        accountGroups: _accountGroups
            .where((g) => !createdGroups.contains(g.id))
            .toList(),
        categories: _categories
            .where((cat) => !createdCategories.contains(cat.id))
            .toList(),
        entries: _entries.where((e) => !entries.contains(e.id)).toList(),
        months: [..._assetSnapshots.where((s) => s != r.previous), ?previous],
      ),
    );
  }
}
