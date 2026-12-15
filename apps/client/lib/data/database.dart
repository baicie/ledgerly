import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import 'tables.dart';

part 'database.g.dart';

@DriftDatabase(
  tables: [
    Books,
    Accounts,
    Transactions,
    TransactionEntries,
    PendingMutations,
    SyncStates,
    SyncConflicts,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? _open());

  AppDatabase.forTesting(super.executor);

  static QueryExecutor _open() {
    return driftDatabase(
      name: 'ledgerly',
      web: DriftWebOptions(
        sqlite3Wasm: Uri.parse('sqlite3.wasm'),
        driftWorker: Uri.parse('drift_worker.js'),
      ),
    );
  }

  @override
  int get schemaVersion => 17;

  static const aiInsightsTableDdl = '''
CREATE TABLE IF NOT EXISTS ai_insights (
  id TEXT NOT NULL PRIMARY KEY,
  book_id TEXT NOT NULL,
  kind TEXT NOT NULL,
  period_key TEXT NOT NULL,
  period_start INTEGER NOT NULL,
  period_end INTEGER NOT NULL,
  model TEXT NOT NULL,
  prompt_version TEXT NOT NULL,
  input_hash TEXT NOT NULL,
  status TEXT NOT NULL,
  headline TEXT,
  body_json TEXT NOT NULL,
  prompt_tokens INTEGER,
  completion_tokens INTEGER,
  generated_at INTEGER NOT NULL
);
''';

  static const localBudgetsTableDdl = '''
CREATE TABLE IF NOT EXISTS local_budgets (
  id TEXT NOT NULL PRIMARY KEY,
  book_id TEXT NOT NULL,
  name TEXT NOT NULL,
  amount_minor TEXT NOT NULL,
  category_account_id TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
''';

  static const localRecurringTableDdl = '''
CREATE TABLE IF NOT EXISTS local_recurring_rules (
  id TEXT NOT NULL PRIMARY KEY,
  book_id TEXT NOT NULL,
  name TEXT NOT NULL,
  kind TEXT NOT NULL,
  amount_minor TEXT NOT NULL,
  category_account_id TEXT NOT NULL,
  account_id TEXT NOT NULL,
  day_of_month INTEGER NOT NULL,
  next_run_date TEXT NOT NULL,
  active INTEGER NOT NULL,
  created_at INTEGER NOT NULL
);
''';

  static const localAttachmentsTableDdl = '''
CREATE TABLE IF NOT EXISTS local_attachments (
  id TEXT NOT NULL PRIMARY KEY,
  book_id TEXT NOT NULL,
  transaction_id TEXT NOT NULL,
  file_name TEXT NOT NULL,
  mime TEXT NOT NULL,
  relative_path TEXT NOT NULL,
  cloud_upload_status TEXT NOT NULL DEFAULT 'local',
  remote_attachment_id TEXT,
  remote_object_key TEXT,
  remote_upload_error TEXT,
  retry_attempt_count INTEGER NOT NULL DEFAULT 0,
  next_retry_at INTEGER,
  remote_upload_mode TEXT,
  remote_part_size_bytes INTEGER,
  created_at INTEGER NOT NULL
);
''';

  static const localAttachmentsTableLegacyDdl = '''
CREATE TABLE IF NOT EXISTS local_attachments (
  id TEXT NOT NULL PRIMARY KEY,
  book_id TEXT NOT NULL,
  transaction_id TEXT NOT NULL,
  file_name TEXT NOT NULL,
  mime TEXT NOT NULL,
  relative_path TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
''';

  static const aiConversationsTableDdl = '''
CREATE TABLE IF NOT EXISTS ai_conversations (
  id TEXT NOT NULL PRIMARY KEY,
  book_id TEXT NOT NULL,
  title TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  archived_at INTEGER
);
''';

  static const aiMessagesTableDdl = '''
CREATE TABLE IF NOT EXISTS ai_messages (
  id TEXT NOT NULL PRIMARY KEY,
  conversation_id TEXT NOT NULL,
  role TEXT NOT NULL,
  content TEXT NOT NULL,
  structured_json TEXT,
  model TEXT,
  prompt_tokens INTEGER,
  completion_tokens INTEGER,
  created_at INTEGER NOT NULL
);
''';

  static const aiChatIndexesDdl = '''
CREATE INDEX IF NOT EXISTS idx_ai_conversations_book_updated
  ON ai_conversations(book_id, updated_at DESC);
CREATE INDEX IF NOT EXISTS idx_ai_messages_conversation_created
  ON ai_messages(conversation_id, created_at ASC);
''';

  static const aiActionPlansTableDdl = '''
CREATE TABLE IF NOT EXISTS ai_action_plans (
  id TEXT NOT NULL PRIMARY KEY,
  conversation_id TEXT NOT NULL,
  book_id TEXT NOT NULL,
  action_type TEXT NOT NULL,
  status TEXT NOT NULL,
  revision INTEGER NOT NULL DEFAULT 0,
  summary TEXT NOT NULL,
  plan_json TEXT NOT NULL,
  base_snapshot_json TEXT NOT NULL,
  error_message TEXT,
  execution_id TEXT,
  execution_started_at INTEGER,
  created_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL,
  applied_at INTEGER,
  user_message_id TEXT,
  semantic_key TEXT
);
''';

  static const aiActionPlanIndexesDdl = '''
CREATE INDEX IF NOT EXISTS idx_ai_action_plans_book_created
  ON ai_action_plans(book_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_ai_action_plans_conversation
  ON ai_action_plans(conversation_id, created_at DESC);
''';

  static const aiMemoriesTableDdl = '''
CREATE TABLE IF NOT EXISTS ai_memories (
  id TEXT NOT NULL PRIMARY KEY,
  scope TEXT NOT NULL,
  book_id TEXT,
  kind TEXT NOT NULL,
  key TEXT NOT NULL,
  value_json TEXT NOT NULL,
  display_text TEXT NOT NULL,
  status TEXT NOT NULL,
  confidence REAL NOT NULL,
  source_conversation_id TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  last_used_at INTEGER,
  expires_at INTEGER,
  revision INTEGER NOT NULL DEFAULT 0
);
''';

  static const aiMemoryEventsTableDdl = '''
CREATE TABLE IF NOT EXISTS ai_memory_events (
  id TEXT NOT NULL PRIMARY KEY,
  memory_id TEXT NOT NULL,
  event TEXT NOT NULL,
  actor TEXT NOT NULL,
  before_json TEXT,
  after_json TEXT,
  created_at INTEGER NOT NULL
);
''';

  static const aiAgentRunsTableDdl = '''
CREATE TABLE IF NOT EXISTS ai_agent_runs (
  id TEXT NOT NULL PRIMARY KEY,
  conversation_id TEXT NOT NULL,
  book_id TEXT NOT NULL,
  user_message_id TEXT NOT NULL,
  reasoning_level TEXT NOT NULL,
  execution_mode TEXT NOT NULL,
  memory_mode TEXT NOT NULL,
  intent TEXT NOT NULL,
  status TEXT NOT NULL,
  tool_rounds INTEGER NOT NULL DEFAULT 0,
  started_at INTEGER NOT NULL,
  completed_at INTEGER,
  failure_code TEXT,
  revision INTEGER NOT NULL DEFAULT 0,
  next_sequence INTEGER NOT NULL DEFAULT 0,
  remaining_requests INTEGER NOT NULL DEFAULT 0,
  remaining_autonomous_plans INTEGER NOT NULL DEFAULT 0,
  pause_reason TEXT,
  task_summary_json TEXT,
  task_summary_version INTEGER NOT NULL DEFAULT 0
);
''';

  static const aiToolObservationsTableDdl = '''
CREATE TABLE IF NOT EXISTS ai_tool_observations (
  id TEXT NOT NULL PRIMARY KEY,
  run_id TEXT NOT NULL,
  tool_name TEXT NOT NULL,
  arguments_json TEXT NOT NULL,
  result_json TEXT NOT NULL,
  result_visibility TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  local_step_key TEXT,
  step_order INTEGER,
  status TEXT NOT NULL DEFAULT 'completed',
  plan_id TEXT
);
''';

  static const aiPlanCheckpointIndexesDdl = '''
CREATE UNIQUE INDEX IF NOT EXISTS idx_ai_plan_turn_semantic
  ON ai_action_plans(user_message_id, semantic_key)
  WHERE user_message_id IS NOT NULL
    AND semantic_key IS NOT NULL
    AND status IN
      ('prepared', 'awaitingConfirmation', 'executing', 'applied');
CREATE INDEX IF NOT EXISTS idx_ai_plan_turn_lookup
  ON ai_action_plans(conversation_id, user_message_id, created_at DESC);
''';

  static const aiAuditEventsTableDdl = '''
CREATE TABLE IF NOT EXISTS ai_audit_events (
  id TEXT NOT NULL PRIMARY KEY,
  book_id TEXT NOT NULL,
  conversation_id TEXT,
  plan_id TEXT,
  actor TEXT NOT NULL,
  execution_mode TEXT NOT NULL,
  risk TEXT NOT NULL,
  entity_json TEXT NOT NULL,
  result TEXT NOT NULL,
  failure_code TEXT,
  autonomous INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL
);
''';

  static const aiAgentCheckpointIndexesDdl = '''
CREATE UNIQUE INDEX IF NOT EXISTS idx_ai_tool_observation_run_step_key
  ON ai_tool_observations(run_id, local_step_key)
  WHERE local_step_key IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS idx_ai_tool_observation_run_step_order
  ON ai_tool_observations(run_id, step_order)
  WHERE step_order IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_ai_tool_observation_plan
  ON ai_tool_observations(plan_id)
  WHERE plan_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_ai_agent_runs_conversation_status
  ON ai_agent_runs(conversation_id, status, started_at DESC);
''';

  static const aiAgentIndexesDdl = '''
CREATE INDEX IF NOT EXISTS idx_ai_memories_scope_status
  ON ai_memories(scope, status, book_id, updated_at DESC);
CREATE INDEX IF NOT EXISTS idx_ai_memories_conversation
  ON ai_memories(source_conversation_id, status);
CREATE INDEX IF NOT EXISTS idx_ai_memory_events_memory
  ON ai_memory_events(memory_id, created_at ASC);
CREATE INDEX IF NOT EXISTS idx_ai_agent_runs_book_started
  ON ai_agent_runs(book_id, started_at DESC);
CREATE INDEX IF NOT EXISTS idx_ai_tool_observations_run
  ON ai_tool_observations(run_id, created_at ASC);
CREATE INDEX IF NOT EXISTS idx_ai_audit_events_book_created
  ON ai_audit_events(book_id, created_at DESC);
''';

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
          await customStatement(aiInsightsTableDdl);
          await customStatement(localBudgetsTableDdl);
          await customStatement(localRecurringTableDdl);
          await customStatement(localAttachmentsTableDdl);
          await customStatement(aiConversationsTableDdl);
          await customStatement(aiMessagesTableDdl);
          await customStatement(aiChatIndexesDdl);
          await customStatement(aiActionPlansTableDdl);
          await customStatement(aiActionPlanIndexesDdl);
          await customStatement(aiPlanCheckpointIndexesDdl);
          await customStatement(aiMemoriesTableDdl);
          await customStatement(aiMemoryEventsTableDdl);
          await customStatement(aiAgentRunsTableDdl);
          await customStatement(aiToolObservationsTableDdl);
          await customStatement(aiAuditEventsTableDdl);
          await customStatement(aiAgentIndexesDdl);
          await customStatement(aiAgentCheckpointIndexesDdl);
        },
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            await m.addColumn(transactions, transactions.deletedAt);
            await m.createTable(pendingMutations);
            await m.createTable(syncStates);
            await m.createTable(syncConflicts);
          }
          if (from < 3) {
            await m.addColumn(syncStates, syncStates.remoteBookId);
          }
          if (from < 4) {
            await m.alterTable(TableMigration(syncStates));
          }
          if (from < 5) {
            await m.addColumn(accounts, accounts.parentAccountId);
          }
          if (from < 6) {
            await customStatement(aiInsightsTableDdl);
          }
          if (from < 7) {
            await customStatement(localBudgetsTableDdl);
            await customStatement(localRecurringTableDdl);
            await customStatement(localAttachmentsTableLegacyDdl);
          }
          if (from < 8) {
            await m.addColumn(transactions, transactions.source);
          }
          if (from < 9) {
            await m.addColumn(
              transactions,
              transactions.sourceEventFingerprint,
            );
          }
          if (from < 10) {
            await customStatement(
              "ALTER TABLE local_attachments ADD COLUMN cloud_upload_status TEXT NOT NULL DEFAULT 'local'",
            );
            await customStatement(
              'ALTER TABLE local_attachments ADD COLUMN remote_attachment_id TEXT',
            );
            await customStatement(
              'ALTER TABLE local_attachments ADD COLUMN remote_object_key TEXT',
            );
            await customStatement(
              'ALTER TABLE local_attachments ADD COLUMN remote_upload_error TEXT',
            );
          }
          if (from < 11) {
            await customStatement(
              'ALTER TABLE local_attachments ADD COLUMN retry_attempt_count INTEGER NOT NULL DEFAULT 0',
            );
            await customStatement(
              'ALTER TABLE local_attachments ADD COLUMN next_retry_at INTEGER',
            );
          }
          if (from < 12) {
            await customStatement(
              'ALTER TABLE local_attachments ADD COLUMN remote_upload_mode TEXT',
            );
            await customStatement(
              'ALTER TABLE local_attachments ADD COLUMN remote_part_size_bytes INTEGER',
            );
          }
          if (from < 13) {
            await customStatement(aiConversationsTableDdl);
            await customStatement(aiMessagesTableDdl);
            await customStatement(aiChatIndexesDdl);
          }
          if (from < 14) {
            await customStatement(aiActionPlansTableDdl);
            await customStatement(aiActionPlanIndexesDdl);
          }
          if (from < 15) {
            await customStatement(aiMemoriesTableDdl);
            await customStatement(aiMemoryEventsTableDdl);
            await customStatement(aiAgentRunsTableDdl);
            await customStatement(aiToolObservationsTableDdl);
            await customStatement(aiAuditEventsTableDdl);
            await customStatement(aiAgentIndexesDdl);
          }
          if (from < 16) {
            final accountTables = await customSelect(
              '''
SELECT 1
FROM sqlite_master
WHERE type = 'table' AND name = 'accounts'
LIMIT 1
''',
            ).get();
            if (accountTables.isNotEmpty) {
              final columns =
                  await customSelect("PRAGMA table_info('accounts')").get();
              final hasArchivedAt = columns.any(
                (column) => column.read<String>('name') == 'archived_at',
              );
              if (!hasArchivedAt) {
                await customStatement(
                  'ALTER TABLE accounts ADD COLUMN archived_at INTEGER',
                );
              }
            }
          }
          if (from < 17) {
            await _ensureColumn(
              'ai_agent_runs',
              'revision',
              'INTEGER NOT NULL DEFAULT 0',
            );
            await _ensureColumn(
              'ai_agent_runs',
              'next_sequence',
              'INTEGER NOT NULL DEFAULT 0',
            );
            await _ensureColumn(
              'ai_agent_runs',
              'remaining_requests',
              'INTEGER NOT NULL DEFAULT 0',
            );
            await _ensureColumn(
              'ai_agent_runs',
              'remaining_autonomous_plans',
              'INTEGER NOT NULL DEFAULT 0',
            );
            await _ensureColumn('ai_agent_runs', 'pause_reason', 'TEXT');
            await _ensureColumn('ai_agent_runs', 'task_summary_json', 'TEXT');
            await _ensureColumn(
              'ai_agent_runs',
              'task_summary_version',
              'INTEGER NOT NULL DEFAULT 0',
            );
            await _ensureColumn(
              'ai_tool_observations',
              'local_step_key',
              'TEXT',
            );
            await _ensureColumn(
              'ai_tool_observations',
              'step_order',
              'INTEGER',
            );
            await _ensureColumn(
              'ai_tool_observations',
              'status',
              "TEXT NOT NULL DEFAULT 'completed'",
            );
            await _ensureColumn('ai_tool_observations', 'plan_id', 'TEXT');
            await _ensureColumn(
              'ai_action_plans',
              'user_message_id',
              'TEXT',
            );
            await _ensureColumn('ai_action_plans', 'semantic_key', 'TEXT');
            if (await _tableExists('ai_action_plans')) {
              await customStatement(aiPlanCheckpointIndexesDdl);
            }
            if (await _tableExists('ai_agent_runs') &&
                await _tableExists('ai_tool_observations')) {
              await customStatement(aiAgentCheckpointIndexesDdl);
            }
          }
        },
      );

  Future<bool> _tableExists(String table) async {
    final rows = await customSelect(
      '''
SELECT 1
FROM sqlite_master
WHERE type = 'table' AND name = ?
LIMIT 1
''',
      variables: [Variable<String>(table)],
    ).get();
    return rows.isNotEmpty;
  }

  Future<void> _ensureColumn(
    String table,
    String column,
    String definition,
  ) async {
    if (!await _tableExists(table)) return;
    final columns = await customSelect("PRAGMA table_info('$table')").get();
    if (columns.any((row) => row.read<String>('name') == column)) return;
    await customStatement(
      'ALTER TABLE $table ADD COLUMN $column $definition',
    );
  }
}
