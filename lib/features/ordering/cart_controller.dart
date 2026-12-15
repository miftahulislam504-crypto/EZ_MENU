import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'cart_logic.dart';

/// The cart of one branch. It is saved on the device, so closing the page or
/// coming back later does not lose it. Prices in it are for display only.
class CartController extends ChangeNotifier {
  CartController(this.branchId);

  final String branchId;

  List<CartLine> _lines = const <CartLine>[];
  bool _loaded = false;
  bool _disposed = false;

  List<CartLine> get lines => _lines;
  bool get isEmpty => _lines.isEmpty;
  bool get loaded => _loaded;
  int get count => cartCount(_lines);
  double get estimate => cartEstimate(_lines);

  String get _key => 'cart_v1_$branchId';

  /// Reads the saved cart. Lines added before the read finishes are kept.
  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = decodeCart(prefs.getString(_key));
      var merged = saved;
      for (final line in _lines) {
        merged = cartAdd(merged, line).lines;
      }
      _lines = merged;
    } catch (_) {
      // Storage can be unavailable (private browsing); the cart still works.
    }
    _loaded = true;
    if (!_disposed) notifyListeners();
  }

  CartAddStatus add(CartLine line) {
    final result = cartAdd(_lines, line);
    _set(result.lines);
    return result.status;
  }

  void setQuantity(String id, int quantity) => _set(cartSetQuantity(_lines, id, quantity));

  void remove(String id) => _set(cartRemove(_lines, id));

  void removeMany(Iterable<String> ids) {
    final drop = ids.toSet();
    _set([for (final l in _lines) if (!drop.contains(l.id)) l]);
  }

  void setNote(String id, String? note) => _set(cartSetNote(_lines, id, note));

  void clear() => _set(const <CartLine>[]);

  void _set(List<CartLine> lines) {
    _lines = lines;
    if (!_disposed) notifyListeners();
    _save();
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_lines.isEmpty) {
        await prefs.remove(_key);
      } else {
        await prefs.setString(_key, encodeCart(_lines));
      }
    } catch (_) {
      // Not being able to save is not worth interrupting the customer for.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
