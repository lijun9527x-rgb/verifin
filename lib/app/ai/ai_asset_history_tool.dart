import 'dart:convert';

import 'ai_query_tool.dart';
import 'ai_tool_schema.dart';

/// Account-scoped evidence, including older entries and frozen snapshot details.
/// The source remains the immutable ledger snapshot used by all query tools.
class AiAssetHistoryTool extends AiQueryTool {
  const AiAssetHistoryTool();
  @override
  String get name => 'assetHistory';
  @override
  String get description =>
      '按资产稳定 ID 查询相关流水和已保存月度快照明细，用于分析差额和检查漏记/重复。可分页读取较早流水，不推测原因。';
  @override
  AiToolSchema get schema => const AiToolSchema(
    properties: {
      'accountId': AiToolParameter(
        type: AiToolParameterType.string,
        description: '当前账本资产 ID',
      ),
      'offset': AiToolParameter(
        type: AiToolParameterType.integer,
        description: '流水分页起点，默认0',
        minimum: 0,
      ),
      'limit': AiToolParameter(
        type: AiToolParameterType.integer,
        description: '流水条数，默认30',
        minimum: 1,
        maximum: 100,
      ),
    },
    required: {'accountId'},
  );
  @override
  AiToolResult run(AiToolContext ctx, Map<String, Object?> args) {
    final id = args['accountId'] as String? ?? '';
    final account = ctx.ledger.accountById(id);
    if (account == null) {
      return const AiToolResult(
        summary: 'Unknown account in selected book.',
        succeeded: false,
      );
    }
    final entries = ctx.ledger.reconciliationEntries
        .where((e) => e.accountId == id || e.toAccountId == id)
        .toList();
    final offset = (args['offset'] as num?)?.toInt() ?? 0;
    final limit = (args['limit'] as num?)?.toInt() ?? 30;
    return AiToolResult(
      summary: jsonEncode({
        'accountId': id,
        'name': account.name,
        'currency': account.currencyCode,
        'balance': ctx.balanceOf(account),
        'entryCount': entries.length,
        'entries': [
          for (final e in entries.skip(offset).take(limit))
            {
              'id': e.id,
              'type': e.type.name,
              'accountId': e.accountId,
              'toAccountId': e.toAccountId,
              'amount': e.amount,
              'accountAmount': e.accountAmount,
              'toAccountAmount': e.toAccountAmount,
              'currency': e.currencyCode,
              'day': e.occurredAt.toIso8601String(),
              'investment': e.investmentMark,
              'categoryId': e.categoryId,
              'note': e.note,
            },
        ],
        'snapshots': [
          for (final s in ctx.ledger.assetSnapshots)
            for (final h in s.holdings.where((h) => h.accountId == id))
              {
                'month': s.month.toIso8601String(),
                'recordedAt': s.recordedAt.toIso8601String(),
                'balance': h.balance,
                'baseBalance': h.baseBalance,
                'currency': h.currencyCode,
                'platform': h.bankName,
                'name': h.name,
              },
        ],
      }),
    );
  }
}
