import 'package:fl_clash/common/exit_geo.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('gradeCleanliness', () {
    test('majority proxy votes convict', () {
      final result = gradeCleanliness(
        const RiskVotes(proxyVotes: 3, proxySources: 5, riskScore: 85),
        'hosting',
      );
      expect(result?.grade, CleanlinessGrade.dirty);
      expect(result?.label, '不干净');
      expect(result?.detail, '5 家里 3 家标记代理，风险分 85');
    });

    test('two of two answering sources convict', () {
      final result = gradeCleanliness(
        const RiskVotes(proxyVotes: 2, proxySources: 2),
        'isp',
      );
      expect(result?.grade, CleanlinessGrade.dirty);
    });

    test('minority proxy votes only reach fair', () {
      final result = gradeCleanliness(
        const RiskVotes(
          proxyVotes: 2,
          proxySources: 5,
          datacenterVotes: 4,
          datacenterSources: 6,
          riskScore: 0,
        ),
        'hosting',
      );
      expect(result?.grade, CleanlinessGrade.fair);
      expect(result?.detail, '机房 IP，风险分 0，5 家里 2 家标记代理');
      final residential = gradeCleanliness(
        const RiskVotes(proxyVotes: 2, proxySources: 5, riskScore: 0),
        'isp',
      );
      expect(residential?.grade, CleanlinessGrade.fair);
    });

    test('datacenter majority without marks is fair', () {
      final result = gradeCleanliness(
        const RiskVotes(
          proxySources: 5,
          datacenterVotes: 4,
          datacenterSources: 6,
          riskScore: 0,
        ),
        'hosting',
      );
      expect(result?.grade, CleanlinessGrade.fair);
      expect(result?.detail, '机房 IP，风险分 0，5 家均未标记');
    });

    test('datacenter minority stays residential', () {
      final result = gradeCleanliness(
        const RiskVotes(
          proxySources: 5,
          datacenterVotes: 2,
          datacenterSources: 6,
          riskScore: 3,
        ),
        'isp',
      );
      expect(result?.grade, CleanlinessGrade.clean);
      expect(result?.detail, '住宅 IP，风险分 3，5 家均未标记');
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

  group('resolveCountry', () {
    test('unanimous votes note the count', () {
      final result = resolveCountry(
        const [
          CountryVote('ipwho.is', 'SG', 'Singapore'),
          CountryVote('ipquery.io', 'SG', 'Singapore'),
          CountryVote('ip-api.com', 'sg', 'Singapore'),
          CountryVote('ip2location.io', 'SG', 'Singapore'),
          CountryVote('iplocate.io', 'SG', 'Singapore'),
          CountryVote('proxycheck.io', 'SG', 'Singapore'),
        ],
        'SG',
      );
      expect(result.code, 'SG');
      expect(result.name, 'Singapore');
      expect(result.note, '6 家一致');
    });

    test('majority wins and dissent is named', () {
      final result = resolveCountry(
        const [
          CountryVote('ipwho.is', 'SG', 'Singapore'),
          CountryVote('ipquery.io', 'SG', 'Singapore'),
          CountryVote('ip-api.com', 'JP', 'Japan'),
          CountryVote('ip2location.io', 'SG', 'Singapore'),
          CountryVote('iplocate.io', 'SG', 'Singapore'),
          CountryVote('proxycheck.io', 'SG', 'Singapore'),
        ],
        'SG',
      );
      expect(result.code, 'SG');
      expect(result.note, '6 家里 5 家说是 Singapore，ip-api.com 说是 Japan');
    });

    test('majority overrules the geo source', () {
      final result = resolveCountry(
        const [
          CountryVote('ipwho.is', 'US', 'United States'),
          CountryVote('ipquery.io', 'SG', 'Singapore'),
          CountryVote('ip-api.com', 'SG', 'Singapore'),
          CountryVote('ip2location.io', 'SG', 'Singapore'),
        ],
        'US',
      );
      expect(result.code, 'SG');
      expect(result.name, 'Singapore');
      expect(
        result.note,
        '4 家里 3 家说是 Singapore，ipwho.is 说是 United States',
      );
    });

    test('tie keeps the geo country and spells out the split', () {
      final result = resolveCountry(
        const [
          CountryVote('ipwho.is', 'SG', 'Singapore'),
          CountryVote('ipquery.io', 'JP', 'Japan'),
          CountryVote('ip-api.com', 'JP', 'Japan'),
          CountryVote('ip2location.io', 'SG', 'Singapore'),
        ],
        'SG',
      );
      expect(result.code, 'SG');
      expect(result.note, '各家说法不一：Singapore 2 家，Japan 2 家');
    });

    test('single vote and abstentions show no note', () {
      final single = resolveCountry(
        const [
          CountryVote('ipwho.is', 'SG', 'Singapore'),
          CountryVote('ipquery.io', null, null),
          CountryVote('ip2location.io', '-', null),
        ],
        'SG',
      );
      expect(single.code, 'SG');
      expect(single.note, isNull);
      final none = resolveCountry(
        const [CountryVote('ipwho.is', 'ZZ', null)],
        null,
      );
      expect(none.code, isNull);
      expect(none.note, isNull);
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
