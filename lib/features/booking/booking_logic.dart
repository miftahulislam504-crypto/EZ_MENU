import '../../core/logic/bd_phone.dart';
import '../ordering/order_labels.dart' show pick;
import 'booking_models.dart';

/// A reason code of `create_reservation`, as a sentence for the guest.
String bookingErrorText(String? code, {required bool bangla}) {
  switch (code) {
    case 'disabled':
      return pick(bangla, 'This restaurant is not taking online bookings right now.', 'এই রেস্টুরেন্ট এখন অনলাইনে বুকিং নিচ্ছে না।');
    case 'name_required':
      return pick(bangla, 'Please enter your name.', 'আপনার নাম লিখুন।');
    case 'phone_invalid':
      return pick(bangla, 'Enter a valid mobile number, for example 01712345678.', 'সঠিক মোবাইল নম্বর দিন, যেমন 01712345678।');
    case 'guests_invalid':
      return pick(bangla, 'The number of guests is not allowed.', 'অতিথির সংখ্যা অনুমোদিত নয়।');
    case 'too_soon':
      return pick(bangla, 'That time is too soon. Choose a later time.', 'সময়টি খুব কাছে। পরের কোনো সময় বেছে নিন।');
    case 'too_far':
      return pick(bangla, 'That day is too far ahead to book.', 'এত আগে বুকিং নেওয়া যায় না।');
    case 'time_invalid':
      return pick(bangla, 'Choose one of the times shown.', 'দেখানো সময়গুলোর একটি বেছে নিন।');
    case 'closed_then':
      return pick(bangla, 'The restaurant is closed at that time.', 'ওই সময়ে রেস্টুরেন্ট বন্ধ থাকে।');
    case 'too_many_open':
      return pick(
        bangla,
        'You already have the most open bookings this number can have. Cancel one or wait until it is over.',
        'এই নম্বরে সর্বোচ্চ সংখ্যক বুকিং খোলা আছে। একটি বাতিল করুন বা শেষ হওয়া পর্যন্ত অপেক্ষা করুন।',
      );
    case 'unavailable':
      return pick(bangla, 'No table is free at that time. Try another time.', 'ওই সময়ে কোনো টেবিল খালি নেই। অন্য সময় দেখুন।');
    default:
      return pick(bangla, 'The booking could not be made. Please try again.', 'বুকিং করা যায়নি। আবার চেষ্টা করুন।');
  }
}

/// The wording and tone of a booking state.
({String label, String text, String tone}) bookingStatusInfo(String status, {required bool bangla}) {
  switch (status) {
    case 'requested':
      return (
        label: pick(bangla, 'Waiting for the restaurant', 'রেস্টুরেন্টের উত্তরের অপেক্ষায়'),
        text: pick(bangla, 'We sent your request. You will get a message when the restaurant answers.', 'আপনার অনুরোধ পাঠানো হয়েছে। রেস্টুরেন্ট উত্তর দিলে বার্তা পাবেন।'),
        tone: 'wait',
      );
    case 'confirmed':
      return (
        label: pick(bangla, 'Confirmed', 'নিশ্চিত'),
        text: pick(bangla, 'Your table is booked. Please arrive on time.', 'আপনার টেবিল বুক হয়েছে। সময়মতো আসুন।'),
        tone: 'ok',
      );
    case 'seated':
      return (
        label: pick(bangla, 'You are seated', 'আপনারা বসেছেন'),
        text: pick(bangla, 'Enjoy your meal.', 'ভালো খাবার উপভোগ করুন।'),
        tone: 'ok',
      );
    case 'completed':
      return (
        label: pick(bangla, 'Completed', 'সম্পন্ন'),
        text: pick(bangla, 'Thank you for visiting.', 'আসার জন্য ধন্যবাদ।'),
        tone: 'neutral',
      );
    case 'rejected':
      return (
        label: pick(bangla, 'Not available', 'সম্ভব হয়নি'),
        text: pick(bangla, 'The restaurant could not take this booking.', 'রেস্টুরেন্ট এই বুকিং নিতে পারেনি।'),
        tone: 'bad',
      );
    case 'cancelled':
      return (
        label: pick(bangla, 'Cancelled', 'বাতিল'),
        text: pick(bangla, 'This booking was cancelled.', 'এই বুকিং বাতিল করা হয়েছে।'),
        tone: 'neutral',
      );
    case 'no_show':
      return (
        label: pick(bangla, 'Missed', 'আসেননি'),
        text: pick(bangla, 'The table was held but the guests did not arrive.', 'টেবিল ধরে রাখা হয়েছিল কিন্তু আপনারা আসেননি।'),
        tone: 'bad',
      );
    default:
      return (label: status, text: '', tone: 'neutral');
  }
}

/// What is wrong with the booking form, as a sentence, or null.
String? validateBookingForm({
  required String name,
  required String phone,
  required String guests,
  required BookingInfo info,
  required bool bangla,
}) {
  if (name.trim().isEmpty) return bookingErrorText('name_required', bangla: bangla);
  if (!BdPhone.isValid(phone)) return bookingErrorText('phone_invalid', bangla: bangla);
  final g = int.tryParse(BdPhone.asciiDigits(guests).trim());
  if (g == null || g < info.minGuests || g > info.maxGuests) {
    return pick(
      bangla,
      'Guests must be from ${info.minGuests} to ${info.maxGuests}.',
      'অতিথি ${info.minGuests} থেকে ${info.maxGuests} জন হতে হবে।',
    );
  }
  return null;
}

/// The first day guests can book: today, or tomorrow when the notice time has
/// already pushed every time of today out of reach.
DateTime firstBookableDay(DateTime now, BookingInfo info) {
  final earliest = now.add(Duration(minutes: info.minNoticeMin));
  return DateTime(earliest.year, earliest.month, earliest.day);
}

/// The days shown as chips: from the first bookable day, [count] days, but not
/// beyond what the restaurant allows.
List<DateTime> bookingDays(DateTime now, BookingInfo info, {int count = 7}) {
  final first = firstBookableDay(now, info);
  final last = DateTime(now.year, now.month, now.day + info.maxDaysAhead);
  final days = <DateTime>[];
  for (var i = 0; i < count; i++) {
    final d = DateTime(first.year, first.month, first.day + i);
    if (d.isAfter(last)) break;
    days.add(d);
  }
  return days;
}

/// "Today", "Tomorrow" or "Sat 12 Dec".
String bookingDayLabel(DateTime day, DateTime now, {required bool bangla}) {
  final today = DateTime(now.year, now.month, now.day);
  final diff = DateTime(day.year, day.month, day.day).difference(today).inDays;
  if (diff == 0) return pick(bangla, 'Today', 'আজ');
  if (diff == 1) return pick(bangla, 'Tomorrow', 'আগামীকাল');
  const en = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const bn = ['সোম', 'মঙ্গল', 'বুধ', 'বৃহঃ', 'শুক্র', 'শনি', 'রবি'];
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  const monthsBn = ['জানু', 'ফেব্রু', 'মার্চ', 'এপ্রিল', 'মে', 'জুন', 'জুলাই', 'আগস্ট', 'সেপ্টে', 'অক্টো', 'নভে', 'ডিসে'];
  final w = (bangla ? bn : en)[day.weekday - 1];
  final m = (bangla ? monthsBn : months)[day.month - 1];
  return '$w ${day.day} $m';
}
