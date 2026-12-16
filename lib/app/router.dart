import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/session/business_choice.dart';
import '../core/session/models.dart';
import '../core/session/session_providers.dart';
import '../core/supabase/supabase_providers.dart';
import '../core/widgets/widgets.dart';
import '../features/auth/forgot_password_screen.dart';
import '../features/auth/login_screen.dart';
import '../features/auth/signup_screen.dart';
import '../features/auth/verify_email_screen.dart';
import '../features/booking/public_reservation_screen.dart';
import '../features/brands/brands_screen.dart';
import '../features/branches/branch_edit_screen.dart';
import '../features/branches/branch_hours_screen.dart';
import '../features/branches/branch_list_screen.dart';
import '../features/business/account_screen.dart';
import '../features/business/branding_screen.dart';
import '../features/business/business_profile_screen.dart';
import '../features/business/public_link_screen.dart';
import '../features/campaigns/campaigns_screen.dart';
import '../features/customers/customer_detail_screen.dart';
import '../features/customers/customers_screen.dart';
import '../features/delivery/delivery_screen.dart';
import '../features/delivery/delivery_stats_screen.dart';
import '../features/delivery/riders_screen.dart';
import '../features/exports/export_center_screen.dart';
import '../features/feedback/feedback_screen.dart';
import '../features/help/help_screen.dart';
import '../features/help/legal_screen.dart';
import '../features/home/home_screen.dart';
import '../features/insights/heatmap_screen.dart';
import '../features/insights/insights_screen.dart';
import '../features/insights/menu_engineering_screen.dart';
import '../features/insights/report_schedules_screen.dart';
import '../features/integrations/integrations_screen.dart';
import '../features/kitchen/kitchen_performance_screen.dart';
import '../features/kitchen/kitchen_screen.dart';
import '../features/kitchen/kitchen_setup_screen.dart';
import '../features/kitchen/sold_out_screen.dart';
import '../features/kitchen_routing/station_routing_screen.dart';
import '../features/lock/pin_screen.dart';
import '../features/loyalty/loyalty_screen.dart';
import '../features/menu/availability_screen.dart';
import '../features/menu/bulk_price_screen.dart';
import '../features/menu/category_edit_screen.dart';
import '../features/menu/category_list_screen.dart';
import '../features/menu/customer_preview_screen.dart';
import '../features/menu/import_export_screen.dart';
import '../features/menu/item_edit_screen.dart';
import '../features/menu/item_list_screen.dart';
import '../features/menu/menu_overview_screen.dart';
import '../features/menu/trash_screen.dart';
import '../features/more/more_screen.dart';
import '../features/onboarding/onboarding_screen.dart';
import '../features/order_settings/delivery_settings_screen.dart';
import '../features/order_settings/operations_settings_screen.dart';
import '../features/order_settings/order_alerts_screen.dart';
import '../features/order_settings/order_settings_screen.dart';
import '../features/order_settings/payment_settings_screen.dart';
import '../features/ordering/order_tracking_screen.dart';
import '../features/orders/order_detail_screen.dart';
import '../features/orders/orders_screen.dart';
import '../features/orders/staff_order_flow.dart';
import '../features/orders/staff_order_screen.dart';
import '../features/printing/print_queue_screen.dart';
import '../features/printing/printers_screen.dart';
import '../features/promotions/combo_edit_screen.dart';
import '../features/promotions/combos_screen.dart';
import '../features/promotions/offer_edit_screen.dart';
import '../features/promotions/offers_screen.dart';
import '../features/public_menu/public_menu_screen.dart';
import '../features/qr/qr_detail_screen.dart';
import '../features/qr/qr_print_screen.dart';
import '../features/qr/qr_tables_screen.dart';
import '../features/qr/table_edit_screen.dart';
import '../features/reports/branch_report_screen.dart';
import '../features/reports/customers_report_screen.dart';
import '../features/reports/demand_report_screen.dart';
import '../features/reports/items_report_screen.dart';
import '../features/reports/payments_report_screen.dart';
import '../features/reports/reports_screen.dart';
import '../features/reports/sales_report_screen.dart';
import '../features/reservations/reservation_detail_screen.dart';
import '../features/reservations/reservation_models.dart';
import '../features/reservations/reservation_new_screen.dart';
import '../features/reservations/reservation_settings_screen.dart';
import '../features/reservations/reservations_screen.dart';
import '../features/scheduled/scheduled_screen.dart';
import '../features/segments/segments_screen.dart';
import '../features/shell/app_shell.dart';
import '../features/splash/splash_screen.dart';
import '../features/stock/stock_screen.dart';
import '../features/staff/activity_screen.dart';
import '../features/staff/role_editor_screen.dart';
import '../features/staff/roles_screen.dart';
import '../features/staff/staff_invite_screen.dart';
import '../features/staff/staff_member_screen.dart';
import '../features/staff/staff_screen.dart';
import '../features/tables/floor_setup_screen.dart';
import '../features/tables/service_requests_screen.dart';
import '../features/tables/table_session_screen.dart';
import '../features/tables/tables_screen.dart';
import '../features/tables/waiter_performance_screen.dart';
import '../features/tables/waiter_screen.dart';
import 'routes.dart';

/// Tells the router to run its redirect again when the person signs in or out
/// or their business data changes.
class _RouterRefresh extends ChangeNotifier {
  _RouterRefresh(Ref ref) {
    ref.listen(currentSessionProvider, (_, __) => notifyListeners());
    ref.listen(businessesProvider, (_, __) => notifyListeners());
    // Switching brand changes which business decides the setup redirect.
    ref.listen(selectedBusinessIdProvider, (_, __) => notifyListeners());
  }
}

/// Where a request should really go, or null to stay.
///
/// Order of checks:
///  1. The customer menu is public.
///  2. Forgot password is reachable signed in or out (the recovery code signs
///     the person in before the new password is saved).
///  3. Signed out: only the sign-in pages.
///  4. Signed in, business still loading: splash.
///  5. No business, or setup not finished: onboarding.
///  6. Otherwise the dashboard.
String? decideRedirect({
  required String path,
  required bool signedIn,
  required AsyncValue<List<Business>> businesses,
  String? selectedBusinessId,
}) {
  if (AppRoutes.isPublic(path)) return null;
  if (path == AppRoutes.forgotPassword) return null;

  if (!signedIn) {
    return AppRoutes.isAuthPath(path) ? null : AppRoutes.login;
  }

  if (!businesses.hasValue) {
    return path == AppRoutes.splash ? null : AppRoutes.splash;
  }

  final list = businesses.valueOrNull ?? const <Business>[];
  final business = pickBusiness(list, selectedBusinessId);
  final needsSetup = business == null || !business.onboardingComplete;
  if (needsSetup) {
    return path == AppRoutes.onboarding ? null : AppRoutes.onboarding;
  }

  if (path == '/' ||
      path == AppRoutes.splash ||
      path == AppRoutes.onboarding ||
      AppRoutes.isAuthPath(path)) {
    return AppRoutes.home;
  }
  return null;
}

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = _RouterRefresh(ref);
  ref.onDispose(refresh.dispose);

  final router = GoRouter(
    initialLocation: AppRoutes.splash,
    refreshListenable: refresh,
    redirect: (context, state) => decideRedirect(
      path: state.uri.path,
      signedIn: ref.read(currentSessionProvider) != null,
      businesses: ref.read(businessesProvider),
      selectedBusinessId: ref.read(selectedBusinessIdProvider),
    ),
    errorBuilder: (context, state) => const _NotFoundScreen(),
    routes: [
      GoRoute(
        path: AppRoutes.splash,
        builder: (context, state) => const SplashScreen(),
      ),

      // Sign in
      GoRoute(
        path: AppRoutes.login,
        builder: (context, state) => const LoginScreen(),
      ),
      GoRoute(
        path: AppRoutes.signup,
        builder: (context, state) => const SignUpScreen(),
      ),
      GoRoute(
        path: AppRoutes.verify,
        builder: (context, state) =>
            VerifyEmailScreen(email: state.uri.queryParameters['email'] ?? ''),
      ),
      GoRoute(
        path: AppRoutes.forgotPassword,
        builder: (context, state) => ForgotPasswordScreen(
          initialEmail: state.uri.queryParameters['email'],
        ),
      ),

      // First-run setup
      GoRoute(
        path: AppRoutes.onboarding,
        builder: (context, state) => const OnboardingScreen(),
      ),

      // Customer menu: public, no sign in
      GoRoute(
        path: '/m/:business',
        builder: (context, state) =>
            PublicMenuScreen(businessSlug: state.pathParameters['business']),
      ),
      GoRoute(
        path: '/m/:business/:branch',
        builder: (context, state) => PublicMenuScreen(
          businessSlug: state.pathParameters['business'],
          branchSlug: state.pathParameters['branch'],
        ),
      ),
      GoRoute(
        path: '/q/:token',
        builder: (context, state) =>
            PublicMenuScreen(qrToken: state.pathParameters['token']),
      ),
      GoRoute(
        path: '/o/:token',
        builder: (context, state) => OrderTrackingScreen(
          token: state.pathParameters['token']!,
          payResult: state.uri.queryParameters['pay'],
        ),
      ),
      GoRoute(
        path: '/r/:token',
        builder: (context, state) => PublicReservationScreen(token: state.pathParameters['token']!),
      ),

      // Dashboard
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) => AppShell(
          navigationShell: navigationShell,
          location: state.uri.path,
        ),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.home,
                builder: (context, state) => const HomeScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.orders,
                builder: (context, state) => const OrdersScreen(),
                routes: [
                  // The fixed words come before ':id' so they are never read as an order id.
                  GoRoute(
                    path: 'new',
                    builder: (context, state) => StaffOrderScreen(
                      args: StaffOrderArgs(
                        type: state.uri.queryParameters['type'],
                        tableId: state.uri.queryParameters['table'],
                        sessionId: state.uri.queryParameters['session'],
                        copyOf: state.uri.queryParameters['copy'],
                        addTo: state.uri.queryParameters['add'],
                      ),
                    ),
                  ),
                  GoRoute(
                    path: 'delivery',
                    builder: (context, state) => const DeliveryScreen(),
                    routes: [
                      GoRoute(
                        path: 'riders',
                        builder: (context, state) => const RidersScreen(),
                      ),
                      GoRoute(
                        path: 'stats',
                        builder: (context, state) => const DeliveryStatsScreen(),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: 'scheduled',
                    builder: (context, state) => const ScheduledScreen(),
                  ),
                  GoRoute(
                    path: ':id',
                    builder: (context, state) =>
                        OrderDetailScreen(orderId: state.pathParameters['id'] ?? ''),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.menu,
                builder: (context, state) => const MenuOverviewScreen(),
                routes: [
                  GoRoute(
                    path: 'categories',
                    builder: (context, state) => const CategoryListScreen(),
                    routes: [
                      GoRoute(
                        path: 'new',
                        builder: (context, state) => CategoryEditScreen(
                          parentId: state.uri.queryParameters['parent'],
                        ),
                      ),
                      GoRoute(
                        path: ':id',
                        builder: (context, state) => CategoryEditScreen(
                          categoryId: state.pathParameters['id'],
                        ),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: 'items',
                    builder: (context, state) => ItemListScreen(
                      categoryId: state.uri.queryParameters['category'],
                    ),
                    routes: [
                      GoRoute(
                        path: 'new',
                        builder: (context, state) => ItemEditScreen(
                          categoryId: state.uri.queryParameters['category'],
                        ),
                      ),
                      GoRoute(
                        path: ':id',
                        builder: (context, state) =>
                            ItemEditScreen(itemId: state.pathParameters['id']),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: 'availability',
                    builder: (context, state) => const AvailabilityScreen(),
                  ),
                  GoRoute(
                    path: 'stock',
                    builder: (context, state) => const StockScreen(),
                  ),
                  GoRoute(
                    path: 'bulk-prices',
                    builder: (context, state) => const BulkPriceScreen(),
                  ),
                  GoRoute(
                    path: 'import-export',
                    builder: (context, state) => const ImportExportScreen(),
                  ),
                  GoRoute(
                    path: 'trash',
                    builder: (context, state) => const TrashScreen(),
                  ),
                  GoRoute(
                    path: 'preview',
                    builder: (context, state) => const CustomerPreviewScreen(),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.qr,
                builder: (context, state) => const QrTablesScreen(),
                routes: [
                  GoRoute(
                    path: 'code/:id',
                    builder: (context, state) =>
                        QrDetailScreen(qrId: state.pathParameters['id'] ?? ''),
                  ),
                  GoRoute(
                    path: 'print',
                    builder: (context, state) => const QrPrintScreen(),
                  ),
                  GoRoute(
                    path: 'tables/new',
                    builder: (context, state) => const TableEditScreen(),
                  ),
                  GoRoute(
                    path: 'tables/:id',
                    builder: (context, state) =>
                        TableEditScreen(tableId: state.pathParameters['id']),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.more,
                builder: (context, state) => const MoreScreen(),
                routes: [
                  GoRoute(
                    path: 'profile',
                    builder: (context, state) => const BusinessProfileScreen(),
                  ),
                  GoRoute(
                    path: 'branding',
                    builder: (context, state) => const BrandingScreen(),
                  ),
                  GoRoute(
                    path: 'public-link',
                    builder: (context, state) => const PublicLinkScreen(),
                  ),
                  GoRoute(
                    path: 'brands',
                    builder: (context, state) => const BrandsScreen(),
                  ),
                  GoRoute(
                    path: 'integrations',
                    builder: (context, state) => const IntegrationsScreen(),
                  ),
                  GoRoute(
                    path: 'offers',
                    builder: (context, state) => const OffersScreen(),
                    routes: [
                      GoRoute(
                        path: 'new',
                        builder: (context, state) => const OfferEditScreen(),
                      ),
                      GoRoute(
                        path: ':id',
                        builder: (context, state) => OfferEditScreen(offerId: state.pathParameters['id']),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: 'combos',
                    builder: (context, state) => const CombosScreen(),
                    routes: [
                      GoRoute(
                        path: 'new',
                        builder: (context, state) => const ComboEditScreen(),
                      ),
                      GoRoute(
                        path: ':id',
                        builder: (context, state) => ComboEditScreen(comboId: state.pathParameters['id']),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: 'customers',
                    builder: (context, state) => const CustomersScreen(),
                    routes: [
                      GoRoute(
                        path: ':id',
                        builder: (context, state) => CustomerDetailScreen(customerId: state.pathParameters['id']!),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: 'loyalty',
                    builder: (context, state) => const LoyaltyScreen(),
                  ),
                  GoRoute(
                    path: 'segments',
                    builder: (context, state) => const SegmentsScreen(),
                  ),
                  GoRoute(
                    path: 'campaigns',
                    builder: (context, state) => const CampaignsScreen(),
                  ),
                  GoRoute(
                    path: 'reports',
                    builder: (context, state) => const ReportsScreen(),
                    routes: [
                      GoRoute(path: 'sales', builder: (context, state) => const SalesReportScreen()),
                      GoRoute(path: 'items', builder: (context, state) => const ItemsReportScreen()),
                      GoRoute(path: 'payments', builder: (context, state) => const PaymentsReportScreen()),
                      GoRoute(path: 'customers', builder: (context, state) => const CustomersReportScreen()),
                      GoRoute(path: 'demand', builder: (context, state) => const DemandReportScreen()),
                      GoRoute(path: 'branches', builder: (context, state) => const BranchReportScreen()),
                      GoRoute(path: 'insights', builder: (context, state) => const InsightsScreen()),
                      GoRoute(path: 'heatmap', builder: (context, state) => const HeatmapScreen()),
                      GoRoute(path: 'menu-engineering', builder: (context, state) => const MenuEngineeringScreen()),
                      GoRoute(path: 'export', builder: (context, state) => const ExportCenterScreen()),
                      GoRoute(path: 'schedules', builder: (context, state) => const ReportSchedulesScreen()),
                    ],
                  ),
                  GoRoute(
                    path: 'feedback',
                    builder: (context, state) => const FeedbackScreen(),
                  ),
                  GoRoute(
                    path: 'branches',
                    builder: (context, state) => const BranchListScreen(),
                    routes: [
                      GoRoute(
                        path: 'new',
                        builder: (context, state) => const BranchEditScreen(),
                      ),
                      GoRoute(
                        path: ':id',
                        builder: (context, state) => BranchEditScreen(
                          branchId: state.pathParameters['id'],
                        ),
                        routes: [
                          GoRoute(
                            path: 'hours',
                            builder: (context, state) => BranchHoursScreen(
                              branchId: state.pathParameters['id'] ?? '',
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  GoRoute(
                    path: 'order-settings',
                    builder: (context, state) => const OrderSettingsScreen(),
                  ),
                  GoRoute(
                    path: 'payment-settings',
                    builder: (context, state) => const PaymentSettingsScreen(),
                  ),
                  GoRoute(
                    path: 'delivery-settings',
                    builder: (context, state) => const DeliverySettingsScreen(),
                  ),
                  GoRoute(
                    path: 'operations-settings',
                    builder: (context, state) => const OperationsSettingsScreen(),
                  ),
                  GoRoute(
                    path: 'order-alerts',
                    builder: (context, state) => const OrderAlertsScreen(),
                  ),
                  GoRoute(
                    path: 'staff',
                    builder: (context, state) => const StaffScreen(),
                    routes: [
                      GoRoute(
                        path: 'invite',
                        builder: (context, state) => const StaffInviteScreen(),
                      ),
                      GoRoute(
                        path: 'member/:userId',
                        builder: (context, state) =>
                            StaffMemberScreen(userId: state.pathParameters['userId'] ?? ''),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: 'roles',
                    builder: (context, state) => const RolesScreen(),
                    routes: [
                      // 'new' comes before ':id' so it is never read as a role id.
                      GoRoute(
                        path: 'new',
                        builder: (context, state) => const RoleEditorScreen(),
                      ),
                      GoRoute(
                        path: ':id',
                        builder: (context, state) => RoleEditorScreen(roleId: state.pathParameters['id']),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: 'activity',
                    builder: (context, state) => const ActivityScreen(),
                  ),
                  GoRoute(
                    path: 'pin',
                    builder: (context, state) => const PinScreen(),
                  ),
                  GoRoute(
                    path: 'account',
                    builder: (context, state) => const AccountScreen(),
                  ),
                  GoRoute(
                    path: 'help',
                    builder: (context, state) => const HelpScreen(),
                  ),
                  GoRoute(
                    path: 'legal',
                    builder: (context, state) => const LegalScreen(),
                  ),
                ],
              ),
            ],
          ),
          // Phase 3 branches go last so the indexes of the earlier tabs do not move
          // (see ShellTab.branchIndex).
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.kitchen,
                builder: (context, state) => const KitchenScreen(),
                routes: [
                  GoRoute(
                    path: 'sold-out',
                    builder: (context, state) => const SoldOutScreen(),
                  ),
                  GoRoute(
                    path: 'stations',
                    builder: (context, state) => const KitchenSetupScreen(),
                  ),
                  GoRoute(
                    path: 'performance',
                    builder: (context, state) => const KitchenPerformanceScreen(),
                  ),
                  GoRoute(
                    path: 'routing',
                    builder: (context, state) => const StationRoutingScreen(),
                  ),
                  GoRoute(
                    path: 'printers',
                    builder: (context, state) => const PrintersScreen(),
                  ),
                  GoRoute(
                    path: 'print-queue',
                    builder: (context, state) => const PrintQueueScreen(),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.tables,
                builder: (context, state) => const TablesScreen(),
                routes: [
                  GoRoute(
                    path: 'floors',
                    builder: (context, state) => const FloorSetupScreen(),
                  ),
                  GoRoute(
                    path: 'session/:id',
                    builder: (context, state) =>
                        TableSessionScreen(sessionId: state.pathParameters['id'] ?? ''),
                  ),
                  GoRoute(
                    path: 'requests',
                    builder: (context, state) => const ServiceRequestsScreen(),
                  ),
                  GoRoute(
                    path: 'reservations',
                    builder: (context, state) => const ReservationsScreen(),
                    routes: [
                      GoRoute(
                        path: 'new',
                        builder: (context, state) => const ReservationNewScreen(),
                      ),
                      GoRoute(
                        path: 'settings',
                        builder: (context, state) => const ReservationSettingsScreen(),
                      ),
                      GoRoute(
                        path: ':id',
                        builder: (context, state) => ReservationDetailScreen(
                          reservationId: state.pathParameters['id'] ?? '',
                          initial: state.extra is Reservation ? state.extra as Reservation : null,
                        ),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: 'waiter',
                    builder: (context, state) => const WaiterScreen(),
                  ),
                  GoRoute(
                    path: 'waiters',
                    builder: (context, state) => const WaiterPerformanceScreen(),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});

class _NotFoundScreen extends ConsumerWidget {
  const _NotFoundScreen();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      body: SafeArea(
        child: EmptyState(
          icon: Icons.explore_off_outlined,
          title: 'Page not found',
          message:
              'This address does not lead anywhere. Go back to the dashboard.',
          actionLabel: 'Go to dashboard',
          onAction: () => GoRouter.of(context).go(AppRoutes.home),
        ),
      ),
    );
  }
}
