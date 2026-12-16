/// Every path in the app. Screens navigate with these constants so a path is
/// never typed twice.
class AppRoutes {
  const AppRoutes._();

  // Start and auth
  static const String splash = '/splash';
  static const String login = '/login';
  static const String signup = '/signup';
  static const String verify = '/verify';
  static const String forgotPassword = '/forgot-password';

  // First-run setup
  static const String onboarding = '/onboarding';

  // Dashboard tabs
  static const String home = '/home';
  static const String orders = '/orders';
  static String orderDetail(String id) => '/orders/$id';
  static const String menu = '/menu';
  static const String qr = '/qr';
  static const String more = '/more';

  // Orders extras (Phase 3). They sit under the Orders tab; the fixed words
  // are declared before the `:id` route so they are never read as an order id.
  static const String orderNew = '/orders/new';

  /// The staff order builder. [type] is dine_in, takeaway or delivery; [tableId]
  /// and [sessionId] seat the order; [copyOf] starts from an earlier order;
  /// [addTo] adds dishes to a running order instead of making a new one.
  static String orderNewFor({
    String? type,
    String? tableId,
    String? sessionId,
    String? copyOf,
    String? addTo,
  }) {
    final query = <String, String>{
      if (type != null) 'type': type,
      if (tableId != null) 'table': tableId,
      if (sessionId != null) 'session': sessionId,
      if (copyOf != null) 'copy': copyOf,
      'add': ?addTo,
    };
    return Uri(path: orderNew, queryParameters: query.isEmpty ? null : query).toString();
  }

  static const String delivery = '/orders/delivery';
  static const String riders = '/orders/delivery/riders';
  static const String deliveryStats = '/orders/delivery/stats';
  static const String scheduled = '/orders/scheduled';

  // Kitchen tab (Phase 3)
  static const String kitchen = '/kitchen';
  static const String kitchenStations = '/kitchen/stations';
  static const String kitchenPerformance = '/kitchen/performance';
  static const String soldOut = '/kitchen/sold-out';

  // Kitchen routing and printing (Phase 5)
  static const String kitchenRouting = '/kitchen/routing';
  static const String printers = '/kitchen/printers';
  static const String printQueue = '/kitchen/print-queue';

  // Tables tab (Phase 3)
  static const String tables = '/tables';
  static const String floors = '/tables/floors';
  static String tableSession(String id) => '/tables/session/$id';
  static const String serviceRequests = '/tables/requests';
  static const String waiterBoard = '/tables/waiter';
  static const String waiterPerformance = '/tables/waiters';

  // Menu
  static const String categories = '/menu/categories';
  static const String categoryNew = '/menu/categories/new';
  static String categoryEdit(String id) => '/menu/categories/$id';
  static const String items = '/menu/items';
  static const String itemNew = '/menu/items/new';
  static String itemEdit(String id) => '/menu/items/$id';
  static const String availability = '/menu/availability';
  static const String stock = '/menu/stock';
  static const String bulkPrices = '/menu/bulk-prices';
  static const String importExport = '/menu/import-export';
  static const String trash = '/menu/trash';
  static const String preview = '/menu/preview';

  // QR and tables
  static String qrDetail(String id) => '/qr/code/$id';
  static const String qrPrint = '/qr/print';
  static const String tableNew = '/qr/tables/new';
  static String tableEdit(String id) => '/qr/tables/$id';

  // More
  static const String profile = '/more/profile';
  static const String branding = '/more/branding';
  static const String publicLink = '/more/public-link';
  static const String branches = '/more/branches';
  static const String branchNew = '/more/branches/new';
  static String branchEdit(String id) => '/more/branches/$id';
  static String branchHours(String id) => '/more/branches/$id/hours';
  static const String orderSettings = '/more/order-settings';
  static const String paymentSettings = '/more/payment-settings';
  static const String deliverySettings = '/more/delivery-settings';
  static const String orderAlerts = '/more/order-alerts';
  static const String operationsSettings = '/more/operations-settings';

  // Team (Phase 3)
  static const String staff = '/more/staff';
  static const String staffInvite = '/more/staff/invite';
  static String staffMember(String userId) => '/more/staff/member/$userId';
  static const String roles = '/more/roles';
  static const String roleNew = '/more/roles/new';
  static String roleEdit(String id) => '/more/roles/$id';
  static const String activityLog = '/more/activity';
  static const String pinLock = '/more/pin';
  static const String account = '/more/account';
  static const String help = '/more/help';
  static const String legal = '/more/legal';

  // Growth (Phase 4). Offers, combos, customers, loyalty, feedback and reports
  // sit under More; reservations sit under the Tables tab. The fixed words are
  // declared before the `:id` routes.
  static const String offers = '/more/offers';
  static const String offerNew = '/more/offers/new';
  static String offerEdit(String id) => '/more/offers/$id';
  static const String combos = '/more/combos';
  static const String comboNew = '/more/combos/new';
  static String comboEdit(String id) => '/more/combos/$id';
  static const String customers = '/more/customers';
  static String customerDetail(String id) => '/more/customers/$id';
  static const String loyalty = '/more/loyalty';
  // Segments and campaigns (Phase 5)
  static const String segments = '/more/segments';
  static const String campaigns = '/more/campaigns';
  static const String feedback = '/more/feedback';
  static const String reports = '/more/reports';
  static const String reportSales = '/more/reports/sales';
  static const String reportItems = '/more/reports/items';
  static const String reportPayments = '/more/reports/payments';
  static const String reportCustomers = '/more/reports/customers';
  static const String reportDemand = '/more/reports/demand';
  static const String reportBranches = '/more/reports/branches';
  // Insights, exports and scheduled reports (Phase 5)
  static const String insights = '/more/reports/insights';
  static const String heatmap = '/more/reports/heatmap';
  static const String menuEngineering = '/more/reports/menu-engineering';
  static const String exportCenter = '/more/reports/export';
  static const String reportSchedules = '/more/reports/schedules';
  // Brands and integrations (Phase 5)
  static const String brands = '/more/brands';
  static const String integrations = '/more/integrations';
  static const String reservations = '/tables/reservations';
  static const String reservationNew = '/tables/reservations/new';
  static const String reservationSettings = '/tables/reservations/settings';
  static String reservationDetail(String id) => '/tables/reservations/$id';

  // Customer menu (public, no sign in)
  static const String publicMenuPrefix = '/m';
  static const String publicQrPrefix = '/q';

  static String publicMenu(String businessSlug, [String? branchSlug]) =>
      branchSlug == null ? '/m/$businessSlug' : '/m/$businessSlug/$branchSlug';

  static String publicQr(String token) => '/q/$token';

  // Customer order page (public): follow, pay for and get the receipt of one
  // order. The secret token in the address is the only key to it.
  static const String publicOrderPrefix = '/o';

  static String publicOrder(String token) => '/o/$token';

  // Customer reservation page (public): follow or cancel one table booking.
  static const String publicReservationPrefix = '/r';

  static String publicReservation(String token) => '/r/$token';

  /// Paths a signed-out person may open.
  static bool isPublic(String path) =>
      path.startsWith('$publicMenuPrefix/') ||
      path.startsWith('$publicQrPrefix/') ||
      path.startsWith('$publicOrderPrefix/') ||
      path.startsWith('$publicReservationPrefix/');

  static bool isAuthPath(String path) =>
      path == login ||
      path == signup ||
      path == verify ||
      path == forgotPassword;
}
