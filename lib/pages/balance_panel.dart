import 'package:flutter/material.dart';
import '../app/ai/ai_entry_parser.dart';
import '../app/common_widgets.dart';
import '../app/currency_math.dart';
import '../app/feedback.dart';
import '../app/models.dart' show AssetClass, EntryType;
import '../app/veri_fin_controller.dart';
import '../l10n/app_localizations.dart';
import 'sheets.dart';
import 'entry_detail_page.dart';

List<BalanceLine>? applyExplanation(BalanceDraft draft, String reply) {
  final changes = extractJsonObject(reply)?['changes'];
  if (changes is! List || changes.isEmpty) return null;
  final used = <int>{};
  var current = draft;
  for (final patch in changes) {
    if (patch is! Map) return null;
    final index = patch['index'];
    if (index is! int ||
        index < 0 ||
        index >= current.lines.length ||
        !used.add(index)) {
      return null;
    }
    final x = current.lines[index];
    final reason = Difference.values
        .where((v) => v.name == patch['reason'])
        .firstOrNull;
    if (x.conflict != null ||
        x.newName != null ||
        x.cents == 0 ||
        reason == null) {
      return null;
    }
    BalanceLine? other;
    if (reason == Difference.transfer) {
      final peer = patch['peer'];
      if (peer is! int ||
          peer < 0 ||
          peer >= current.lines.length ||
          !used.add(peer)) {
        return null;
      }
      other = current.lines[peer];
      if (!current.peers(x).contains(other)) return null;
    } else if (reason != Difference.investment &&
        reason != Difference.pending &&
        reason != (x.cents > 0 ? Difference.income : Difference.expense)) {
      return null;
    }
    current = BalanceDraft(
      draft.version,
      draft.book,
      current.change(x, reason, peer: other),
    );
  }
  return current.lines;
}

class BalancePanel extends StatelessWidget {
  const BalancePanel({
    super.key,
    required this.controller,
    required this.disabled,
    this.history,
  });
  final VeriFinController controller;
  final bool disabled;
  final Widget? history;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final draft = c.balanceDraft!;
    final r = AssetReview(c);
    final l = AppLocalizations.of(context);
    final eligible = confirmableBalanceLines(draft, r, DateTime.now());
    final groups = {...r.groups, for (final g in draft.groups) g.id: g.name};
    String money(double value) =>
        formatUserMoney(value, 'CNY', forceUnit: true);
    bool stale(BalanceLine x) =>
        x.day != reviewDay(r.month) ||
        x.newName == null &&
            (r.balances[x.id] != x.before ||
                !r.accounts.any((a) => a.id == x.id && r.label(a) == x.label));
    Future<void> update(List<BalanceLine> lines) async {
      if (!await c.saveLines(r, draft, lines) && context.mounted) {
        await VeriFeedbackHost.of(
          context,
        ).showMessage(message: l.snapshotAiError);
      }
    }

    Future<void> edit(BalanceLine x) async {
      final amount = await showNumberPadSheet(
        context,
        title: x.label,
        initialAmount: x.target,
        currencyCode: 'CNY',
        allowNegative: true,
        allowZero: true,
      );
      if (amount != null && context.mounted) {
        await update(draft.change(x, Difference.pending, amount: amount));
      }
    }

    Widget option(
      BalanceLine x,
      Difference reason,
      String title, {
      BalanceLine? peer,
    }) => ChoiceChip(
      label: Text(title),
      selected: x.reason == reason && peer?.id == x.peer,
      onSelected: (on) => update(
        draft.change(
          x,
          on ? reason : Difference.pending,
          peer: on ? peer : null,
        ),
      ),
    );
    void classify(BalanceLine x, String? group, AssetClass kind) {
      update([
        for (final y in draft.lines)
          if (x.id == y.id) x.classify(group, kind) else y,
      ]);
    }

    Widget item(BalanceLine x) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: VeriCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    x.label,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                if (!eligible.any((ready) => ready.id == x.id))
                  Text(l.draftPending),
                IconButton(
                  tooltip: l.draftExclude,
                  onPressed: () =>
                      update(draft.change(x, Difference.pending, drop: true)),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            TextButton(
              onPressed: () => edit(x),
              child: Text(
                '${money(x.before)} → ${money(x.target)}  (${x.cents > 0 ? "+" : ""}${money(x.cents / 100)})',
              ),
            ),
            if (stale(x))
              Text(l.draftStale)
            else if (x.conflict != null)
              Text('${l.draftConflict} · ${money(x.conflict!)}')
            else if (x.newName != null)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DropdownButton<String>(
                    isExpanded: true,
                    value: groups.containsKey(x.groupId) ? x.groupId : '',
                    items: [
                      DropdownMenuItem(
                        value: '',
                        child: Text(l.assetsUngrouped),
                      ),
                      for (final g in groups.entries)
                        DropdownMenuItem(value: g.key, child: Text(g.value)),
                    ],
                    onChanged: (v) => classify(x, v == '' ? null : v, x.kind),
                  ),
                  DropdownButton<AssetClass>(
                    isExpanded: true,
                    value: x.kind,
                    items: [
                      for (final kind in AssetClass.values)
                        if (kind != AssetClass.foreignDemandDeposit &&
                            kind != AssetClass.foreignFixedDeposit)
                          DropdownMenuItem(
                            value: kind,
                            child: Text(kind.label(l)),
                          ),
                    ],
                    onChanged: (v) => classify(x, x.groupId, v ?? x.kind),
                  ),
                  option(x, Difference.opening, l.draftOpen),
                ],
              )
            else if (x.cents == 0)
              Text(l.draftSame)
            else if (draft.operations.any((op) => op.accounts.contains(x.id)))
              Text(l.aiDraftEditChat)
            else
              Wrap(
                spacing: 6,
                children: [
                  x.cents > 0
                      ? option(
                          x,
                          Difference.income,
                          '${l.entryTypeIncome} · ${l.draftMisc}',
                        )
                      : option(
                          x,
                          Difference.expense,
                          '${l.entryTypeExpense} · ${l.draftMisc}',
                        ),
                  option(x, Difference.investment, l.draftMark),
                  for (final y in draft.peers(x))
                    option(
                      x,
                      Difference.transfer,
                      '${l.entryTypeTransfer} · ${y.label}',
                      peer: y,
                    ),
                ],
              ),
          ],
        ),
      ),
    );
    // This card shares the conversation scroll; it does not replace chat history.
    return AbsorbPointer(
      absorbing: disabled,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (draft.hasReview) ...[
            Text(
              '${l.snapshotAiReview} · ${l.dateYearMonthDay(r.month)}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (draft.status == 'paused') Text(l.aiDraftPaused),
            if (draft.status == 'revoked') Text(l.aiDraftRevoked),
            if (draft.question.isNotEmpty) Text(draft.question),
            Text(l.draftPartial),
            for (final o in draft.observations.where((o) => !o.excluded))
              ListTile(
                dense: true,
                title: Text('${o.platform} ${o.name}'.trim()),
                subtitle: Text(
                  '${o.accountId == null ? l.aiDraftUnmatched : o.evidence} · ${l.dateYearMonthDay(DateTime.parse(o.day))}',
                ),
                trailing: Text(
                  formatUserMoney(o.amount, o.currency, forceUnit: true),
                ),
              ),
            for (final x in draft.lines) item(x),
            if (draft.operations.isNotEmpty)
              Text(
                l.aiDraftOperations,
                style: Theme.of(context).textTheme.titleSmall,
              ),
            for (final op in draft.operations)
              ListTile(
                dense: true,
                title: Text(
                  '${op.investment ? l.draftMark : op.type.label(l)} · ${op.explanation}',
                ),
                subtitle: Text(
                  '${c.accounts.where((a) => a.id == op.accountId).firstOrNull?.name ?? op.accountId}'
                  '${op.toAccountId == null ? '' : ' → ${c.accounts.where((a) => a.id == op.toAccountId).firstOrNull?.name ?? op.toAccountId}'}'
                  ' · ${l.dateYearMonthDay(DateTime.parse(op.day))}'
                  ' · ${op.categoryId == null ? (op.investment
                            ? l.draftMark
                            : op.type == EntryType.transfer
                            ? l.entryTypeTransfer
                            : l.draftMisc) : c.categories.where((x) => x.id == op.categoryId).firstOrNull?.label ?? ''}',
                ),
                trailing: Text(money(op.amount)),
              ),
          ],
          for (final op in draft.payments)
            VeriCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    l.aiDraftPayment,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  Text(
                    '${op.type.label(l)} · ${formatUserMoney(op.amount, op.currencyCode, forceUnit: true)}',
                  ),
                  Text(
                    '${c.accounts.where((a) => a.id == op.accountId).firstOrNull?.name ?? op.accountId}'
                    ' · ${l.dateYearMonthDay(DateTime.parse(op.day))}',
                  ),
                  Text(op.note.isEmpty ? l.draftNote : op.note),
                  Text(
                    c.categories
                            .where((x) => x.id == op.categoryId)
                            .firstOrNull
                            ?.label ??
                        l.draftMisc,
                  ),
                  FilledButton(
                    onPressed: () async {
                      if (c.aiPaymentWasSaved(op)) {
                        await c.clearSavedAiPayments();
                        return;
                      }
                      final account = c.accounts
                          .where((a) => a.id == op.accountId)
                          .firstOrNull;
                      if (op.currencyCode != 'CNY' ||
                          account?.currencyCode != 'CNY' ||
                          c.activeBook.baseCurrencyCode != 'CNY') {
                        await Navigator.of(context).push<void>(
                          MaterialPageRoute<void>(
                            builder: (_) => EntryDetailPage(
                              initialAmount: op.amount,
                              initialEntryId: op.entryId,
                              initialAccountId: op.accountId,
                              initialDraft: AiEntryDraft(
                                type: op.type,
                                amount: op.amount,
                                currencyCode: op.currencyCode,
                                categoryId: op.categoryId ?? '',
                                accountId: op.accountId,
                                toAccountId: op.toAccountId,
                                note: op.note,
                                occurredAt: DateTime.parse(op.day),
                              ),
                            ),
                          ),
                        );
                        await c.clearSavedAiPayments();
                        return;
                      }
                      final ok = await c.confirmAiPayment(
                        draft.version,
                        op.id,
                        note: l.draftNote,
                        other: l.draftMisc,
                        investment: l.draftMark,
                      );
                      if (context.mounted) {
                        await VeriFeedbackHost.of(context).showMessage(
                          message: ok ? l.draftSaved : l.snapshotAiError,
                        );
                      }
                    },
                    child: Text(l.commonSave),
                  ),
                ],
              ),
            ),
          if (draft.hasReview)
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                TextButton(
                  onPressed: () async {
                    if (await showConfirmDialog(
                          context,
                          title: l.commonCancel,
                          message: l.draftCancel,
                          confirmLabel: l.commonConfirm,
                        ) &&
                        context.mounted) {
                      await update([]);
                    }
                  },
                  child: Text(l.commonCancel),
                ),
                Text(
                  '${l.draftCount} ${eligible.length}/${draft.lines.length}',
                ),
                FilledButton(
                  onPressed: eligible.isEmpty
                      ? null
                      : () async {
                          final ok = await c.commitLines(
                            r,
                            draft,
                            note: l.draftNote,
                            investment: l.draftMark,
                            other: l.draftMisc,
                          );
                          if (context.mounted) {
                            await VeriFeedbackHost.of(context).showMessage(
                              message: ok
                                  ? (c.balanceDraft == null
                                        ? l.snapshotAiDone
                                        : l.draftSaved)
                                  : l.snapshotAiError,
                            );
                          }
                        },
                  child: Text(l.snapshotAiApply),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
