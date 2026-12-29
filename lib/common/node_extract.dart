import 'dart:convert';

import 'constant.dart';
import 'client_node_lines.dart';
import 'wireguard_link.dart';
import 'yaml.dart';

typedef NodeExtraction = ({
  List<String> links,
  List<Map<String, dynamic>> proxies,
  int skipped,
  bool onlyProviders,
});

const _empty = (
  links: <String>[],
  proxies: <Map<String, dynamic>>[],
  skipped: 0,
  onlyProviders: false,
);

final _linkPattern = RegExp(
  '(?:${shareLinkSchemes.map(RegExp.escape).join('|')})://'
  r'''[^\s"'<>\[\]{}]+''',
  caseSensitive: false,
);

/// Nodes carried by [rawText], whatever wraps them: share links plain or
/// base64 wrapped, or the `proxies:` of a Clash config. Groups, rules and
/// the rest of a config are dropped; only the nodes are kept.
NodeExtraction extractNodes(String rawText) =>
    _extract(rawText.replaceAll('\uFEFF', ''), 0);

NodeExtraction _extract(String text, int depth) {
  final fromYaml = _fromYaml(text);
  if (fromYaml != null) return fromYaml;
  final links = [
    for (final match in _linkPattern.allMatches(text))
      if (_trimLink(match.group(0)!) case final link when link.isNotEmpty)
        link,
  ];
  final surgeProxies = [
    for (final line in text.split('\n')) ?parseClientNodeLine(line),
    ...parseSurgeWireGuardSections(text),
  ];
  if (links.isNotEmpty || surgeProxies.isNotEmpty) {
    return (
      links: links,
      proxies: surgeProxies,
      skipped: 0,
      onlyProviders: false,
    );
  }
  if (depth >= 2) return _empty;
  for (final candidate in _base64Candidates(text)) {
    final decoded = _decodeBase64(candidate);
    if (decoded == null) continue;
    final inner = _extract(decoded, depth + 1);
    if (inner.links.isNotEmpty ||
        inner.proxies.isNotEmpty ||
        inner.onlyProviders) {
      return inner;
    }
  }
  return _empty;
}

String _trimLink(String link) {
  var result = link;
  while (result.isNotEmpty && '.,;)'.contains(result[result.length - 1])) {
    result = result.substring(0, result.length - 1);
  }
  return result.contains('://') && result.split('://').last.isNotEmpty
      ? result
      : '';
}

NodeExtraction? _fromYaml(String text) {
  Object? config;
  try {
    config = loadPlainYaml(text);
  } catch (_) {
    return null;
  }
  if (config is! Map) return null;
  final rawProxies = config['proxies'];
  if (rawProxies is List && rawProxies.isNotEmpty) {
    final proxies = <Map<String, dynamic>>[];
    var skipped = 0;
    for (final entry in rawProxies) {
      if (entry is Map && entry['type'] != null) {
        proxies.add(
          normalizeWireGuardProxy(
            Map<String, dynamic>.from(entry)..remove('dialer-proxy'),
          ),
        );
      } else {
        skipped++;
      }
    }
    if (proxies.isNotEmpty) {
      return (
        links: const [],
        proxies: proxies,
        skipped: skipped,
        onlyProviders: false,
      );
    }
  }
  final providers = config['proxy-providers'];
  if (providers is Map && providers.isNotEmpty) {
    return (
      links: const [],
      proxies: const [],
      skipped: 0,
      onlyProviders: true,
    );
  }
  return null;
}

List<String> _base64Candidates(String text) {
  final compact = text.replaceAll(RegExp(r'\s'), '');
  final blocks = [
    for (final match in RegExp(r'[A-Za-z0-9+/=_-]{40,}').allMatches(text))
      match.group(0)!,
  ]..sort((a, b) => b.length.compareTo(a.length));
  return [if (compact.length >= 40) compact, ...blocks.take(3)];
}

String? _decodeBase64(String value) {
  try {
    final normalized = value.replaceAll('+', '-').replaceAll('/', '_');
    final padded = normalized.padRight(
      normalized.length + (4 - normalized.length % 4) % 4,
      '=',
    );
    return utf8.decode(base64Url.decode(padded));
  } catch (_) {
    return null;
  }
}
