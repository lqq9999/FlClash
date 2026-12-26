import 'package:fl_clash/common/hide_timeout_debounce.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('HideTimeoutDebounce', () {
    const url = 'https://default.test';

    bool hidden(HideTimeoutDebounce debounce) =>
        debounce.hiddenByKey[(url, 'node')] ?? false;

    bool record(HideTimeoutDebounce debounce, int value, int nowMillis) {
      return debounce.record(
        testUrl: url,
        proxyName: 'node',
        value: value,
        nowMillis: nowMillis,
      );
    }

    test('timeout hides at once, two successes bring it back', () {
      final debounce = HideTimeoutDebounce();
      expect(record(debounce, 120, 0), isFalse);
      expect(hidden(debounce), isFalse);
      expect(record(debounce, -1, 30000), isTrue);
      expect(hidden(debounce), isTrue);
      expect(record(debounce, 130, 60000), isFalse);
      expect(hidden(debounce), isTrue);
      expect(record(debounce, 125, 90000), isTrue);
      expect(hidden(debounce), isFalse);
    });

    test('same-round duplicate successes count once', () {
      final debounce = HideTimeoutDebounce();
      record(debounce, -1, 0);
      record(debounce, 130, 30000);
      record(debounce, 128, 32000);
      record(debounce, 131, 35000);
      expect(hidden(debounce), isTrue);
      record(debounce, 129, 60000);
      expect(hidden(debounce), isFalse);
    });

    test('flapping on the timeout edge never reappears', () {
      final debounce = HideTimeoutDebounce();
      var now = 0;
      for (var round = 0; round < 10; round++) {
        record(debounce, -1, now);
        expect(hidden(debounce), isTrue);
        now += 30000;
        record(debounce, 900, now);
        expect(hidden(debounce), isTrue);
        now += 30000;
      }
    });

    test('a timeout between successes resets the streak', () {
      final debounce = HideTimeoutDebounce();
      record(debounce, -1, 0);
      record(debounce, 130, 30000);
      record(debounce, -2, 60000);
      record(debounce, 130, 90000);
      expect(hidden(debounce), isTrue);
      record(debounce, 130, 120000);
      expect(hidden(debounce), isFalse);
    });

    test('clear forgets every proxy', () {
      final debounce = HideTimeoutDebounce();
      record(debounce, -1, 0);
      debounce.clear();
      expect(debounce.hiddenByKey, isEmpty);
    });
  });
}
