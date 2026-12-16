import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/logic/access.dart';
import '../../core/session/session_providers.dart';
import '../../core/widgets/widgets.dart';
import '../auth/auth_repository.dart';
import '../orders/order_board_controller.dart';

/// Restaurant settings, growth tools (reports, offers, customers), menu tools
/// and the account.
class MoreScreen extends ConsumerWidget {
  const MoreScreen({super.key});

  Future<void> _signOut(BuildContext context, WidgetRef ref) async {
    final ok = await confirmAction(
      context,
      title: 'Sign out',
      message: 'You will need to sign in again to manage your menu.',
      confirmLabel: 'Sign out',
    );
    if (!ok) return;
    await ref.read(authRepositoryProvider).signOut();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void open(String path) => context.push(path);
    final can = ref.watch(orderPermissionsProvider);
    final access = ref.watch(accessProfileProvider);
    final canSoldOut = access.has(Perm.kitchenOperate);
    final canLayout = access.has(Perm.operationsManage);
    final canPrint = access.hasAny(const [Perm.kitchenOperate, Perm.ordersOperate, Perm.operationsManage]);
    final canService = access.has(Perm.tablesOperate);
    final canReports = access.has(Perm.reportsView);
    final canOffers = access.has(Perm.discountApprove);
    final canGuests = access.has(Perm.customersContact);
    final canBusiness = access.has(Perm.businessManage);
    final canStock = access.hasAny(const [Perm.menuAvailability, Perm.kitchenOperate, Perm.reportsView]);
    final showGrowth = canReports || canOffers || canLayout || canGuests || canBusiness;
    final showOperations = canSoldOut || canLayout || canService || canReports || canPrint;

    return AppPage(
      title: 'More',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListGroup(
            title: 'Restaurant',
            children: [
              ListRow(
                title: 'Restaurant profile',
                subtitle: 'Name, contact, description and social links',
                leading: const IconBadge(Icons.storefront_outlined),
                onTap: () => open(AppRoutes.profile),
              ),
              ListRow(
                title: 'Branches and hours',
                subtitle: 'Locations, opening hours and closures',
                leading: const IconBadge(Icons.schedule_rounded),
                onTap: () => open(AppRoutes.branches),
              ),
              ListRow(
                title: 'Branding',
                subtitle: 'Logo, cover, colours and menu style',
                leading: const IconBadge(Icons.palette_outlined),
                onTap: () => open(AppRoutes.branding),
              ),
              ListRow(
                title: 'Public menu link',
                subtitle: 'Your address and publish settings',
                leading: const IconBadge(Icons.link_rounded),
                onTap: () => open(AppRoutes.publicLink),
              ),
              ListRow(
                title: 'Brands',
                subtitle: 'Switch between your businesses and compare them',
                leading: const IconBadge(Icons.workspaces_outlined),
                onTap: () => open(AppRoutes.brands),
              ),
              if (canBusiness)
                ListRow(
                  title: 'Integrations',
                  subtitle: 'Connect EZ POS, EZ ERP or your own software',
                  leading: const IconBadge(Icons.hub_outlined),
                  onTap: () => open(AppRoutes.integrations),
                ),
            ],
          ),
          const SizedBox(height: Sp.xl),
          ListGroup(
            title: 'Orders and payments',
            children: [
              if (can.canManageSettings)
                ListRow(
                  title: 'Order settings',
                  subtitle: 'Order types, acceptance, tax, service charge and receipts',
                  leading: const IconBadge(Icons.tune_rounded),
                  onTap: () => open(AppRoutes.orderSettings),
                ),
              if (can.canManageSettings)
                ListRow(
                  title: 'Payment settings',
                  subtitle: 'Cash, online payment and the payment gateway',
                  leading: const IconBadge(Icons.account_balance_wallet_outlined),
                  onTap: () => open(AppRoutes.paymentSettings),
                ),
              if (can.canManageZones)
                ListRow(
                  title: 'Delivery settings',
                  subtitle: 'Delivery zones, charges and delivery time',
                  leading: const IconBadge(Icons.delivery_dining_outlined),
                  onTap: () => open(AppRoutes.deliverySettings),
                ),
              if (can.canManageSettings)
                ListRow(
                  title: 'Operations settings',
                  subtitle: 'Kitchen screen, scheduled order limits and table service',
                  leading: const IconBadge(Icons.settings_suggest_outlined),
                  onTap: () => open(AppRoutes.operationsSettings),
                ),
              ListRow(
                title: 'Order alerts',
                subtitle: 'Sound, volume and quiet hours on this device',
                leading: const IconBadge(Icons.notifications_active_outlined),
                onTap: () => open(AppRoutes.orderAlerts),
              ),
            ],
          ),
          const SizedBox(height: Sp.xl),
          if (can.canOperate) ...[
            ListGroup(
              title: 'Deliveries and bookings',
              children: [
                ListRow(
                  title: 'Deliveries',
                  subtitle: 'Choose riders, send orders out and mark them delivered',
                  leading: const IconBadge(Icons.delivery_dining_outlined),
                  onTap: () => open(AppRoutes.delivery),
                ),
                ListRow(
                  title: 'Scheduled orders',
                  subtitle: 'Orders booked for later, by day and time',
                  leading: const IconBadge(Icons.event_available_outlined),
                  onTap: () => open(AppRoutes.scheduled),
                ),
                if (can.canManageDelivery)
                  ListRow(
                    title: 'Riders',
                    subtitle: 'Your own riders and courier services',
                    leading: const IconBadge(Icons.two_wheeler_rounded),
                    onTap: () => open(AppRoutes.riders),
                  ),
                if (can.canManageDelivery || canReports)
                  ListRow(
                    title: 'Delivery numbers',
                    subtitle: 'Deliveries, time to the door and orders per rider',
                    leading: const IconBadge(Icons.insights_rounded),
                    onTap: () => open(AppRoutes.deliveryStats),
                  ),
              ],
            ),
            const SizedBox(height: Sp.xl),
          ],
          if (showOperations) ...[
            ListGroup(
              title: 'Kitchen and floor',
              children: [
                if (canSoldOut)
                  ListRow(
                    title: 'Sold out',
                    subtitle: 'Mark dishes sold out from the kitchen',
                    leading: const IconBadge(Icons.remove_shopping_cart_outlined),
                    onTap: () => open(AppRoutes.soldOut),
                  ),
                if (canLayout)
                  ListRow(
                    title: 'Kitchen stations',
                    subtitle: 'Grill, drinks, bakery and the categories each one prepares',
                    leading: const IconBadge(Icons.soup_kitchen_outlined),
                    onTap: () => open(AppRoutes.kitchenStations),
                  ),
                if (canLayout)
                  ListRow(
                    title: 'Station routing',
                    subtitle: 'Send dishes to a station by dish, category or order type',
                    leading: const IconBadge(Icons.alt_route_rounded),
                    onTap: () => open(AppRoutes.kitchenRouting),
                  ),
                if (canPrint)
                  ListRow(
                    title: 'Printers',
                    subtitle: 'Kitchen and receipt printers, and the print queue',
                    leading: const IconBadge(Icons.print_outlined),
                    onTap: () => open(AppRoutes.printers),
                  ),
                if (canReports)
                  ListRow(
                    title: 'Kitchen performance',
                    subtitle: 'Preparation time, slow dishes and busy hours',
                    leading: const IconBadge(Icons.timer_outlined),
                    onTap: () => open(AppRoutes.kitchenPerformance),
                  ),
                if (canLayout)
                  ListRow(
                    title: 'Floors and layout',
                    subtitle: 'Floors, and where each table stands',
                    leading: const IconBadge(Icons.map_outlined),
                    onTap: () => open(AppRoutes.floors),
                  ),
                if (canService)
                  ListRow(
                    title: 'Calls and bill requests',
                    subtitle: 'Guests waiting for a waiter or the bill',
                    leading: const IconBadge(Icons.notifications_active_outlined),
                    onTap: () => open(AppRoutes.serviceRequests),
                  ),
                if (canService)
                  ListRow(
                    title: 'My service',
                    subtitle: 'Dishes to serve, calls, bills and your tables',
                    leading: const IconBadge(Icons.room_service_outlined),
                    onTap: () => open(AppRoutes.waiterBoard),
                  ),
                if (canReports)
                  ListRow(
                    title: 'Waiter performance',
                    subtitle: 'Orders, sales and serving time by person',
                    leading: const IconBadge(Icons.groups_2_outlined),
                    onTap: () => open(AppRoutes.waiterPerformance),
                  ),
              ],
            ),
            const SizedBox(height: Sp.xl),
          ],
          if (can.canManageStaff || canReports) ...[
            ListGroup(
              title: 'People',
              children: [
                if (can.canManageStaff)
                  ListRow(
                    title: 'Team',
                    subtitle: 'Invite people, set roles and branches, remove access',
                    leading: const IconBadge(Icons.badge_outlined),
                    onTap: () => open(AppRoutes.staff),
                  ),
                if (can.canManageStaff)
                  ListRow(
                    title: 'Roles and permissions',
                    subtitle: 'Built-in roles and roles of your own',
                    leading: const IconBadge(Icons.admin_panel_settings_outlined),
                    onTap: () => open(AppRoutes.roles),
                  ),
                ListRow(
                  title: 'Activity log',
                  subtitle: 'Who changed what, and what staff did to orders',
                  leading: const IconBadge(Icons.history_rounded),
                  onTap: () => open(AppRoutes.activityLog),
                ),
              ],
            ),
            const SizedBox(height: Sp.xl),
          ],
          if (showGrowth) ...[
            ListGroup(
              title: 'Growth',
              children: [
                if (canReports)
                  ListRow(
                    title: 'Reports',
                    subtitle: 'Sales, dishes, payments, guests, demand and branches',
                    leading: const IconBadge(Icons.insights_outlined),
                    onTap: () => open(AppRoutes.reports),
                  ),
                if (canReports)
                  ListRow(
                    title: 'Insights',
                    subtitle: 'What changed, what sells and where to act',
                    leading: const IconBadge(Icons.lightbulb_outline_rounded),
                    onTap: () => open(AppRoutes.insights),
                  ),
                if (canReports)
                  ListRow(
                    title: 'Export centre',
                    subtitle: 'Excel, CSV and PDF files of your reports and records',
                    leading: const IconBadge(Icons.file_download_outlined),
                    onTap: () => open(AppRoutes.exportCenter),
                  ),
                if (canReports)
                  ListRow(
                    title: 'Scheduled reports',
                    subtitle: 'Email a report every day, week or month',
                    leading: const IconBadge(Icons.schedule_send_outlined),
                    onTap: () => open(AppRoutes.reportSchedules),
                  ),
                if (canOffers)
                  ListRow(
                    title: 'Offers and codes',
                    subtitle: 'Discounts, bundles and promo codes',
                    leading: const IconBadge(Icons.local_offer_outlined),
                    onTap: () => open(AppRoutes.offers),
                  ),
                if (canLayout)
                  ListRow(
                    title: 'Combos and set menus',
                    subtitle: 'Meal deals guests order as one item',
                    leading: const IconBadge(Icons.restaurant_menu_rounded),
                    onTap: () => open(AppRoutes.combos),
                  ),
                if (canGuests)
                  ListRow(
                    title: 'Customers',
                    subtitle: 'Guests, order history and points',
                    leading: const IconBadge(Icons.groups_outlined),
                    onTap: () => open(AppRoutes.customers),
                  ),
                if (canGuests)
                  ListRow(
                    title: 'Reviews and feedback',
                    subtitle: 'Ratings, complaints and replies',
                    leading: const IconBadge(Icons.rate_review_outlined),
                    onTap: () => open(AppRoutes.feedback),
                  ),
                if (canBusiness)
                  ListRow(
                    title: 'Loyalty and points',
                    subtitle: 'Customer accounts, points and tiers',
                    leading: const IconBadge(Icons.workspace_premium_outlined),
                    onTap: () => open(AppRoutes.loyalty),
                  ),
                if (canOffers)
                  ListRow(
                    title: 'Customer segments',
                    subtitle: 'Group customers by what they order',
                    leading: const IconBadge(Icons.filter_alt_outlined),
                    onTap: () => open(AppRoutes.segments),
                  ),
                if (canOffers)
                  ListRow(
                    title: 'Campaigns',
                    subtitle: 'SMS and email offers, welcome and win back messages',
                    leading: const IconBadge(Icons.campaign_outlined),
                    onTap: () => open(AppRoutes.campaigns),
                  ),
              ],
            ),
            const SizedBox(height: Sp.xl),
          ],
          ListGroup(
            title: 'Menu tools',
            children: [
              ListRow(
                title: 'Availability',
                subtitle: 'Mark dishes sold out or available',
                leading: const IconBadge(Icons.block_rounded),
                onTap: () => open(AppRoutes.availability),
              ),
              if (canStock)
                ListRow(
                  title: 'Stock',
                  subtitle: 'Count dishes and see what is running low',
                  leading: const IconBadge(Icons.inventory_2_outlined),
                  onTap: () => open(AppRoutes.stock),
                ),
              ListRow(
                title: 'Bulk price update',
                subtitle: 'Raise or lower many prices at once',
                leading: const IconBadge(Icons.price_change_outlined),
                onTap: () => open(AppRoutes.bulkPrices),
              ),
              ListRow(
                title: 'Import and export',
                subtitle: 'Move your menu in and out with a CSV file',
                leading: const IconBadge(Icons.swap_vert_rounded),
                onTap: () => open(AppRoutes.importExport),
              ),
              ListRow(
                title: 'Customer preview',
                subtitle: 'See your menu the way customers do',
                leading: const IconBadge(Icons.visibility_outlined),
                onTap: () => open(AppRoutes.preview),
              ),
              ListRow(
                title: 'Trash',
                subtitle: 'Restore deleted dishes and categories',
                leading: const IconBadge(Icons.delete_outline_rounded),
                onTap: () => open(AppRoutes.trash),
              ),
            ],
          ),
          const SizedBox(height: Sp.xl),
          ListGroup(
            title: 'Account',
            children: [
              ListRow(
                title: 'Account and security',
                subtitle: 'Your details and password',
                leading: const IconBadge(Icons.person_outline_rounded),
                onTap: () => open(AppRoutes.account),
              ),
              ListRow(
                title: 'PIN lock',
                subtitle: 'Lock this screen and unlock it with a PIN',
                leading: const IconBadge(Icons.lock_outline_rounded),
                onTap: () => open(AppRoutes.pinLock),
              ),
              ListRow(
                title: 'Help',
                subtitle: 'Guides and answers',
                leading: const IconBadge(Icons.help_outline_rounded),
                onTap: () => open(AppRoutes.help),
              ),
              ListRow(
                title: 'Terms and privacy',
                leading: const IconBadge(Icons.description_outlined),
                onTap: () => open(AppRoutes.legal),
              ),
            ],
          ),
          const SizedBox(height: Sp.xl),
          AppButton(
            label: 'Sign out',
            icon: Icons.logout_rounded,
            kind: AppButtonKind.secondary,
            expand: true,
            onPressed: () => _signOut(context, ref),
          ),
        ],
      ),
    );
  }
}
