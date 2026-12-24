import 'package:fl_clash/common/exit_geo.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('gradeCleanliness', () {
    test('two proxy votes convict', () {
      final result = gradeCleanliness(
        const RiskVotes(proxyVotes: 2, proxySources: 3, riskScore: 85),
        'hosting',
      );
      expect(result?.grade, CleanlinessGrade.dirty);
      expect(result?.label, '不干净');
      expect(result?.detail, '3 家里 2 家标记代理，风险分 85');
    });

    test('one proxy vote only reaches fair', () {
      final result = gradeCleanliness(
        const RiskVotes(
          proxyVotes: 1,
          proxySources: 3,
          datacenterVotes: 2,
          datacenterSources: 3,
          riskScore: 0,
        ),
        'hosting',
      );
      expect(result?.grade, CleanlinessGrade.fair);
      expect(result?.detail, '机房 IP，风险分 0，3 家里 1 家标记代理');
    });

    test('datacenter without marks is fair', () {
      final result = gradeCleanliness(
        const RiskVotes(
          proxySources: 3,
          datacenterVotes: 3,
          datacenterSources: 3,
          riskScore: 0,
        ),
        'hosting',
      );
      expect(result?.grade, CleanlinessGrade.fair);
      expect(result?.detail, '机房 IP，风险分 0，3 家均未标记');
    });

    test('residential without marks is clean', () {
      final result = gradeCleanliness(
        const RiskVotes(proxySources: 3, riskScore: 3),
        'isp',
      );
      expect(result?.grade, CleanlinessGrade.clean);
      expect(result?.detail, '住宅 IP，风险分 3，3 家均未标记');
    });

    test('mobile without marks is clean and labelled mobile', () {
      final result = gradeCleanliness(
        const RiskVotes(proxySources: 2, riskScore: 5, isMobile: true),
        'isp',
      );
      expect(result?.grade, CleanlinessGrade.clean);
      expect(result?.detail, startsWith('移动网络'));
    });

    test('high risk score convicts alone', () {
      final result = gradeCleanliness(
        const RiskVotes(proxySources: 3, riskScore: 50),
        'isp',
      );
      expect(result?.grade, CleanlinessGrade.dirty);
      expect(result?.detail, '风险分 50');
    });

    test('mid risk score is fair', () {
      final result = gradeCleanliness(
        const RiskVotes(proxySources: 3, riskScore: 20),
        'isp',
      );
      expect(result?.grade, CleanlinessGrade.fair);
    });

    test('all sources down falls back to connection type', () {
      expect(
        gradeCleanliness(const RiskVotes(), 'hosting')?.grade,
        CleanlinessGrade.fair,
      );
      expect(
        gradeCleanliness(const RiskVotes(), 'isp')?.grade,
        CleanlinessGrade.clean,
      );
      expect(gradeCleanliness(const RiskVotes(), null), isNull);
    });
  });

  group('flagEmoji', () {
    test('builds regional indicators', () {
      expect(flagEmoji('SG'), '🇸🇬');
      expect(flagEmoji('jp'), '🇯🇵');
    });

    test('unusable codes give empty', () {
      expect(flagEmoji(null), '');
      expect(flagEmoji(''), '');
      expect(flagEmoji('USA'), '');
      expect(flagEmoji('S1'), '');
    });
  });
}
