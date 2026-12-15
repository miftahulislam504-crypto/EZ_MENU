// A tiny stand-in for package:flutter_test.
//
// It supports test, group, setUp, tearDown, expect and the matchers the unit
// tests of this project use. It is NOT part of the app. It exists so the
// pure-Dart logic tests can run where the Flutter SDK is not installed
// (see tools/dart-verify/README.md). With the real SDK, `flutter test` is
// the way to run the tests.
import 'dart:async';
import 'dart:io';

class TestFailure implements Exception {
  TestFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

typedef _Body = FutureOr<void> Function();

class _Case {
  _Case(this.name, this.body, this.setUps, this.tearDowns, this.skip);
  final String name;
  final _Body body;
  final List<_Body> setUps;
  final List<_Body> tearDowns;
  final bool skip;
}

final List<_Case> _cases = [];
final List<String> _groupNames = [];
final List<List<_Body>> _setUpStack = [[]];
final List<List<_Body>> _tearDownStack = [[]];
bool _scheduled = false;

void _schedule() {
  if (_scheduled) return;
  _scheduled = true;
  Future(() async {
    var passed = 0;
    var failed = 0;
    var skipped = 0;
    for (final c in _cases) {
      if (c.skip) {
        skipped++;
        continue;
      }
      try {
        for (final s in c.setUps) {
          await s();
        }
        await c.body();
        for (final t in c.tearDowns.reversed) {
          await t();
        }
        passed++;
      } catch (e, st) {
        failed++;
        stdout.writeln('FAILED: ${c.name}\n  $e');
        if (e is! TestFailure) stdout.writeln('$st');
      }
    }
    stdout.writeln('RESULT passed=$passed failed=$failed skipped=$skipped');
    exit(failed > 0 ? 1 : 0);
  });
}

void test(String description, _Body body, {Object? skip, Object? tags, Object? timeout}) {
  _schedule();
  final name = [..._groupNames, description].join(' ');
  _cases.add(_Case(
    name,
    body,
    [for (final l in _setUpStack) ...l],
    [for (final l in _tearDownStack) ...l],
    skip != null && skip != false,
  ));
}

void group(String description, void Function() body, {Object? skip, Object? tags}) {
  _groupNames.add(description);
  _setUpStack.add([]);
  _tearDownStack.add([]);
  try {
    body();
  } finally {
    _groupNames.removeLast();
    _setUpStack.removeLast();
    _tearDownStack.removeLast();
  }
}

void setUp(_Body body) => _setUpStack.last.add(body);
void tearDown(_Body body) => _tearDownStack.last.add(body);
void setUpAll(_Body body) {
  var done = false;
  _setUpStack.last.add(() async {
    if (done) return;
    done = true;
    await body();
  });
}
void tearDownAll(_Body body) {}

Never fail(String message) => throw TestFailure(message);

// ---------------------------------------------------------------------------
// Matchers
// ---------------------------------------------------------------------------
class Matcher {
  const Matcher(this.description, this._matches);
  final String description;
  final bool Function(dynamic actual) _matches;
  bool matches(dynamic actual) => _matches(actual);
}

Matcher _wrap(Object? m) => m is Matcher ? m : equals(m);

String _show(Object? v) {
  if (v is String) return "'$v'";
  return '$v';
}

bool _deepEq(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final k in a.keys) {
      if (!b.containsKey(k) || !_deepEq(a[k], b[k])) return false;
    }
    return true;
  }
  if (a is Set && b is Set) {
    if (a.length != b.length) return false;
    return a.every(b.contains);
  }
  if (a is Iterable && b is Iterable && a is! Set && b is! Set) {
    final x = a.toList();
    final y = b.toList();
    if (x.length != y.length) return false;
    for (var i = 0; i < x.length; i++) {
      if (!_deepEq(x[i], y[i])) return false;
    }
    return true;
  }
  return a == b;
}

Matcher equals(Object? expected) => Matcher('equals ${_show(expected)}', (a) => _deepEq(a, expected));
const Matcher isTrue = Matcher('true', _isTrue);
bool _isTrue(dynamic a) => a == true;
const Matcher isFalse = Matcher('false', _isFalse);
bool _isFalse(dynamic a) => a == false;
const Matcher isNull = Matcher('null', _isNull);
bool _isNull(dynamic a) => a == null;
const Matcher isNotNull = Matcher('not null', _isNotNull);
bool _isNotNull(dynamic a) => a != null;
const Matcher isEmpty = Matcher('empty', _isEmpty);
bool _isEmpty(dynamic a) {
  if (a is String) return a.isEmpty;
  if (a is Iterable) return a.isEmpty;
  if (a is Map) return a.isEmpty;
  return false;
}

const Matcher isNotEmpty = Matcher('not empty', _isNotEmpty);
bool _isNotEmpty(dynamic a) {
  if (a is String) return a.isNotEmpty;
  if (a is Iterable) return a.isNotEmpty;
  if (a is Map) return a.isNotEmpty;
  return false;
}

const Matcher anything = Matcher('anything', _anything);
bool _anything(dynamic a) => true;
const Matcher isNaN = Matcher('NaN', _isNaN);
bool _isNaN(dynamic a) => a is num && a.isNaN;
bool _isNonNeg(Object? a) => a is num && a >= 0;
const Matcher isNonNegative = Matcher('non-negative', _isNonNeg);
const Matcher isZero = Matcher('zero', _isZero);
bool _isZero(dynamic a) => a is num && a == 0;
const Matcher isList = Matcher('a List', _isList);
bool _isList(dynamic a) => a is List;
const Matcher isMap = Matcher('a Map', _isMap);
bool _isMap(dynamic a) => a is Map;

Matcher isNot(Object? m) {
  final w = _wrap(m);
  return Matcher('not ${w.description}', (a) => !w.matches(a));
}

Matcher same(Object? expected) => Matcher('same instance', (a) => identical(a, expected));

Matcher contains(Object? expected) => Matcher('contains ${_show(expected)}', (a) {
      if (a is String) return expected is Pattern && a.contains(expected);
      if (a is Map) return a.containsKey(expected);
      if (a is Iterable) {
        final m = expected is Matcher ? expected : null;
        return a.any((e) => m != null ? m.matches(e) : _deepEq(e, expected));
      }
      return false;
    });

Matcher containsAll(Iterable<Object?> items) => Matcher('contains all', (a) {
      if (a is! Iterable) return false;
      return items.every((i) => a.any((e) => _deepEq(e, i)));
    });

Matcher hasLength(Object? m) {
  final w = _wrap(m);
  return Matcher('has length ${w.description}', (a) {
    if (a is Iterable) return w.matches(a.length);
    if (a is Map) return w.matches(a.length);
    if (a is String) return w.matches(a.length);
    return false;
  });
}

Matcher startsWith(String s) => Matcher('starts with $s', (a) => a is String && a.startsWith(s));
Matcher endsWith(String s) => Matcher('ends with $s', (a) => a is String && a.endsWith(s));
Matcher closeTo(num v, num delta) => Matcher('close to $v', (a) => a is num && (a - v).abs() <= delta);
Matcher lessThan(num v) => Matcher('< $v', (a) => a is num && a < v);
Matcher greaterThan(num v) => Matcher('> $v', (a) => a is num && a > v);
Matcher lessThanOrEqualTo(num v) => Matcher('<= $v', (a) => a is num && a <= v);
Matcher greaterThanOrEqualTo(num v) => Matcher('>= $v', (a) => a is num && a >= v);
Matcher inInclusiveRange(num lo, num hi) => Matcher('in [$lo, $hi]', (a) => a is num && a >= lo && a <= hi);
Matcher orderedEquals(Iterable<Object?> e) => Matcher('ordered equals', (a) => _deepEq(a, e));
Matcher unorderedEquals(Iterable<Object?> e) => Matcher('unordered equals', (a) {
      if (a is! Iterable) return false;
      final rest = a.toList();
      for (final x in e) {
        final i = rest.indexWhere((y) => _deepEq(x, y));
        if (i < 0) return false;
        rest.removeAt(i);
      }
      return rest.isEmpty;
    });
Matcher everyElement(Object? m) {
  final w = _wrap(m);
  return Matcher('every element ${w.description}', (a) => a is Iterable && a.every(w.matches));
}

Matcher anyOf(List<Object?> ms) => Matcher('any of', (a) => ms.map(_wrap).any((m) => m.matches(a)));
Matcher allOf(List<Object?> ms) => Matcher('all of', (a) => ms.map(_wrap).every((m) => m.matches(a)));
Matcher predicate<T>(bool Function(T) f, [String d = 'satisfies predicate']) =>
    Matcher(d, (a) => a is T && f(a));

class TypeMatcher<T> extends Matcher {
  TypeMatcher() : super('is a $T', _isT<T>);
  Matcher having(Object? Function(T) f, String name, Object? matcher) {
    final w = _wrap(matcher);
    return Matcher('$T with $name ${w.description}', (a) => a is T && w.matches(f(a)));
  }
}

bool _isT<T>(dynamic a) => a is T;
TypeMatcher<T> isA<T>() => TypeMatcher<T>();

Matcher throwsA(Object? m) {
  final w = _wrap(m);
  return Matcher('throws ${w.description}', (a) {
    if (a is! Function) return false;
    try {
      a();
    } catch (e) {
      return w.matches(e);
    }
    return false;
  });
}

final Matcher throwsArgumentError = throwsA(isA<ArgumentError>());
final Matcher throwsStateError = throwsA(isA<StateError>());
final Matcher throwsFormatException = throwsA(isA<FormatException>());
final Matcher returnsNormally = Matcher('returns normally', (a) {
  if (a is! Function) return false;
  try {
    a();
    return true;
  } catch (_) {
    return false;
  }
});

void expect(Object? actual, Object? matcher, {String? reason}) {
  final m = _wrap(matcher);
  if (!m.matches(actual)) {
    throw TestFailure('Expected: ${m.description}\n    Actual: ${_show(actual)}${reason == null ? '' : '\n    Reason: $reason'}');
  }
}
