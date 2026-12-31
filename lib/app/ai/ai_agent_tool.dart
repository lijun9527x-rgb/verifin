import 'dart:async';

import 'ai_query_tool.dart';
import 'ai_tool_schema.dart';

/// Shared protocol only. Query implementations remain synchronous and read-only;
/// draft implementations receive a separate, restricted asynchronous port.
abstract class AiAgentTool {
  const AiAgentTool();
  String get name;
  String get description;
  AiToolSchema get schema;
  FutureOr<AiToolResult> run(AiToolContext context, Map<String, Object?> args);

  Map<String, Object?> toNativeDefinition() => {
    'type': 'function',
    'function': {
      'name': name,
      'description': description,
      'parameters': schema.toJsonSchema(),
    },
  };
}
