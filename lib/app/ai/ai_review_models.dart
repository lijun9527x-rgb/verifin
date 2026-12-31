import '../models.dart';

/// Screenshot facts survive follow-up questions; they are never instructions.
class AiAssetObservation {
  const AiAssetObservation({
    required this.id,
    required this.name,
    required this.amount,
    required this.day,
    this.platform = '',
    this.platformSource = 'unknown',
    this.evidence = '',
    this.imageId = '',
    this.currency = 'CNY',
    this.assetClass = AssetClass.other,
    this.accountId,
    this.parentId = '',
    this.total = false,
    this.excluded = false,
    this.alternatives = const [],
  });
  final String id, name, day, platform, platformSource, evidence, imageId;
  final String currency, parentId;
  final double amount;
  final AssetClass assetClass;
  final String? accountId;
  final bool total, excluded;
  final List<double> alternatives;
  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'amount': amount,
    'day': day,
    'platform': platform,
    'platformSource': platformSource,
    'evidence': evidence,
    'imageId': imageId,
    'currency': currency,
    'kind': assetClass.name,
    'accountId': accountId,
    'parentId': parentId,
    'total': total,
    'excluded': excluded,
    'alternatives': alternatives,
  };
  factory AiAssetObservation.fromJson(Map<String, Object?> m) =>
      AiAssetObservation(
        id: m['id'] as String,
        name: m['name'] as String,
        amount: (m['amount'] as num).toDouble(),
        day: m['day'] as String,
        platform: m['platform'] as String? ?? '',
        platformSource: m['platformSource'] as String? ?? 'unknown',
        evidence: m['evidence'] as String? ?? '',
        imageId: m['imageId'] as String? ?? '',
        currency: m['currency'] as String? ?? 'CNY',
        assetClass: AssetClass.fromStorage(m['kind'] as String?),
        accountId: m['accountId'] as String?,
        parentId: m['parentId'] as String? ?? '',
        total: m['total'] == true,
        excluded: m['excluded'] == true,
        alternatives: [
          for (final n in m['alternatives'] as List? ?? [])
            (n as num).toDouble(),
        ],
      );
}

/// Stable operation id: later corrections replace this operation, never append it.
class AiBalanceOperation {
  const AiBalanceOperation({
    required this.id,
    required this.accountId,
    required this.type,
    required this.amount,
    required this.day,
    this.toAccountId,
    this.categoryId,
    this.note = '',
    this.investment = false,
    this.explanation = '',
    this.userEvidence = '',
    this.currencyCode = 'CNY',
    this.entryId = '',
  });
  final String id,
      accountId,
      day,
      note,
      explanation,
      userEvidence,
      currencyCode,
      entryId;
  final String? toAccountId, categoryId;
  final EntryType type;
  final double amount;
  final bool investment;
  int delta(String id) =>
      (id == accountId
          ? type == EntryType.income
                ? 1
                : -1
          : type == EntryType.transfer && id == toAccountId
          ? 1
          : 0) *
      (amount * 100).round();
  Set<String> get accounts => {accountId, ?toAccountId};
  Map<String, Object?> toJson() => {
    'id': id,
    'accountId': accountId,
    'toAccountId': toAccountId,
    'type': type.name,
    'amount': amount,
    'day': day,
    'categoryId': categoryId,
    'note': note,
    'investment': investment,
    'explanation': explanation,
    'userEvidence': userEvidence,
    'currency': currencyCode,
    'entryId': entryId,
  };
  factory AiBalanceOperation.fromJson(Map<String, Object?> m) =>
      AiBalanceOperation(
        id: m['id'] as String,
        accountId: m['accountId'] as String,
        toAccountId: m['toAccountId'] as String?,
        type: EntryType.values.byName(m['type'] as String),
        amount: (m['amount'] as num).toDouble(),
        day: m['day'] as String,
        categoryId: m['categoryId'] as String?,
        note: m['note'] as String? ?? '',
        investment: m['investment'] == true,
        explanation: m['explanation'] as String? ?? '',
        userEvidence: m['userEvidence'] as String? ?? '',
        currencyCode: m['currency'] as String? ?? 'CNY',
        entryId: m['entryId'] as String? ?? '',
      );
}
