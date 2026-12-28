import 'package:fl_clash/common/rulekit_api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('mergeRuleKitRules', () {
    bool recognized(String item) => item.startsWith('R:');

    test('replaces recognized slots, keeps others in place', () {
      final merged = mergeRuleKitRules<String>(
        existing: ['R:a', 'X:keep', 'R:b'],
        isRecognized: recognized,
        replacement: ['R:c'],
      );
      expect(merged, ['R:c', 'X:keep']);
    });

    test('surplus new entries land after the last slot', () {
      final merged = mergeRuleKitRules<String>(
        existing: ['R:a', 'X:keep'],
        isRecognized: recognized,
        replacement: ['R:b', 'R:c'],
      );
      expect(merged, ['R:b', 'R:c', 'X:keep']);
    });

    test('no recognized entries appends at the end', () {
      final merged = mergeRuleKitRules<String>(
        existing: ['X:keep'],
        isRecognized: recognized,
        replacement: ['R:a'],
      );
      expect(merged, ['X:keep', 'R:a']);
    });
  });

  group('ruleKitRuleError', () {
    RuleKitRule rule(String type, String value) =>
        RuleKitRule(type: type, value: value, policy: 'DIRECT');

    test('accepts domain, suffix and both CIDR families', () {
      expect(ruleKitRuleError(rule('DOMAIN', 'docs.example.com')), isNull);
      expect(ruleKitRuleError(rule('DOMAIN-SUFFIX', 'example.com')), isNull);
      expect(ruleKitRuleError(rule('IP-CIDR', '203.0.113.0/24')), isNull);
      expect(ruleKitRuleError(rule('IP-CIDR6', '2001:db8::1/128')), isNull);
    });

    test('rejects bad type, empty fields and mismatched CIDR', () {
      expect(ruleKitRuleError(rule('GEOIP', 'CN')), isNotNull);
      expect(ruleKitRuleError(rule('DOMAIN', '')), isNotNull);
      expect(
        ruleKitRuleError(
          const RuleKitRule(type: 'DOMAIN', value: 'a.com', policy: ''),
        ),
        isNotNull,
      );
      expect(ruleKitRuleError(rule('IP-CIDR', '2001:db8::1/128')), isNotNull);
      expect(ruleKitRuleError(rule('IP-CIDR6', '203.0.113.0/24')), isNotNull);
      expect(ruleKitRuleError(rule('IP-CIDR', '203.0.113.0/33')), isNotNull);
    });
  });
}
