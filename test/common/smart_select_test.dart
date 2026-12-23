import 'package:fl_clash/common/smart_select.dart';
import 'package:flutter_test/flutter_test.dart';

SmartCandidate node(String name, int delay, [double? speed]) =>
    SmartCandidate(name: name, delay: delay, speed: speed);

void main() {
  group('smartPick', () {
    test('returns null without live candidates', () {
      expect(smartPick(const []), isNull);
      expect(smartPick([node('a', 0, 5), node('b', -1, 5)]), isNull);
    });

    test('tier caps at 300ms when the fastest is quick', () {
      final pick = smartPick([
        node('low-delay', 60, 2),
        node('fast', 150, 10),
        node('far', 600, 20),
      ]);
      expect(pick?.name, 'fast');
      expect(pick?.allUnknown, isFalse);
    });

    test('tier widens to twice the fastest delay', () {
      final pick = smartPick([node('a', 250, 2), node('b', 500, 10)]);
      expect(pick?.name, 'b');
      final outside = smartPick([node('a', 250, 2), node('b', 501, 10)]);
      expect(outside?.name, 'a');
    });

    test('unknown speed is estimated as the tier median', () {
      final pick = smartPick([
        node('known-slow', 80, 1),
        node('unknown', 90),
        node('known-fast', 100, 9),
      ]);
      expect(pick?.medianSpeed, 5);
      expect(pick?.name, 'known-fast');
      final unknownWins = smartPick([
        node('known-slow', 80, 1),
        node('unknown', 70),
        node('known-fast', 100, 9),
      ]);
      expect(unknownWins?.name, 'known-fast');
    });

    test('close speeds prefer the lower delay', () {
      final pick = smartPick([node('a', 200, 10), node('b', 100, 9.5)]);
      expect(pick?.name, 'b');
      final clear = smartPick([node('a', 200, 10), node('b', 100, 8)]);
      expect(clear?.name, 'a');
    });

    test('all unknown falls back to lowest tier delay', () {
      final pick = smartPick([node('a', 200), node('b', 100), node('c', 50)]);
      expect(pick?.name, 'c');
      expect(pick?.allUnknown, isTrue);
    });

    test('failed speed (0) counts as unknown', () {
      final pick = smartPick([node('cf', 80, 0), node('vps', 90, 4)]);
      expect(pick?.allUnknown, isFalse);
      expect(pick?.medianSpeed, 4);
    });
  });
}
