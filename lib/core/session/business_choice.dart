import 'models.dart';

/// Which business the dashboard works on.
///
/// A person with one business always gets that one. A person with several gets the one they
/// chose last, and the oldest one (the first in the list) when that choice is gone, was never
/// made, or belongs to another account that used this device before.
Business? pickBusiness(List<Business> list, String? selectedId) {
  if (list.isEmpty) return null;
  if (selectedId != null) {
    for (final business in list) {
      if (business.id == selectedId) return business;
    }
  }
  return list.first;
}

/// True when [id] is one of the businesses in [list].
bool isKnownBusiness(List<Business> list, String? id) {
  if (id == null) return false;
  for (final business in list) {
    if (business.id == id) return true;
  }
  return false;
}

/// The business to fall back on after [removedId] is no longer available: the first of the
/// others, or null when it was the only one.
Business? businessAfterRemoval(List<Business> list, String removedId) {
  for (final business in list) {
    if (business.id != removedId) return business;
  }
  return null;
}
