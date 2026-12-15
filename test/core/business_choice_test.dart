import 'package:ez_menu/core/session/business_choice.dart';
import 'package:ez_menu/core/session/models.dart';
import 'package:flutter_test/flutter_test.dart';

Business biz(String id) => Business(id: id, ownerId: 'owner', slug: 'slug-$id');

void main() {
  group('pickBusiness', () {
    test('nothing to pick from gives null', () {
      expect(pickBusiness(const <Business>[], null), isNull);
      expect(pickBusiness(const <Business>[], 'a'), isNull);
    });

    test('a person with one business always gets it', () {
      final list = [biz('a')];
      expect(pickBusiness(list, null)?.id, 'a');
      expect(pickBusiness(list, 'a')?.id, 'a');
      expect(pickBusiness(list, 'unknown')?.id, 'a');
    });

    test('the remembered business is used when it is still there', () {
      final list = [biz('a'), biz('b'), biz('c')];
      expect(pickBusiness(list, 'b')?.id, 'b');
      expect(pickBusiness(list, 'c')?.id, 'c');
    });

    test('without a choice, or with a choice that is gone, the first one is used', () {
      final list = [biz('a'), biz('b'), biz('c')];
      expect(pickBusiness(list, null)?.id, 'a');
      expect(pickBusiness(list, 'zz')?.id, 'a');
      expect(pickBusiness(list, '')?.id, 'a');
    });
  });

  group('isKnownBusiness', () {
    test('finds an id in the list', () {
      final list = [biz('a'), biz('b')];
      expect(isKnownBusiness(list, 'b'), isTrue);
      expect(isKnownBusiness(list, 'c'), isFalse);
      expect(isKnownBusiness(list, null), isFalse);
      expect(isKnownBusiness(const <Business>[], 'a'), isFalse);
    });
  });

  group('businessAfterRemoval', () {
    test('gives the first of the others', () {
      final list = [biz('a'), biz('b'), biz('c')];
      expect(businessAfterRemoval(list, 'a')?.id, 'b');
      expect(businessAfterRemoval(list, 'b')?.id, 'a');
      expect(businessAfterRemoval(list, 'zz')?.id, 'a');
    });

    test('gives null when it was the only one', () {
      expect(businessAfterRemoval([biz('a')], 'a'), isNull);
      expect(businessAfterRemoval(const <Business>[], 'a'), isNull);
    });
  });
}
