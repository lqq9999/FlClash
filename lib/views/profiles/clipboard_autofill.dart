import 'package:fl_clash/common/common.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Clipboard text to prefill an add form with, or null to leave it empty.
/// Asks once, the first time, whether reading the clipboard on opening an
/// add form is allowed; the answer is remembered either way. [pick] turns
/// the raw clipboard text into what belongs in the form, or null when the
/// clipboard holds nothing relevant. Never submits anything by itself.
Future<String?> clipboardAutofillText(
  String? Function(String text) pick,
) async {
  await ModStore.ensureLoaded();
  var consent = ModStore.clipboardAutofillConsent;
  if (consent == null) {
    consent = await dialogs.showMessage(
      title: '自动粘贴剪贴板？',
      message: const TextSpan(
        text:
            '打开添加界面时，自动读一次剪贴板：里面是节点链接或订阅链接的话，'
            '就先填进输入框，你确认没问题再点添加，不会自动添加。\n'
            '只在这时读一次，不会一直盯着剪贴板。只问这一次，选完记住。',
      ),
      confirmText: '允许',
      cancelText: '不用了',
    );
    if (consent == null) return null;
    await ModStore.setClipboardAutofillConsent(consent);
  }
  if (!consent) return null;
  final data = await Clipboard.getData('text/plain');
  final text = data?.text?.trim() ?? '';
  if (text.isEmpty) return null;
  return pick(text);
}

/// A single subscription or share link, for the link form.
String? pickClipboardLink(String text) {
  if (text.contains('\n')) return null;
  return text.isUrl || text.isShareLink ? text : null;
}

/// Node links or one subscription link, for the add-node form. Wrapped
/// text (base64, a config, links buried in prose) is unwrapped to just
/// the links, which is all that form accepts.
String? pickClipboardNodes(String text) {
  final lines = [
    for (final line in text.split('\n'))
      if (line.trim().isNotEmpty) line.trim(),
  ];
  if (lines.isEmpty) return null;
  if (lines.length == 1 && lines.single.isUrl) return lines.single;
  if (lines.every(
    (line) => line.isShareLink || parseClientNodeLine(line) != null,
  )) {
    return lines.join('\n');
  }
  final nodeLines = [
    for (final line in lines)
      if (line.isShareLink || parseClientNodeLine(line) != null) line,
  ];
  if (nodeLines.isNotEmpty) return nodeLines.join('\n');
  if (parseSurgeWireGuardSections(text).isNotEmpty) return text.trim();
  final links = extractNodes(text).links;
  return links.isEmpty ? null : links.join('\n');
}
