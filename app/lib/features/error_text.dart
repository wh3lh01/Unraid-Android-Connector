import '../core/agent_client.dart';
import '../l10n/l10n.dart';

String describeError(AppLocalizations l10n, Object error) => switch (error) {
  AgentException(isUnauthorized: true) => l10n.errorUnauthorized,
  AgentException(statusCode: 429) => l10n.errorTooManyAttempts,
  AgentException(:final statusCode) => l10n.errorStatus(statusCode),
  _ => l10n.errorUnreachable,
};
