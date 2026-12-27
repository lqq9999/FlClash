import 'dart:convert';

/// Temporary edits of proxies that came with a profile file, keyed by
/// proxy name for one profile. The generated wrapper script applies
/// the same replacement in JS; this is the Dart mirror the tests pin.
List<Map<String, dynamic>> applyProxyOverrides(
  List<Map<String, dynamic>> proxies,
  Map<String, Map<String, dynamic>> overrides,
) {
  if (overrides.isEmpty) return proxies;
  return [
    for (final proxy in proxies)
      if (overrides[proxy['name']] case final override?)
        {...override, 'name': proxy['name']}
      else
        proxy,
  ];
}

/// The `override-expr` lines that turn a provider proxy pulled as
/// [original] into [edited]: one assignment per edited field, one
/// `del` per field the edit dropped. The name is never touched, so
/// group membership and selection records keep matching.
List<String> providerOverrideExprs({
  required String name,
  required Map<String, dynamic> original,
  required Map<String, dynamic> edited,
}) {
  String field(String key) =>
      RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(key)
      ? '.$key'
      : '.${json.encode(key)}';
  final select = '(select(.name == ${json.encode(name)})';
  return [
    for (final entry in edited.entries)
      if (entry.key != 'name')
        '$select | ${field(entry.key)}) = ${json.encode(entry.value)}',
    for (final key in original.keys)
      if (key != 'name' && !edited.containsKey(key))
        '$select | del(${field(key)}))',
  ];
}

/// Included extra nodes are injected under their own name, or with a
/// （额外） suffix when the name was taken; this recovers the name the
/// node carries in its source.
String extraNodeOriginalName(String displayName) =>
    displayName.replaceFirst(RegExp(r'（额外\d*）$'), '');

/// Which of several same-named picked extra nodes a card is: the
/// unsuffixed card is the first, （额外） the next, （额外N） the Nth,
/// clamped so a lone node pushed to a suffix by a name clash still
/// resolves to itself.
int extraNodeCandidateIndex(String displayName, int candidateCount) {
  final match = RegExp(r'（额外(\d*)）$').firstMatch(displayName);
  if (match == null || candidateCount <= 1) return 0;
  final number = int.tryParse(match.group(1)!) ?? 1;
  return number < candidateCount ? number : candidateCount - 1;
}
