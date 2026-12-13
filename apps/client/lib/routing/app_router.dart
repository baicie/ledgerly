import 'package:go_router/go_router.dart';

import '../ai/chat/chat_models.dart';
import '../auth/auth_controller.dart';
import '../config/api_endpoint_controller.dart';
import '../presentation/pages/accounts_page.dart';
import '../presentation/pages/ai_chat_page.dart';
import '../presentation/pages/ai_memory_page.dart';
import '../presentation/pages/ai_settings_page.dart';
import '../presentation/pages/app_lock_page.dart';
import '../presentation/pages/attachments_page.dart';
import '../presentation/pages/auto_ledger_settings_page.dart';
import '../presentation/pages/auth_page.dart';
import '../presentation/pages/budgets_page.dart';
import '../presentation/pages/categories_page.dart';
import '../presentation/pages/conflicts_page.dart';
import '../presentation/pages/data_governance_page.dart';
import '../presentation/pages/export_page.dart';
import '../presentation/pages/family_invite_page.dart';
import '../presentation/pages/feed_page.dart';
import '../presentation/pages/fx_rates_page.dart';
import '../presentation/pages/import_page.dart';
import '../presentation/pages/keyboard_shortcuts_page.dart';
import '../presentation/pages/merchant_rules_page.dart';
import '../presentation/pages/recurring_page.dart';
import '../presentation/pages/reports_page.dart';
import '../presentation/pages/settings_page.dart';
import '../presentation/pages/shell_page.dart';
import '../presentation/pages/startup_page.dart';
import '../presentation/pages/subscription_page.dart';
import '../presentation/pages/sync_center_page.dart';
import '../presentation/pages/transaction_revisions_page.dart';

String? authRedirect(AuthState auth, String location) {
  final uri = Uri.parse(location);
  final path = uri.path;
  final returnLocation = _safeReturnLocation(uri.queryParameters['from']);

  if (auth.status == AuthStatus.local) {
    final localRedirect = _localModeRedirect(path);
    if (localRedirect != null) return localRedirect;
    if (path == '/auth' || path == '/startup') {
      return returnLocation ?? '/feed';
    }
    return null;
  }
  if (auth.status == AuthStatus.restoring ||
      auth.status == AuthStatus.failure) {
    return path == '/startup'
        ? null
        : _routeWithReturn('/startup', _safeReturnLocation(uri.toString()));
  }
  if (auth.status != AuthStatus.authenticated) {
    if (path == '/auth') return null;
    return _routeWithReturn(
      '/auth',
      path == '/startup' ? returnLocation : _safeReturnLocation(uri.toString()),
    );
  }
  if (path == '/auth' || path == '/startup') {
    return returnLocation ?? '/feed';
  }
  return null;
}

String? _localModeRedirect(String path) {
  if (path.startsWith('/feed/revisions/')) return '/feed';
  if (const {
    '/settings/sync',
    '/settings/conflicts',
    '/settings/subscription',
    '/settings/fx',
    '/settings/family',
  }.contains(path)) {
    return '/settings';
  }
  return null;
}

String _routeWithReturn(String path, String? returnLocation) {
  return Uri(
    path: path,
    queryParameters: returnLocation == null ? null : {'from': returnLocation},
  ).toString();
}

String? _safeReturnLocation(String? value) {
  if (value == null) return null;
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.hasScheme ||
      uri.hasAuthority ||
      !uri.path.startsWith('/') ||
      uri.path.startsWith('//') ||
      uri.path == '/auth' ||
      uri.path == '/startup') {
    return null;
  }
  return uri.toString();
}

GoRouter createAppRouter(
  AuthController controller,
  ApiEndpointController endpointController,
) {
  return GoRouter(
    initialLocation: '/startup',
    refreshListenable: controller,
    redirect: (context, state) {
      return authRedirect(controller.state, state.uri.toString());
    },
    routes: [
      GoRoute(
        path: '/startup',
        builder: (context, state) => StartupPage(
          controller: controller,
          endpointController: endpointController,
        ),
      ),
      GoRoute(
        path: '/auth',
        builder: (context, state) => AuthPage(
          controller: controller,
          endpointController: endpointController,
        ),
      ),
      GoRoute(
        path: '/ai/chat',
        builder: (context, state) {
          final extra = state.extra;
          final request = extra is ChatLaunchRequest
              ? extra
              : ChatLaunchRequest(
                  context: ChatPageContext.fromQuery(state.uri.queryParameters),
                );
          return AiChatPage(launchRequest: request);
        },
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          return ShellPage(navigationShell: navigationShell);
        },
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/feed',
                builder: (context, state) => FeedPage(
                  initialFrom: state.uri.queryParameters['from'],
                  initialTo: state.uri.queryParameters['to'],
                  initialCategory: state.uri.queryParameters['category'],
                  initialKeyword: state.uri.queryParameters['keyword'],
                  initialKind: state.uri.queryParameters['kind'],
                ),
                routes: [
                  GoRoute(
                    path: 'revisions/:txId',
                    builder: (context, state) => TransactionRevisionsPage(
                      transactionId: state.pathParameters['txId']!,
                    ),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/accounts',
                builder: (context, state) => const AccountsPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/reports',
                builder: (context, state) => const ReportsPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/settings',
                builder: (context, state) => const SettingsPage(),
                routes: [
                  GoRoute(
                    path: 'sync',
                    builder: (context, state) => const SyncCenterPage(),
                  ),
                  GoRoute(
                    path: 'conflicts',
                    builder: (context, state) => const ConflictsPage(),
                  ),
                  GoRoute(
                    path: 'export',
                    builder: (context, state) => const ExportPage(),
                  ),
                  GoRoute(
                    path: 'governance',
                    builder: (context, state) => const DataGovernancePage(),
                  ),
                  GoRoute(
                    path: 'categories',
                    builder: (context, state) => const CategoriesPage(),
                  ),
                  GoRoute(
                    path: 'ai',
                    builder: (context, state) => const AiSettingsPage(),
                    routes: [
                      GoRoute(
                        path: 'memory',
                        builder: (context, state) => const AiMemoryPage(),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: 'lock',
                    builder: (context, state) => const AppLockPage(),
                  ),
                  GoRoute(
                    path: 'keyboard',
                    builder: (context, state) => const KeyboardShortcutsPage(),
                  ),
                  GoRoute(
                    path: 'import',
                    builder: (context, state) => const ImportPage(),
                  ),
                  GoRoute(
                    path: 'subscription',
                    builder: (context, state) => const SubscriptionPage(),
                  ),
                  GoRoute(
                    path: 'fx',
                    builder: (context, state) => const FxRatesPage(),
                  ),
                  GoRoute(
                    path: 'family',
                    builder: (context, state) => const FamilyInvitePage(),
                  ),
                  GoRoute(
                    path: 'budgets',
                    builder: (context, state) => const BudgetsPage(),
                  ),
                  GoRoute(
                    path: 'recurring',
                    builder: (context, state) => const RecurringPage(),
                  ),
                  GoRoute(
                    path: 'attachments',
                    builder: (context, state) => const AttachmentsPage(),
                  ),
                  GoRoute(
                    path: 'auto-ledger',
                    builder: (context, state) => const AutoLedgerSettingsPage(),
                    routes: [
                      GoRoute(
                        path: 'rules',
                        builder: (context, state) => const MerchantRulesPage(),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  );
}
