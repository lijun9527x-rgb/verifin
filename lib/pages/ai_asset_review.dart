import 'dart:typed_data';

import 'package:flutter/material.dart';
import '../app/ai/ai_snapshot.dart';
import '../app/ai/ai_entry_parser.dart';
import '../app/common_widgets.dart';
import '../app/currency_math.dart';
import '../app/feedback.dart';
import '../app/veri_fin_controller.dart';
import '../app/veri_fin_scope.dart';
import '../l10n/app_localizations.dart';
import 'capture_entry.dart';
import 'sheets.dart';

Future<bool> reviewAssetImages(
  BuildContext context,
  List<Uint8List> images,
  String text,
) async {
  final c = VeriFinScope.of(context);
  final r = AssetReview(c);
  final l = AppLocalizations.of(context);
  final settings = c.aiSettings;
  final prior = c.balanceDraft;
  if (c.draftBook != null && prior == null ||
      r.book.baseCurrencyCode != 'CNY') {
    await VeriFeedbackHost.of(context).showMessage(
      message: prior == null && c.draftBook != null
          ? l.snapshotAiBook
          : l.draftCurrency,
    );
    return false;
  }
  final send = await showConfirmDialog(
    context,
    title: l.snapshotAiSend,
    message:
        '${l.draftPrivacy}\n\n${settings.model} · ${Uri.tryParse(settings.baseUrl)?.host ?? ""}',
    confirmLabel: l.snapshotAiSend,
  );
  if (!send || !context.mounted || !r.current(c) || settings != c.aiSettings) {
    return false;
  }
  var payment = false;
  final rows = await runCaptureParse(
    context,
    () async {
      final reply = await readAiImages(
        settings,
        images,
        assetImagePrompt(r),
        text,
      );
      payment =
          images.length == 1 &&
          extractJsonObject(reply)?['transaction'] == true;
      return parseAssetChanges(reply, r, keepConflicts: true);
    },
    progress: l.snapshotAiReading,
    fallbackError: l.snapshotAiError,
  );
  if (rows == null || !context.mounted) return false;
  if (!r.current(c) || settings != c.aiSettings) return false;
  if (payment) {
    if (prior != null) {
      await VeriFeedbackHost.of(context).showMessage(message: l.draftPayment);
      return false;
    }
    return confirmPaymentImage(context, images);
  }
  if (rows.isEmpty) {
    await VeriFeedbackHost.of(context).showMessage(message: l.snapshotAiEmpty);
    return false;
  }
  if (rows.any((x) => x.currency != 'CNY')) {
    await VeriFeedbackHost.of(context).showMessage(message: l.draftCurrency);
    return false;
  }
  final ok = await c.addObservations(r, prior, rows);
  if (!ok && context.mounted) {
    await VeriFeedbackHost.of(context).showMessage(message: l.snapshotAiError);
  }
  return ok;
}

class AssetReviewPage extends StatefulWidget {
  const AssetReviewPage({
    super.key,
    required this.review,
    required this.changes,
  });
  final AssetReview review;
  final List<AssetChange> changes;
  @override
  State<AssetReviewPage> createState() => _AssetReviewPageState();
}

class _AssetReviewPageState extends State<AssetReviewPage> {
  late final rows = List.of(widget.changes);
  late final selected = {
    for (var i = 0; i < rows.length; i++)
      if (rows[i].accountId != null) i,
  };
  String get code => widget.review.book.baseCurrencyCode;

  Future<void> edit(int i, bool base) async {
    final a = rows[i];
    final value = await showNumberPadSheet(
      context,
      title: base ? code : a.name,
      initialAmount: base ? a.base : a.amount,
      currencyCode: base ? code : a.currency,
      allowNegative: true,
      allowZero: true,
    );
    if (value == null || !mounted) return;
    setState(() {
      rows[i] = AssetChange(
        accountId: a.accountId,
        name: a.name,
        currency: a.currency,
        amount: base ? a.amount : value,
        base: base ? value : a.base,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final r = widget.review;
    final canApply =
        selected.isNotEmpty &&
        selected.every((i) => rows[i].currency == code || rows[i].base != null);
    return Scaffold(
      body: SafeArea(
        child: VeriPage(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                VeriHeader(
                  title: l.snapshotAiReview,
                  subtitle: '${r.book.name} · ${l.yearMonth(r.month)}',
                  showBack: true,
                ),
                const SizedBox(height: 12),
                Text(l.snapshotAiNote),
                Expanded(
                  child: ListView.builder(
                    itemCount: rows.length,
                    itemBuilder: (context, i) {
                      final a = rows[i];
                      final old = r.balances[a.accountId];
                      final before = old == null
                          ? l.snapshotAiNew
                          : formatUserMoney(old, a.currency, forceUnit: true);
                      return Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: VeriCard(
                          child: Material(
                            type: MaterialType.transparency,
                            child: Column(
                              children: [
                                CheckboxListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(a.name),
                                  value: selected.contains(i),
                                  onChanged: (v) => setState(() {
                                    if (v == true) {
                                      selected.add(i);
                                    } else {
                                      selected.remove(i);
                                    }
                                  }),
                                ),
                                ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(
                                    '$before → ${formatUserMoney(a.amount, a.currency, forceUnit: true)}',
                                  ),
                                  trailing: const Icon(Icons.edit_outlined),
                                  onTap: () => edit(i, false),
                                ),
                                if (a.currency != code)
                                  ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    title: Text(
                                      a.base == null
                                          ? l.snapshotAiNoBase
                                          : formatUserMoney(
                                              a.base!,
                                              code,
                                              forceUnit: true,
                                            ),
                                    ),
                                    trailing: const Icon(Icons.edit_outlined),
                                    onTap: () => edit(i, true),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                FilledButton(
                  onPressed: canApply
                      ? () => Navigator.pop(context, [
                          for (final i in selected) rows[i],
                        ])
                      : null,
                  child: Text('${l.snapshotAiApply} · ${selected.length}'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> showAssetHistory(BuildContext context) async {
  final c = VeriFinScope.of(context);
  final r = AssetReview(c);
  final l = AppLocalizations.of(context);
  final history = [
    for (final month in c.assetSnapshots) ...month.reconciliations,
  ]..sort((a, b) => a['time'].toString().compareTo(b['time'].toString()));
  final undo = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(l.snapshotAiHistory),
      scrollable: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final month in c.assetSnapshots.where(
            (m) => m.reconciliations.isNotEmpty,
          ))
            Text(
              '${l.yearMonth(month.month)} · ${l.draftMark} ${formatUserMoney(c.investmentTotal(month.month), "CNY", forceUnit: true)}',
            ),
          if (history.isEmpty) Text(l.snapshotAiNoHistory),
          for (final batch in history.reversed) ...[
            Text(
              batch['time'].toString().replaceFirst('T', ' ').split('.').first,
              style: Theme.of(d).textTheme.titleSmall,
            ),
            if (batch['items'] is List)
              for (final row
                  in (batch['items'] as List).whereType<Map<String, dynamic>>())
                Text(
                  '${row["name"]} · ${row["currency"]}\n${row["before"]} → ${row["after"]}',
                ),
            const Divider(),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(d),
          child: Text(l.commonCancel),
        ),
        if (r.previous?.undoState != null)
          FilledButton(
            onPressed: () => Navigator.pop(d, true),
            child: Text(l.snapshotAiUndo),
          ),
      ],
    ),
  );
  if (undo != true || !context.mounted) return;
  if (!await showConfirmDialog(
        context,
        title: l.snapshotAiUndo,
        message: l.snapshotAiUndoHint,
      ) ||
      !context.mounted) {
    return;
  }
  final ok = await runCaptureParse(
    context,
    () => c.undoAssetReview(r),
    progress: l.snapshotAiUndo,
    fallbackError: l.snapshotAiError,
  );
  if (context.mounted) {
    await VeriFeedbackHost.of(context).showMessage(
      message: ok == true ? l.snapshotAiReverted : l.snapshotAiError,
    );
  }
}
