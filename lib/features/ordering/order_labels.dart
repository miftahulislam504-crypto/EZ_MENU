import '../../core/logic/money.dart';
import 'order_models.dart';

/// Wording for the ordering screens. The customer side is bilingual (the menu
/// switches between Bangla and English); the dashboard always passes
/// `bangla: false`.
String pick(bool bangla, String en, String bn) => bangla ? bn : en;

// ---- order type ----------------------------------------------------------------------

String orderTypeLabel(String? type, {required bool bangla}) {
  switch (type) {
    case 'dine_in':
      return pick(bangla, 'Dine-in', 'ডাইন-ইন');
    case 'takeaway':
      return pick(bangla, 'Takeaway', 'টেকঅ্যাওয়ে');
    case 'delivery':
      return pick(bangla, 'Delivery', 'ডেলিভারি');
  }
  return type ?? '';
}

String orderTypeHint(OrderType type, {required bool bangla}) {
  switch (type) {
    case OrderType.dineIn:
      return pick(bangla, 'Served at your table', 'টেবিলে পরিবেশন করা হবে');
    case OrderType.takeaway:
      return pick(bangla, 'Pick it up at the restaurant', 'রেস্টুরেন্ট থেকে নিয়ে যান');
    case OrderType.delivery:
      return pick(bangla, 'Brought to your address', 'আপনার ঠিকানায় পৌঁছে দেওয়া হবে');
  }
}

// ---- status --------------------------------------------------------------------------

String statusLabel(String status, {required bool bangla, String? orderType}) {
  switch (status) {
    case OrderStatus.pendingPayment:
      return pick(bangla, 'Awaiting payment', 'পেমেন্টের অপেক্ষায়');
    case OrderStatus.fresh:
      return pick(bangla, 'New', 'নতুন');
    case OrderStatus.confirmed:
      return pick(bangla, 'Accepted', 'গৃহীত');
    case OrderStatus.preparing:
      return pick(bangla, 'Preparing', 'তৈরি হচ্ছে');
    case OrderStatus.ready:
      if (orderType == 'takeaway') return pick(bangla, 'Ready for pickup', 'নেওয়ার জন্য প্রস্তুত');
      return pick(bangla, 'Ready', 'প্রস্তুত');
    case OrderStatus.outForDelivery:
      return pick(bangla, 'Out for delivery', 'ডেলিভারির পথে');
    case OrderStatus.served:
      if (orderType == 'delivery') return pick(bangla, 'Delivered', 'পৌঁছে গেছে');
      if (orderType == 'takeaway') return pick(bangla, 'Handed over', 'হস্তান্তর হয়েছে');
      return pick(bangla, 'Served', 'পরিবেশিত');
    case OrderStatus.completed:
      return pick(bangla, 'Completed', 'সম্পন্ন');
    case OrderStatus.cancelled:
      return pick(bangla, 'Cancelled', 'বাতিল');
    case OrderStatus.rejected:
      return pick(bangla, 'Declined', 'প্রত্যাখ্যাত');
  }
  return status;
}

/// The sentence at the top of the customer's order page.
String statusHeadline(OrderHeader order, {required bool bangla}) {
  switch (order.status) {
    case OrderStatus.pendingPayment:
      return pick(bangla, 'Complete the payment to confirm your order',
          'অর্ডার নিশ্চিত করতে পেমেন্ট সম্পন্ন করুন');
    case OrderStatus.fresh:
      return pick(bangla, 'Waiting for the restaurant to accept',
          'রেস্টুরেন্টের গ্রহণের অপেক্ষায়');
    case OrderStatus.confirmed:
      return pick(bangla, 'Your order is accepted', 'আপনার অর্ডার গৃহীত হয়েছে');
    case OrderStatus.preparing:
      return pick(bangla, 'Your food is being prepared', 'আপনার খাবার তৈরি হচ্ছে');
    case OrderStatus.ready:
      if (order.orderType == 'takeaway') {
        return pick(bangla, 'Ready for pickup', 'নেওয়ার জন্য প্রস্তুত');
      }
      if (order.orderType == 'delivery') {
        return pick(bangla, 'Ready, waiting for the rider', 'প্রস্তুত, রাইডারের অপেক্ষায়');
      }
      return pick(bangla, 'Ready, coming to your table', 'প্রস্তুত, টেবিলে আসছে');
    case OrderStatus.outForDelivery:
      return pick(bangla, 'On the way to you', 'আপনার কাছে আসছে');
    case OrderStatus.served:
    case OrderStatus.completed:
      if (order.orderType == 'delivery') {
        return pick(bangla, 'Delivered. Enjoy your meal', 'পৌঁছে গেছে। ভালো লাগুক');
      }
      return pick(bangla, 'Enjoy your meal', 'ভালোভাবে খান');
    case OrderStatus.cancelled:
      return pick(bangla, 'This order was cancelled', 'এই অর্ডারটি বাতিল হয়েছে');
    case OrderStatus.rejected:
      return pick(bangla, 'The restaurant could not accept this order',
          'রেস্টুরেন্ট এই অর্ডারটি নিতে পারেনি');
  }
  return statusLabel(order.status, bangla: bangla, orderType: order.orderType);
}

/// The steps shown in the progress line, per order type.
List<String> progressSteps(String? orderType) {
  switch (orderType) {
    case 'delivery':
      return const [
        OrderStatus.fresh,
        OrderStatus.confirmed,
        OrderStatus.preparing,
        OrderStatus.outForDelivery,
        OrderStatus.served,
      ];
    case 'takeaway':
      return const [
        OrderStatus.fresh,
        OrderStatus.confirmed,
        OrderStatus.preparing,
        OrderStatus.ready,
        OrderStatus.served,
      ];
    default:
      return const [
        OrderStatus.fresh,
        OrderStatus.confirmed,
        OrderStatus.preparing,
        OrderStatus.ready,
        OrderStatus.served,
      ];
  }
}

/// Position of [status] in [progressSteps]; `completed` counts as the last step,
/// an order waiting for payment as none, `ready` on a delivery as `preparing`.
int progressIndex(String status, String? orderType) {
  final steps = progressSteps(orderType);
  if (status == OrderStatus.completed) return steps.length - 1;
  if (status == OrderStatus.pendingPayment) return -1;
  var index = steps.indexOf(status);
  if (index < 0 && status == OrderStatus.ready) index = steps.indexOf(OrderStatus.preparing);
  return index;
}

String stepLabel(String status, {required bool bangla, String? orderType}) {
  if (status == OrderStatus.fresh) return pick(bangla, 'Placed', 'অর্ডার দেওয়া');
  return statusLabel(status, bangla: bangla, orderType: orderType);
}

// ---- payment -------------------------------------------------------------------------

String paymentStatusLabel(String status, {required bool bangla}) {
  switch (status) {
    case 'unpaid':
      return pick(bangla, 'Unpaid', 'অপরিশোধিত');
    case 'pending':
      return pick(bangla, 'Payment pending', 'পেমেন্ট চলমান');
    case 'partially_paid':
      return pick(bangla, 'Partly paid', 'আংশিক পরিশোধিত');
    case 'paid':
      return pick(bangla, 'Paid', 'পরিশোধিত');
    case 'failed':
      return pick(bangla, 'Payment failed', 'পেমেন্ট ব্যর্থ');
    case 'refunded':
      return pick(bangla, 'Refunded', 'ফেরত দেওয়া হয়েছে');
  }
  return status;
}

String paymentMethodLabel(String method, {required bool bangla, String? channel}) {
  switch (method) {
    case 'cash':
      return pick(bangla, 'Cash', 'নগদ');
    case 'card':
      return pick(bangla, 'Card', 'কার্ড');
    case 'mfs':
      return pick(bangla, 'Mobile banking', 'মোবাইল ব্যাংকিং');
    case 'online':
      final c = channel?.trim() ?? '';
      if (c.isNotEmpty) return pick(bangla, 'Online ($c)', 'অনলাইন ($c)');
      return pick(bangla, 'Online', 'অনলাইন');
    case 'other':
      return pick(bangla, 'Other', 'অন্যান্য');
  }
  return method;
}

// ---- why an order was refused ---------------------------------------------------------

/// Message for a `blockers` code from `quote_order` / `place_order`.
String blockerText(String code, {required bool bangla, double? minOrder, String currency = 'BDT'}) {
  switch (code) {
    case 'branch_not_found':
    case 'branch_inactive':
    case 'menu_unpublished':
      return pick(bangla, 'This restaurant is not taking orders right now.',
          'এই রেস্টুরেন্ট এখন অর্ডার নিচ্ছে না।');
    case 'ordering_disabled':
      return pick(bangla, 'Online ordering is switched off for this branch.',
          'এই শাখায় অনলাইন অর্ডার বন্ধ আছে।');
    case 'type_disabled':
      return pick(bangla, 'This kind of order is not available here.',
          'এই ধরনের অর্ডার এখানে পাওয়া যায় না।');
    case 'schedule_required':
      return pick(bangla, 'The restaurant is closed. Choose a time to order for later.',
          'রেস্টুরেন্ট এখন বন্ধ। পরে নেওয়ার জন্য একটি সময় বেছে নিন।');
    case 'temporarily_closed':
      return pick(bangla, 'The restaurant is temporarily closed.',
          'রেস্টুরেন্ট সাময়িকভাবে বন্ধ আছে।');
    case 'branch_closed':
      return pick(bangla, 'The restaurant is closed right now.', 'রেস্টুরেন্ট এখন বন্ধ আছে।');
    case 'schedule_not_allowed':
      return pick(bangla, 'Ordering for later is not available.',
          'পরে নেওয়ার অর্ডার করা যাবে না।');
    case 'schedule_too_soon':
      return pick(bangla, 'That time is too soon. Choose a later time.',
          'সময়টি খুব কাছের। আরও পরের সময় বেছে নিন।');
    case 'schedule_too_far':
      return pick(bangla, 'That time is too far ahead. Choose an earlier time.',
          'সময়টি অনেক দূরের। আগের কোনো সময় বেছে নিন।');
    case 'closed_at_time':
      return pick(bangla, 'The restaurant is closed at that time. Choose another time.',
          'ওই সময়ে রেস্টুরেন্ট বন্ধ থাকবে। অন্য সময় বেছে নিন।');
    case 'empty_cart':
      return pick(bangla, 'Your cart is empty.', 'আপনার কার্ট খালি।');
    case 'too_many_lines':
      return pick(bangla, 'Too many different items in one order. Please remove a few.',
          'একটি অর্ডারে অনেক বেশি আইটেম। কয়েকটি সরিয়ে দিন।');
    case 'zone_required':
      return pick(bangla, 'Choose your delivery area.', 'ডেলিভারি এলাকা বেছে নিন।');
    case 'zone_invalid':
      return pick(bangla, 'That delivery area is no longer available. Choose another.',
          'ওই ডেলিভারি এলাকা আর পাওয়া যায় না। অন্যটি বেছে নিন।');
    case 'min_order':
      final amount = minOrder == null || minOrder <= 0
          ? null
          : formatMoney(minOrder, currency: currency, bangla: bangla);
      if (amount == null) {
        return pick(bangla, 'The order is below the minimum amount.',
            'অর্ডারের পরিমাণ সর্বনিম্ন সীমার নিচে।');
      }
      return pick(bangla, 'The minimum order is $amount.', 'সর্বনিম্ন অর্ডার $amount।');
    case 'payment_unavailable':
      return pick(bangla, 'No payment method is available for this order type.',
          'এই অর্ডারের জন্য কোনো পেমেন্ট পদ্ধতি চালু নেই।');
    case 'table_required':
      return pick(bangla, 'Scan the QR code on your table to order for dine-in.',
          'ডাইন-ইনে অর্ডার করতে টেবিলের QR কোড স্ক্যান করুন।');
    case 'table_invalid':
      return pick(bangla, 'This table code is not valid any more. Scan it again.',
          'এই টেবিলের কোডটি আর কার্যকর নয়। আবার স্ক্যান করুন।');
    case 'name_required':
      return pick(bangla, 'Please enter your name.', 'আপনার নাম লিখুন।');
    case 'phone_required':
      return pick(bangla, 'Please enter your mobile number.', 'আপনার মোবাইল নম্বর লিখুন।');
    case 'phone_invalid':
      return pick(bangla, 'That mobile number does not look right (01XXXXXXXXX).',
          'মোবাইল নম্বরটি সঠিক মনে হচ্ছে না (01XXXXXXXXX)।');
    case 'address_required':
      return pick(bangla, 'Please enter your delivery address.', 'ডেলিভারির ঠিকানা লিখুন।');
    case 'payment_invalid':
      return pick(bangla, 'Choose how you want to pay.', 'কীভাবে পেমেন্ট করবেন তা বেছে নিন।');
    case 'online_required':
      return pick(bangla, 'This order must be paid online.',
          'এই অর্ডারের পেমেন্ট অনলাইনে করতে হবে।');
    case 'online_unavailable':
      return pick(bangla, 'Online payment is not available right now.',
          'অনলাইন পেমেন্ট এখন চালু নেই।');
    case 'too_many_orders':
      return pick(bangla, 'Too many orders in a short time. Please wait a few minutes.',
          'অল্প সময়ে অনেক অর্ডার হয়েছে। কয়েক মিনিট অপেক্ষা করুন।');
    case 'promo_invalid':
      return pick(bangla, 'The promo code cannot be used on this order. Remove it to continue.',
          'প্রোমো কোডটি এই অর্ডারে ব্যবহার করা যাচ্ছে না। এগিয়ে যেতে কোডটি সরিয়ে দিন।');
    case 'points_invalid':
      return pick(bangla, 'The points you chose cannot be used. Change them to continue.',
          'আপনার বেছে নেওয়া পয়েন্ট ব্যবহার করা যাচ্ছে না। এগিয়ে যেতে পয়েন্ট বদলান।');
  }
  return pick(bangla, 'This order cannot be placed right now.',
      'এই অর্ডারটি এখন দেওয়া যাচ্ছে না।');
}

/// Message for an `issues` code (a problem with one cart line).
String issueText(String code, {required bool bangla}) {
  switch (code) {
    case 'bad_quantity':
      return pick(bangla, 'Choose a quantity between 1 and 99.', '১ থেকে ৯৯ এর মধ্যে সংখ্যা দিন।');
    case 'item_removed':
      return pick(bangla, 'No longer on the menu.', 'মেনুতে আর নেই।');
    case 'sold_out':
      return pick(bangla, 'Sold out.', 'শেষ হয়ে গেছে।');
    case 'not_served_now':
      return pick(bangla, 'Not served at this time.', 'এই সময়ে পাওয়া যায় না।');
    case 'unknown_option':
    case 'option_unavailable':
      return pick(bangla, 'A choice you picked is not available. Edit this item.',
          'আপনার বেছে নেওয়া একটি অপশন নেই। আইটেমটি আবার বেছে নিন।');
    case 'option_required':
    case 'option_too_few':
      return pick(bangla, 'A required choice is missing. Edit this item.',
          'একটি প্রয়োজনীয় অপশন বাকি আছে। আইটেমটি আবার বেছে নিন।');
    case 'option_too_many':
      return pick(bangla, 'Too many choices picked. Edit this item.',
          'অনেকগুলো অপশন বেছে নেওয়া হয়েছে। আইটেমটি আবার বেছে নিন।');
    case 'combo_unavailable':
      return pick(bangla, 'This combo is not available right now.',
          'এই কম্বোটি এখন পাওয়া যাচ্ছে না।');
    case 'combo_item_unavailable':
      return pick(bangla, 'A dish in this combo is not available. Remove it and choose again.',
          'কম্বোর একটি খাবার এখন নেই। কম্বোটি সরিয়ে আবার বেছে নিন।');
    case 'combo_choice_required':
      return pick(bangla, 'A choice is missing in this combo. Remove it and choose again.',
          'কম্বোর একটি বাছাই বাকি আছে। কম্বোটি সরিয়ে আবার বেছে নিন।');
    case 'combo_choice_invalid':
      return pick(bangla, 'A choice in this combo is no longer valid. Remove it and choose again.',
          'কম্বোর একটি বাছাই আর কার্যকর নয়। কম্বোটি সরিয়ে আবার বেছে নিন।');
    case 'combo_too_many':
      return pick(bangla, 'Too many dishes chosen in this combo. Remove it and choose again.',
          'কম্বোতে অনেকগুলো খাবার বেছে নেওয়া হয়েছে। কম্বোটি সরিয়ে আবার বেছে নিন।');
  }
  return pick(bangla, 'This item cannot be ordered.', 'এই আইটেমটি অর্ডার করা যাচ্ছে না।');
}

/// Issues the customer can fix by removing the line.
bool issueMeansRemove(String code) =>
    code == 'item_removed' ||
    code == 'sold_out' ||
    code == 'not_served_now' ||
    code.startsWith('combo_');

// ---- promo codes and points -----------------------------------------------------------------

/// What to tell the customer about a typed promo code. Null when the code is fine
/// (`ok`) or nothing was typed.
String? promoStatusText(String? status, {required bool bangla, double? minOrder, String currency = 'BDT'}) {
  switch (status) {
    case null:
    case 'ok':
      return null;
    case 'better_offer':
      return pick(bangla, 'An offer already on your order saves you more, so the code was not added.',
          'আপনার অর্ডারে আগে থেকেই আরও বেশি ছাড় আছে, তাই কোডটি যোগ হয়নি।');
    case 'not_started':
      return pick(bangla, 'This code is not active yet.', 'এই কোডটি এখনও চালু হয়নি।');
    case 'expired':
      return pick(bangla, 'This code has expired.', 'এই কোডটির মেয়াদ শেষ।');
    case 'not_valid_now':
      return pick(bangla, 'This code does not work at this time of day.',
          'এই কোডটি এখন কাজ করবে না।');
    case 'wrong_branch':
      return pick(bangla, 'This code is not valid at this branch.', 'এই কোডটি এই শাখায় চলবে না।');
    case 'wrong_type':
      return pick(bangla, 'This code is not valid for this kind of order.',
          'এই ধরনের অর্ডারে কোডটি চলবে না।');
    case 'min_order':
      final amount = minOrder == null || minOrder <= 0
          ? null
          : formatMoney(minOrder, currency: currency, bangla: bangla);
      if (amount == null) {
        return pick(bangla, 'Add more to your order to use this code.',
            'কোডটি ব্যবহার করতে আরও কিছু যোগ করুন।');
      }
      return pick(bangla, 'Spend at least $amount to use this code.',
          'কোডটি ব্যবহার করতে কমপক্ষে $amount-এর অর্ডার করুন।');
    case 'login_required':
      return pick(bangla, 'Sign in to use this code.', 'এই কোড ব্যবহার করতে সাইন ইন করুন।');
    case 'not_eligible':
      return pick(bangla, 'This code is not available for your account.',
          'এই কোডটি আপনার অ্যাকাউন্টের জন্য নয়।');
    case 'limit_reached':
      return pick(bangla, 'This code has been fully used.', 'এই কোডটি পুরোপুরি ব্যবহার হয়ে গেছে।');
    case 'customer_limit':
      return pick(bangla, 'You have already used this code.', 'আপনি এই কোডটি আগেই ব্যবহার করেছেন।');
    case 'no_items':
      return pick(bangla, 'None of the dishes in your cart qualify for this code.',
          'আপনার কার্টের কোনো খাবারে এই কোড চলবে না।');
    case 'invalid':
    default:
      return pick(bangla, 'This code is not valid.', 'কোডটি সঠিক নয়।');
  }
}

/// What to tell the customer when the points they chose cannot be used. Null
/// when the points are fine or none were chosen.
String? pointsStatusText(String? status, {required bool bangla, int minPoints = 0, int maxPoints = 0}) {
  switch (status) {
    case null:
    case 'ok':
      return null;
    case 'not_enough_points':
      return pick(bangla, 'You do not have that many points.', 'আপনার এত পয়েন্ট নেই।');
    case 'below_minimum':
      return pick(bangla, 'Use at least $minPoints points at a time.',
          'একবারে কমপক্ষে $minPoints পয়েন্ট ব্যবহার করতে হবে।');
    case 'too_many_points':
      return pick(bangla, 'You can use up to $maxPoints points on this order.',
          'এই অর্ডারে সর্বোচ্চ $maxPoints পয়েন্ট ব্যবহার করা যাবে।');
    case 'login_required':
      return pick(bangla, 'Sign in to use your points.', 'পয়েন্ট ব্যবহার করতে সাইন ইন করুন।');
    case 'disabled':
    default:
      return pick(bangla, 'Points cannot be used on this order.',
          'এই অর্ডারে পয়েন্ট ব্যবহার করা যাবে না।');
  }
}

// ---- cancel / pay errors ----------------------------------------------------------------

String cancelErrorText(String? code, {required bool bangla}) {
  switch (code) {
    case 'already_accepted':
      return pick(bangla, 'The restaurant has already accepted this order. Please call them to change it.',
          'রেস্টুরেন্ট অর্ডারটি গ্রহণ করে ফেলেছে। পরিবর্তনের জন্য ফোন করুন।');
    case 'paid':
      return pick(bangla, 'This order is already paid. Please call the restaurant to cancel it.',
          'অর্ডারটির পেমেন্ট হয়ে গেছে। বাতিলের জন্য রেস্টুরেন্টে ফোন করুন।');
    case 'not_allowed':
      return pick(bangla, 'This restaurant does not allow cancelling from here. Please call them.',
          'এখান থেকে বাতিল করা যায় না। রেস্টুরেন্টে ফোন করুন।');
  }
  return pick(bangla, 'The order could not be cancelled.', 'অর্ডারটি বাতিল করা যায়নি।');
}

/// Why a call for the waiter or a bill request was refused.
String serviceErrorText(String? code, {required bool bangla}) {
  switch (code) {
    case 'disabled':
      return pick(bangla, 'This restaurant does not take this request from the page. Please ask a waiter.',
          'এই রেস্টুরেন্ট এখান থেকে অনুরোধ নেয় না। অনুগ্রহ করে ওয়েটারকে বলুন।');
    case 'no_bill':
      return pick(bangla, 'There is nothing to pay yet.', 'এখনও পরিশোধের মতো কিছু নেই।');
    case 'too_many':
      return pick(bangla, 'You have sent many requests. Please wait a few minutes or ask a waiter.',
          'আপনি অনেকবার অনুরোধ পাঠিয়েছেন। কয়েক মিনিট অপেক্ষা করুন বা ওয়েটারকে বলুন।');
    case 'table_not_found':
      return pick(bangla, 'We could not find your table. Please ask a waiter.',
          'আপনার টেবিল খুঁজে পাওয়া যায়নি। অনুগ্রহ করে ওয়েটারকে বলুন।');
  }
  return pick(bangla, 'The request could not be sent. Please try again.', 'অনুরোধ পাঠানো যায়নি। আবার চেষ্টা করুন।');
}

/// Why changing the time of a scheduled order was refused.
String rescheduleErrorText(String? code, {required bool bangla}) {
  switch (code) {
    case 'not_allowed':
      return pick(bangla, 'This restaurant does not allow changing the time here. Please call them.',
          'এখান থেকে সময় বদলানো যায় না। রেস্টুরেন্টে ফোন করুন।');
    case 'limit':
      return pick(bangla, 'The time was already changed 3 times. Please call the restaurant.',
          'সময় ইতিমধ্যে ৩ বার বদলানো হয়েছে। রেস্টুরেন্টে ফোন করুন।');
    case 'already_accepted':
      return pick(bangla, 'The restaurant has already accepted this order. Please call them to change the time.',
          'রেস্টুরেন্ট অর্ডারটি গ্রহণ করে ফেলেছে। সময় বদলাতে ফোন করুন।');
    case 'too_late':
      return pick(bangla, 'It is too late to change the time. Please call the restaurant.',
          'সময় বদলানোর সময় পেরিয়ে গেছে। রেস্টুরেন্টে ফোন করুন।');
    case 'too_soon':
      return pick(bangla, 'That time is too soon. Please choose a later time.',
          'এই সময়টি খুব কাছে। পরের কোনো সময় বেছে নিন।');
    case 'too_far':
      return pick(bangla, 'That time is too far ahead. Please choose an earlier day.',
          'এই সময়টি অনেক দূরে। আগের কোনো দিন বেছে নিন।');
    case 'closed_at_time':
      return pick(bangla, 'The restaurant is closed at that time. Please choose another time.',
          'ওই সময়ে রেস্টুরেন্ট বন্ধ থাকে। অন্য সময় বেছে নিন।');
    case 'slot_full':
      return pick(bangla, 'That time is fully booked. Please choose another time.',
          'ওই সময়ের বুকিং পূর্ণ। অন্য সময় বেছে নিন।');
    case 'not_scheduled':
      return pick(bangla, 'This order is not booked for a later time.', 'এই অর্ডারটি পরের কোনো সময়ের জন্য নয়।');
  }
  return pick(bangla, 'The time could not be changed.', 'সময় বদলানো যায়নি।');
}

String payResultText(String? result, {required bool bangla}) {
  switch (result) {
    case 'success':
      return pick(bangla, 'Payment received. Thank you.', 'পেমেন্ট পাওয়া গেছে। ধন্যবাদ।');
    case 'failed':
      return pick(bangla, 'The payment did not go through. You can try again.',
          'পেমেন্ট সম্পন্ন হয়নি। আবার চেষ্টা করতে পারেন।');
    case 'cancelled':
      return pick(bangla, 'You cancelled the payment. You can try again.',
          'আপনি পেমেন্ট বাতিল করেছেন। আবার চেষ্টা করতে পারেন।');
    case 'pending':
      return pick(bangla, 'Your payment is being checked. This page will update shortly.',
          'আপনার পেমেন্ট যাচাই হচ্ছে। পেজটি কিছুক্ষণের মধ্যে আপডেট হবে।');
  }
  return pick(bangla, 'We could not confirm the payment yet. If money was taken it will show here shortly.',
      'পেমেন্ট এখনও নিশ্চিত করা যায়নি। টাকা কাটা হয়ে থাকলে কিছুক্ষণের মধ্যে এখানে দেখা যাবে।');
}

// ---- dates and times ---------------------------------------------------------------------

const List<String> _monthsEn = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];
const List<String> _monthsBn = [
  'জানু', 'ফেব্রু', 'মার্চ', 'এপ্রিল', 'মে', 'জুন', 'জুলাই', 'আগস্ট', 'সেপ্টে', 'অক্টো', 'নভে', 'ডিসে',
];

/// "5:30 PM" / "৫:৩০ PM" (always the device's local time).
String formatClock(DateTime time, {bool bangla = false}) {
  final t = time.toLocal();
  final hour12 = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final minute = t.minute.toString().padLeft(2, '0');
  final suffix = t.hour < 12 ? 'AM' : 'PM';
  final text = '$hour12:$minute $suffix';
  return bangla ? toBanglaDigits(text) : text;
}

/// "24 Nov" / "২৪ নভে".
String formatDay(DateTime time, {bool bangla = false}) {
  final t = time.toLocal();
  final month = (bangla ? _monthsBn : _monthsEn)[t.month - 1];
  final text = '${t.day} $month';
  return bangla ? toBanglaDigits(text) : text;
}

bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

/// "Today, 5:30 PM", "Tomorrow, 1:00 PM" or "26 Nov, 1:00 PM".
String formatWhen(DateTime time, {bool bangla = false, DateTime? now}) {
  final t = time.toLocal();
  final today = (now ?? DateTime.now()).toLocal();
  final clock = formatClock(t, bangla: bangla);
  if (_sameDay(t, today)) return '${pick(bangla, 'Today', 'আজ')}, $clock';
  if (_sameDay(t, today.add(const Duration(days: 1)))) {
    return '${pick(bangla, 'Tomorrow', 'আগামীকাল')}, $clock';
  }
  return '${formatDay(t, bangla: bangla)}, $clock';
}

/// "25 min" / "1 hr 10 min".
String formatMinutes(int minutes, {bool bangla = false}) {
  if (minutes < 60) {
    final text = '$minutes ${pick(bangla, 'min', 'মিনিট')}';
    return bangla ? toBanglaDigits(text) : text;
  }
  final h = minutes ~/ 60;
  final m = minutes % 60;
  final text = m == 0
      ? '$h ${pick(bangla, 'hr', 'ঘণ্টা')}'
      : '$h ${pick(bangla, 'hr', 'ঘণ্টা')} $m ${pick(bangla, 'min', 'মিনিট')}';
  return bangla ? toBanglaDigits(text) : text;
}

/// "just now", "5 min ago", "2 hr ago", then the day.
String formatAgo(DateTime time, {bool bangla = false, DateTime? now}) {
  final reference = now ?? DateTime.now();
  final diff = reference.difference(time);
  if (diff.inSeconds < 60) return pick(bangla, 'just now', 'এইমাত্র');
  if (diff.inMinutes < 60) {
    final text = '${diff.inMinutes} ${pick(bangla, 'min ago', 'মিনিট আগে')}';
    return bangla ? toBanglaDigits(text) : text;
  }
  if (diff.inHours < 24) {
    final text = '${diff.inHours} ${pick(bangla, 'hr ago', 'ঘণ্টা আগে')}';
    return bangla ? toBanglaDigits(text) : text;
  }
  return formatWhen(time, bangla: bangla, now: now);
}
