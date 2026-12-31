part of 'veri_fin_controller.dart';

extension AiDraftCommands on VeriFinController {
  /// A read port for the Agent, scoped to the selected book. No commit capability.
  Map<String, Object?> aiDraftState(String book) {
    if (book != activeBook.id) {
      return {
        'error':
            'Switch the app book before editing drafts. Queries remain available.',
      };
    }
    final r = AssetReview(this);
    final d = balanceDraft;
    return {
      'book': book,
      'baseCurrency': activeBook.baseCurrencyCode,
      'defaultPaymentAccount': defaultAccountId,
      'otherTaskBook': draftBook != book ? draftBook : null,
      'draft': d?.toJson(),
      'accounts': [
        for (final a in r.accounts)
          {
            'id': a.id,
            'name': a.name,
            'platform': r.groups[a.groupId],
            'groupId': a.groupId,
            'kind': a.assetClass.name,
            'currency': a.currencyCode,
            'balance': r.balances[a.id],
          },
      ],
      'groups': {
        ...r.groups,
        for (final g in d?.groups ?? <AccountGroup>[]) g.id: g.name,
      },
      'categories': [
        for (final c in categories)
          {'id': c.id, 'name': c.label, 'type': c.type.name},
      ],
      'recentTransactions': [
        for (final e in _entries.where((e) => e.bookId == book).take(120))
          {
            'id': e.id,
            'accountId': e.accountId,
            'toAccountId': e.toAccountId,
            'amount': e.amount,
            'type': e.type.name,
            'investment': e.investmentMark,
            'day': reviewDay(e.occurredAt),
            'categoryId': e.categoryId,
            'note': e.note,
          },
      ],
      'trial': d == null ? null : _aiTrial(d),
      'investmentNetThisMonth': investmentTotal(DateTime.now()),
    };
  }

  Map<String, Object?> _aiTrial(BalanceDraft d) => {
    'ready': confirmableBalanceLines(
      d,
      AssetReview(this),
      DateTime.now(),
    ).map((x) => x.id).toList(),
    'lines': [
      for (final x in d.lines)
        {
          'id': x.id,
          'before': x.before,
          'target': x.target,
          'differenceCents': x.cents,
          'proposedCents': d.operations.fold<int>(
            0,
            (n, op) => n + op.delta(x.id),
          ),
          'remainingCents':
              x.cents -
              d.operations.fold<int>(0, (n, op) => n + op.delta(x.id)),
          'stale':
              x.day != reviewDay(DateTime.now()) ||
              x.newName == null &&
                  _accounts
                      .where((a) => a.id == x.id)
                      .every((a) => accountBalance(a) != x.before),
        },
    ],
  };

  Future<List<String>> stageAiReviewImages(List<List<int>> bytes) async {
    final ids = <String>[];
    for (final image in bytes) {
      final id = 'review-${sha256.convert(image)}';
      await _attachmentStore.writeBytes(id, image);
      ids.add(id);
      _aiStagedImageIds.add(id);
    }
    return ids;
  }

  Future<void> releaseAiReviewImages(Iterable<String> ids) async {
    _aiStagedImageIds.removeAll(ids);
    final alive = _draftJson == null
        ? <String>{}
        : Set<String>.from(
            (jsonDecode(_draftJson!) as Map)['images'] as List? ?? [],
          );
    try {
      await _attachmentStore.deleteMany(ids.where((id) => !alive.contains(id)));
    } catch (_) {
      logger?.warning('Review image cleanup failed', source: 'ai');
    }
  }

  /// Serializes draft mutations and checks the displayed revision. The only
  /// writable state here is reconciliation_draft and its private image files.
  Future<Map<String, Object?>> aiDraftCommand(
    String book,
    String command,
    Map<String, Object?> args, {
    List<String> imageIds = const [],
    String userContext = '',
  }) async {
    Map<String, Object?> result = {
      'error': 'Draft update rejected; refresh state.',
    };
    await _draftQueue(() async {
      if (book != activeBook.id ||
          draftBook != null && draftBook != book ||
          activeBook.baseCurrencyCode != 'CNY' &&
              command != 'transactionDraft') {
        return false;
      }
      final prior = balanceDraft;
      if ((args['version'] as String? ?? '') != (prior?.version ?? '')) {
        result = {'error': 'Stale draft version. Read reviewState and retry.'};
        return false;
      }
      var d = prior ?? BalanceDraft('', book, []);
      String text(String key) => (args[key] as String? ?? '').trim();
      final action = text('action');
      final now = reviewDay(DateTime.now());
      try {
        if ((d.status == 'paused' || d.status == 'revoked') &&
            command != 'reviewTask' &&
            command != 'transactionDraft') {
          throw const FormatException('Task paused; resume first');
        }
        switch (command) {
          case 'reviewTask':
            if (action == 'start' || action == 'resume') {
              d = d.copy(
                taskId: d.taskId.isEmpty ? _generateId('task') : d.taskId,
                status: 'active',
              );
            } else if (action == 'pause') {
              d = d.copy(status: 'paused');
            } else if (action == 'cancel') {
              d = d.copy(
                taskId: '',
                lines: [],
                operations: [],
                observations: [],
                images: [],
                groups: [],
                question: '',
              );
            } else if (action != 'context') {
              throw const FormatException('Unknown task action');
            }
            d = d.copy(
              question: args.containsKey('question')
                  ? text('question')
                  : d.question,
              facts: args.containsKey('facts') ? text('facts') : d.facts,
            );
          case 'observeAsset':
            if (d.status == 'paused') {
              throw const FormatException('Task paused');
            }
            if (d.taskId.isEmpty) {
              throw const FormatException(
                'No asset review task. Image Q&A and unclear purpose do not authorize draft creation. Ask the purpose before using draft tools.',
              );
            }
            final id = text('id').isEmpty
                ? _generateId('observation')
                : text('id');
            final old = d.observations.where((o) => o.id == id).firstOrNull;
            final amount = (args['amount'] as num).toDouble();
            if (!_aiAmount(amount, signed: true) ||
                text('name').isEmpty ||
                text('name').length > 80 ||
                id.length > 128 ||
                text('evidence').length > 4000 ||
                text('currency').isNotEmpty &&
                    !CurrencyCatalog.isSupported(text('currency'))) {
              throw const FormatException('Invalid amount/name');
            }
            final image = text('imageId').isEmpty
                ? old?.imageId ?? imageIds.firstOrNull ?? ''
                : text('imageId');
            if (image.isNotEmpty &&
                !imageIds.contains(image) &&
                !d.images.contains(image)) {
              throw const FormatException('Unknown image');
            }
            var source = text('platformSource');
            final platform = text('platform');
            if (platform.isEmpty) source = 'unknown';
            if (source == 'image' && !text('evidence').contains(platform)) {
              if (userContext.contains(platform)) {
                source = 'user';
              } else {
                throw const FormatException(
                  'Image evidence must contain the named platform. Otherwise ask user.',
                );
              }
            }
            if (source == 'user' &&
                platform.isNotEmpty &&
                !userContext.contains(platform) &&
                !(old?.platformSource == 'user' && old?.platform == platform)) {
              throw const FormatException('Platform needs user evidence');
            }
            if (source == 'image' && image.isEmpty) {
              throw const FormatException('Platform needs image evidence');
            }
            final confirmed = args['resolveConflict'] == true;
            if (confirmed &&
                (text('amountEvidence').isEmpty ||
                    !userContext.contains(text('amountEvidence')))) {
              throw const FormatException('Amount needs user evidence');
            }
            final alternatives = <double>{
              ...?old?.alternatives,
              if (old != null && old.amount != amount && !confirmed) old.amount,
            };
            final o = AiAssetObservation(
              id: id,
              name: text('name'),
              amount: amount,
              day: old?.day ?? now,
              platform: platform,
              platformSource: source.isEmpty ? 'unknown' : source,
              evidence: text('evidence'),
              imageId: image,
              currency: text('currency').isEmpty ? 'CNY' : text('currency'),
              assetClass: AssetClass.fromStorage(args['kind'] as String?),
              accountId: old?.platform == platform ? old?.accountId : null,
              parentId: text('parentId'),
              total: args['total'] == true,
              excluded: args['excluded'] == true,
              alternatives: confirmed ? [] : alternatives.toList(),
            );
            // Cross-image repeats retain one observation; conflicting amounts are retained.
            final duplicate = old == null
                ? d.observations
                      .where(
                        (x) =>
                            x.name == o.name &&
                            x.platform == o.platform &&
                            x.currency == o.currency &&
                            x.parentId == o.parentId &&
                            x.total == o.total,
                      )
                      .firstOrNull
                : null;
            if (duplicate != null) {
              final m = duplicate.toJson();
              m['alternatives'] = <double>{
                ...duplicate.alternatives,
                if (duplicate.amount != amount) amount,
              }.toList();
              d = d.copy(
                observations: [
                  for (final x in d.observations)
                    if (x.id == duplicate.id)
                      AiAssetObservation.fromJson(m)
                    else
                      x,
                ],
              );
            } else {
              d = d.copy(
                observations: [
                  for (final x in d.observations)
                    if (x.id != id) x,
                  o,
                ],
              );
            }
            d = _syncAiObservationLines(d, prior);
          case 'matchAsset':
            final o = d.observations.singleWhere(
              (o) => o.id == text('observationId'),
            );
            final m = o.toJson();
            if (action == 'exclude') {
              m['excluded'] = true;
              m['accountId'] = null;
            } else {
              if (o.currency != 'CNY' ||
                  o.total ||
                  o.excluded ||
                  o.alternatives.isNotEmpty) {
                throw const FormatException(
                  'Resolve currency/total/conflict first',
                );
              }
              final platform = text('platform').isEmpty
                  ? o.platform
                  : text('platform');
              final source = text('platform').isEmpty
                  ? o.platformSource
                  : 'user';
              if (source == 'user' &&
                  platform != o.platform &&
                  !userContext.contains(platform)) {
                throw const FormatException('User platform evidence required');
              }
              if (platform.isEmpty ||
                  source == 'unknown' ||
                  source == 'inferred') {
                throw const FormatException('Ask which bank/platform');
              }
              final a = _accounts.singleWhere(
                (a) => a.id == text('accountId') && a.bookId == book,
              );
              final group = _accountGroups
                  .where((g) => g.id == a.groupId && g.bookId == book)
                  .firstOrNull;
              if (group == null ||
                  normalizedCategoryLabel(group.name) !=
                      normalizedCategoryLabel(platform) ||
                  a.currencyCode != 'CNY') {
                throw const FormatException('Bank/platform does not match');
              }
              m['accountId'] = a.id;
              m['platform'] = platform;
              m['platformSource'] = source;
            }
            d = d.copy(
              observations: [
                for (final x in d.observations)
                  if (x.id == o.id) AiAssetObservation.fromJson(m) else x,
              ],
            );
            d = _syncAiObservationLines(d, prior);
          case 'newReviewPlatform':
            final name = text('name');
            if (name.isEmpty ||
                name.length > 80 ||
                !userContext.contains(name)) {
              throw const FormatException('User platform evidence required');
            }
            if (!_accountGroups.any(
                  (g) =>
                      g.bookId == book &&
                      normalizedCategoryLabel(g.name) ==
                          normalizedCategoryLabel(name),
                ) &&
                !d.groups.any(
                  (g) =>
                      normalizedCategoryLabel(g.name) ==
                      normalizedCategoryLabel(name),
                )) {
              d = d.copy(
                groups: [
                  ...d.groups,
                  AccountGroup(
                    id: _generateId('group'),
                    bookId: book,
                    name: name,
                    sortOrder: accountGroups.length + d.groups.length,
                  ),
                ],
              );
            }
          case 'newReviewAsset':
            final o = d.observations.singleWhere(
              (o) => o.id == text('observationId'),
            );
            if (o.accountId != null ||
                o.platform.isEmpty ||
                (o.platformSource == 'unknown' ||
                    o.platformSource == 'inferred') ||
                o.currency != 'CNY' ||
                o.alternatives.isNotEmpty ||
                o.total ||
                o.excluded ||
                text('explanation').isEmpty) {
              throw const FormatException('Confirm ownership/source first');
            }
            final group = [
              ..._accountGroups,
              ...d.groups,
            ].singleWhere((g) => g.id == text('groupId') && g.bookId == book);
            if (normalizedCategoryLabel(group.name) !=
                normalizedCategoryLabel(o.platform)) {
              throw const FormatException('Wrong platform');
            }
            final id = _generateId('account');
            var name = text('name').isEmpty ? o.name : text('name');
            if (_accounts.any(
              (a) => a.bookId == book && a.name.trim() == name,
            )) {
              name = '${group.name}·$name';
            }
            d = d.copy(
              lines: [
                ...d.lines,
                BalanceLine(
                  id,
                  name,
                  0,
                  o.amount,
                  now,
                  newName: name,
                  groupId: group.id,
                  kind: o.assetClass,
                  reason: args['opening'] == true
                      ? Difference.opening
                      : Difference.pending,
                ),
              ],
              observations: [
                for (final x in d.observations)
                  if (x.id == o.id)
                    AiAssetObservation.fromJson({
                      ...o.toJson(),
                      'accountId': id,
                    })
                  else
                    x,
              ],
            );
          case 'reviewOperation':
          case 'transactionDraft':
            final list = command == 'reviewOperation'
                ? d.operations
                : d.payments;
            final id = text('id').isEmpty
                ? _generateId('operation')
                : text('id');
            final next = [
              for (final op in list)
                if (op.id != id) op,
            ];
            if (action != 'remove') {
              final evidence = text('userEvidence');
              if (evidence.isEmpty || !userContext.contains(evidence)) {
                throw const FormatException(
                  'Missing user authorization evidence. Quote actual user approval of income/expense/transfer/investment or payment recording. Bank ownership or screenshot amounts alone do not authorize a reason; ask the user.',
                );
              }
              var amount = (args['amount'] as num?)?.toDouble();
              if (args['useRemainder'] == true &&
                  command == 'reviewOperation') {
                final line = d.lines.singleWhere(
                  (x) => x.id == text('accountId'),
                );
                final remaining =
                    line.cents -
                    next.fold<int>(0, (sum, op) => sum + op.delta(line.id));
                final type = text('type');
                if (remaining == 0 ||
                    type == 'transfer' ||
                    (remaining > 0) != (type == 'income')) {
                  throw FormatException(
                    'Remainder is $remaining cents; select its actual direction or revise other operations.',
                  );
                }
                amount = remaining.abs() / 100;
              }
              if (amount == null) {
                throw const FormatException('Amount or useRemainder required');
              }
              final op = AiBalanceOperation(
                id: id,
                accountId:
                    command == 'transactionDraft' &&
                        text('type') == 'expense' &&
                        args['investment'] != true
                    ? (_defaultAccountIds[book] ?? text('accountId'))
                    : text('accountId'),
                toAccountId: text('toAccountId').isEmpty
                    ? null
                    : text('toAccountId'),
                type: EntryType.values.byName(text('type')),
                amount: amount,
                day: text('day').isEmpty ? now : text('day'),
                categoryId: text('categoryId').isEmpty
                    ? null
                    : text('categoryId'),
                note: text('note'),
                investment: args['investment'] == true,
                explanation: text('explanation'),
                userEvidence: evidence,
                currencyCode: text('currency').isEmpty
                    ? 'CNY'
                    : text('currency'),
                entryId: command == 'transactionDraft'
                    ? (list.where((p) => p.id == id).firstOrNull?.entryId ??
                          _generateId('entry'))
                    : '',
              );
              if (!CurrencyCatalog.isSupported(op.currencyCode) ||
                  !op.amount.isFinite ||
                  op.amount <= 0 ||
                  op.amount.abs() >= 1e13 ||
                  normalizeCurrencyAmount(op.amount, op.currencyCode) !=
                      op.amount ||
                  command == 'reviewOperation' && op.currencyCode != 'CNY' ||
                  op.explanation.isEmpty ||
                  op.type == EntryType.refund ||
                  DateTime.tryParse(op.day) == null ||
                  op.investment &&
                      (op.type == EntryType.transfer ||
                          op.currencyCode != 'CNY' ||
                          activeBook.baseCurrencyCode != 'CNY') ||
                  op.type == EntryType.transfer &&
                      (op.toAccountId == null ||
                          op.toAccountId == op.accountId)) {
                throw const FormatException('Invalid operation');
              }
              final available = command == 'reviewOperation'
                  ? d.lines.map((x) => x.id).toSet()
                  : _accounts
                        .where((a) => a.bookId == book && !a.hidden)
                        .map((a) => a.id)
                        .toSet();
              if (!available.containsAll(op.accounts)) {
                throw const FormatException(
                  'Account/linked observation missing',
                );
              }
              final cats = List<Category>.of(_categories);
              final probe =
                  command == 'transactionDraft' &&
                      (op.currencyCode != 'CNY' ||
                          activeBook.baseCurrencyCode != 'CNY')
                  ? LedgerEntry(
                      id: op.entryId,
                      bookId: book,
                      type: op.type,
                      amount: op.amount,
                      currencyCode: op.currencyCode,
                      categoryId: op.categoryId ?? '',
                      accountId: op.accountId,
                      toAccountId: op.toAccountId,
                      note: op.note,
                      occurredAt: DateTime.parse(op.day),
                    )
                  : _reviewEntry(op, cats, '', '', '');
              if (probe == null || _reviewDuplicate(probe)) {
                throw const FormatException(
                  'Possible existing transaction or invalid category; query ledger first',
                );
              }
              if ([
                ...next,
                ...(command == 'reviewOperation' ? d.payments : d.operations),
              ].any(
                (x) =>
                    x.accountId == op.accountId &&
                    x.toAccountId == op.toAccountId &&
                    x.type == op.type &&
                    x.amount == op.amount &&
                    x.currencyCode == op.currencyCode &&
                    x.day == op.day &&
                    x.investment == op.investment,
              )) {
                throw const FormatException('Duplicate draft operation');
              }
              next.add(op);
            }
            d = command == 'reviewOperation'
                ? d.copy(operations: next)
                : d.copy(payments: next);
          case 'refreshReview':
            if (args['amountsStillValid'] != true ||
                text('evidence').isEmpty ||
                !userContext.contains(text('evidence'))) {
              throw const FormatException(
                'Ask whether old amounts remain current',
              );
            }
            d = d.copy(
              observations: [
                for (final o in d.observations)
                  AiAssetObservation.fromJson({...o.toJson(), 'day': now}),
              ],
              lines: [
                for (final x in d.lines)
                  BalanceLine(
                    x.id,
                    x.label,
                    x.newName == null
                        ? accountBalance(
                            _accounts.singleWhere((a) => a.id == x.id),
                          )
                        : 0,
                    x.target,
                    now,
                    reason: x.reason,
                    peer: x.peer,
                    newName: x.newName,
                    groupId: x.groupId,
                    kind: x.kind,
                    conflict: x.conflict,
                  ),
              ],
              operations: [
                for (final op in d.operations)
                  AiBalanceOperation.fromJson({...op.toJson(), 'day': now}),
              ],
            );
          default:
            throw const FormatException('Unknown command');
        }
        if (d.lines.length > 150 ||
            d.observations.length > 150 ||
            d.operations.length > 300 ||
            d.payments.length > 50 ||
            d.facts.length > 12000 ||
            d.question.length > 4000) {
          throw const FormatException('Draft too large');
        }
        if (command != 'transactionDraft' &&
            d.hasReview &&
            action != 'cancel') {
          d = d.copy(images: {...d.images, ...imageIds}.toList());
        }
        final ok = await _writeDraft(_encodeDraft(d.lines, state: d));
        if (ok) {
          final saved = balanceDraft;
          result = {
            'ok': true,
            'version': saved?.version ?? '',
            'taskId': saved?.taskId,
            'status': saved?.status,
            'changes': _aiDraftDelta(prior, saved),
            'ready': saved?.ready.map((x) => x.id).toList(),
          };
        }
        return ok;
      } catch (error) {
        logger?.warning('AI draft command rejected', source: 'ai');
        result = {
          'error': error is FormatException
              ? error.message
              : 'Invalid proposal. Read state and ask user if unclear.',
        };
        return false;
      }
    });
    return result;
  }

  Map<String, Object?> _aiDraftDelta(
    BalanceDraft? before,
    BalanceDraft? after,
  ) {
    List<Map<String, Object?>> changed(
      List<Map<String, Object?>> old,
      List<Map<String, Object?>> next,
    ) => next
        .where(
          (n) => !old.any(
            (o) => o['id'] == n['id'] && jsonEncode(o) == jsonEncode(n),
          ),
        )
        .toList();
    return {
      'observations': changed(
        [
          for (final x in before?.observations ?? <AiAssetObservation>[])
            x.toJson(),
        ],
        [
          for (final x in after?.observations ?? <AiAssetObservation>[])
            x.toJson(),
        ],
      ),
      'matchingCandidates': [
        for (final o in after?.observations ?? <AiAssetObservation>[])
          if (o.platform.isNotEmpty &&
              o.platformSource != 'unknown' &&
              o.platformSource != 'inferred')
            {
              'observationId': o.id,
              'candidates': [
                for (final a in _accounts.where(
                  (a) =>
                      a.bookId == activeBook.id &&
                      a.currencyCode == o.currency &&
                      _accountGroups.any(
                        (g) =>
                            g.id == a.groupId &&
                            normalizedCategoryLabel(g.name) ==
                                normalizedCategoryLabel(o.platform),
                      ) &&
                      (o.assetClass == AssetClass.other ||
                          a.assetClass == o.assetClass),
                ))
                  {'id': a.id, 'name': a.name, 'kind': a.assetClass.name},
              ],
            },
      ],
      'operations': changed(
        [
          for (final x in before?.operations ?? <AiBalanceOperation>[])
            x.toJson(),
        ],
        [
          for (final x in after?.operations ?? <AiBalanceOperation>[])
            x.toJson(),
        ],
      ),
      'payments': changed(
        [
          for (final x in before?.payments ?? <AiBalanceOperation>[])
            x.toJson(),
        ],
        [for (final x in after?.payments ?? <AiBalanceOperation>[]) x.toJson()],
      ),
      'lines': [
        for (final x in after?.lines ?? <BalanceLine>[])
          {'id': x.id, 'before': x.before, 'target': x.target},
      ],
    };
  }

  bool _aiAmount(double n, {bool signed = false}) =>
      n.isFinite &&
      n.abs() < 1e13 &&
      (signed || n > 0) &&
      normalizeCurrencyAmount(n, 'CNY') == n;

  BalanceDraft _syncAiObservationLines(BalanceDraft d, BalanceDraft? previous) {
    final oldIds = [
      ...d.observations,
      ...?previous?.observations,
    ].where((o) => o.accountId != null).map((o) => o.accountId!).toSet();
    final lines = [
      for (final x in d.lines)
        if (!oldIds.contains(x.id)) x,
    ];
    for (final o in d.observations.where(
      (o) => o.accountId != null && !o.excluded,
    )) {
      final a = _accounts
          .where((a) => a.id == o.accountId && a.bookId == d.book)
          .firstOrNull;
      if (a == null) {
        final old = d.lines
            .where((x) => x.id == o.accountId && x.newName != null)
            .firstOrNull;
        if (old != null) lines.add(old);
        continue;
      }
      final prior = lines.where((x) => x.id == a.id).firstOrNull;
      final label = AssetReview(this).label(a);
      final before = accountBalance(a);
      if (prior != null) lines.remove(prior);
      lines.add(
        BalanceLine(
          a.id,
          label,
          before,
          o.amount,
          o.day,
          conflict:
              o.alternatives.firstOrNull ??
              (prior != null && prior.target != o.amount ? prior.target : null),
          reason: before == o.amount ? Difference.matched : Difference.pending,
        ),
      );
    }
    return d.copy(
      lines: lines,
      operations: d.operations
          .where(
            (op) => lines.map((x) => x.id).toSet().containsAll(op.accounts),
          )
          .toList(),
    );
  }

  LedgerEntry? _reviewEntry(
    AiBalanceOperation op,
    List<Category> cats,
    String note,
    String other,
    String investment,
  ) {
    if (!_aiAmount(op.amount) || op.type == EntryType.refund) return null;
    final type = op.type;
    Category? cat;
    if (op.categoryId != null) {
      cat = cats
          .where(
            (c) =>
                c.id == op.categoryId &&
                c.bookId == activeBook.id &&
                c.type == type &&
                !c.isBalanceAdjust,
          )
          .firstOrNull;
      if (cat == null) return null;
    } else {
      final label = op.investment ? investment : other;
      cat = cats
          .where(
            (c) =>
                c.bookId == activeBook.id &&
                c.type == type &&
                !c.isBalanceAdjust &&
                (type == EntryType.transfer
                    ? c.key == 'transfer_out'
                    : normalizedCategoryLabel(c.label) ==
                          normalizedCategoryLabel(label)),
          )
          .firstOrNull;
      if (cat == null && label.isNotEmpty && type != EntryType.transfer) {
        cat = Category(
          id: _generateId('category'),
          bookId: activeBook.id,
          label: label,
          type: type,
          iconCode: 'wallet',
        );
        cats.add(cat);
      }
      // During proposal validation an absent fallback category is created at confirmation.
      if (cat == null && type == EntryType.transfer) return null;
    }
    final entry = LedgerEntry(
      id: op.entryId.isEmpty ? _generateId('entry') : op.entryId,
      bookId: activeBook.id,
      type: type,
      amount: op.amount,
      categoryId: cat?.id ?? '',
      accountId: op.accountId,
      toAccountId: op.toAccountId,
      note: op.note.isEmpty ? (op.investment ? investment : note) : op.note,
      occurredAt: DateTime.parse(op.day),
      investmentMark: op.investment,
      excludedFromBudget: op.investment,
    );
    return _validEntryCurrencyAmounts(entry, activeBook) ? entry : null;
  }

  bool _reviewDuplicate(LedgerEntry e) => _entries.any(
    (x) =>
        x.bookId == e.bookId &&
        x.accountId == e.accountId &&
        x.toAccountId == e.toAccountId &&
        x.type == e.type &&
        x.currencyCode == e.currencyCode &&
        x.investmentMark == e.investmentMark &&
        (x.amount * 100).round() == (e.amount * 100).round() &&
        reviewDay(x.occurredAt) == reviewDay(e.occurredAt),
  );

  Future<bool> confirmAiPayment(
    String version,
    String id, {
    required String note,
    required String other,
    required String investment,
  }) => _draftQueue(() async {
    final d = balanceDraft;
    if (d == null || d.version != version) return false;
    final op = d.payments.where((op) => op.id == id).firstOrNull;
    if (op == null ||
        op.currencyCode != 'CNY' ||
        activeBook.baseCurrencyCode != 'CNY' ||
        !_accounts
            .where((a) => a.bookId == d.book && a.currencyCode == 'CNY')
            .map((a) => a.id)
            .toSet()
            .containsAll(op.accounts)) {
      return false;
    }
    final cats = List<Category>.of(_categories);
    var e = _reviewEntry(op, cats, note, other, investment);
    if (e != null && !op.investment) {
      final payment = _expensePaymentEntry(e);
      if (payment == null ||
          payment.accountId != op.accountId ||
          payment.accountAmount != e.accountAmount) {
        return false;
      }
      e = payment;
    }
    if (e == null || e.categoryId.isEmpty || _reviewDuplicate(e)) return false;
    final remaining = d.copy(
      payments: d.payments.where((p) => p.id != id).toList(),
    );
    return _writeDraft(
      _encodeDraft(d.lines, state: remaining),
      batch: _ledgerDataSnapshot(
        entries: [e, ..._entries]..sort(_compareEntriesLatestFirst),
        categories: cats,
      ),
    );
  });
  bool aiPaymentWasSaved(AiBalanceOperation op) =>
      op.entryId.isNotEmpty && _entries.any((e) => e.id == op.entryId);

  /// The ordinary entry editor keeps its established multi-currency and attachment
  /// save path. Its stable entry ID is the durable payment completion marker.
  Future<void> clearSavedAiPayments() async {
    await _draftQueue(() async {
      if (_draftJson == null) return true;
      final m = jsonDecode(_draftJson!) as Map<String, dynamic>;
      final payments = m['payments'] as List? ?? [];
      final remaining = payments
          .where(
            (p) => !_entries.any(
              (e) => e.id == (p as Map)['entryId'] && e.bookId == m['book'],
            ),
          )
          .toList();
      if (remaining.length == payments.length) return true;
      m['payments'] = remaining;
      m['version'] = '${m['version']}-completed';
      final empty =
          (m['taskId'] as String? ?? '').isEmpty &&
          (m['lines'] as List).isEmpty &&
          remaining.isEmpty;
      return _writeDraft(empty ? null : jsonEncode(m));
    });
  }
}
