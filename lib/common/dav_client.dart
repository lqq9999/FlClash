import 'dart:async';
import 'dart:io' as io;

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter/foundation.dart';

import 'constant.dart';
import 'file.dart';
import 'print.dart';
import 'webdav.dart';

typedef DAVClientFactory = DAVClient Function(DAVProps props);

/// Device name as a file-name tag: path separators and other characters a
/// file name cannot hold become '-', runs of blanks collapse, and the tag
/// is capped so a long device name cannot push the date out of sight.
String backupDeviceTag(String? deviceName) {
  final cleaned = (deviceName ?? '')
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '-')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceAll(RegExp(r'^[.\- ]+|[.\- ]+$'), '');
  final runes = cleaned.runes;
  return runes.length <= 40
      ? cleaned
      : String.fromCharCodes(runes.take(40)).trimRight();
}

class DAVClient {
  DAVClient(DAVProps dav)
    : _transport = DAVTransport(
        uri: dav.uri,
        user: dav.user,
        password: dav.password,
      ),
      fileName = dav.fileName;

  final DAVTransport _transport;
  final String fileName;

  Future<bool> ping() async {
    try {
      await _transport.options('/');
      return true;
    } catch (e) {
      commonPrint.log(
        'dav ping error ${e.toString()}',
        logLevel: LogLevel.warning,
      );
      return false;
    }
  }

  String get root => '/$appName';

  String get backupFile => '$root/$fileName';

  Future<void> upload(String localPath) async {
    await _transport.mkcol(root);
    await _transport.put(backupFile, await io.File(localPath).readAsBytes());
  }

  Future<void> download(String localPath) async {
    await downloadFile(fileName, localPath);
  }

  String get _baseName => fileName.split('/').last;

  ({String stem, String ext}) get _nameParts {
    final base = _baseName;
    final dot = base.lastIndexOf('.');
    return dot <= 0
        ? (stem: base, ext: '')
        : (stem: base.substring(0, dot), ext: base.substring(dot));
  }

  /// The device tag goes after the timestamp so sorting names still sorts
  /// by time across devices, and older names without a tag keep matching.
  String datedName(DateTime time, {String? deviceName}) {
    String two(int value) => value.toString().padLeft(2, '0');
    final tag = backupDeviceTag(deviceName);
    return '${time.year}${two(time.month)}${two(time.day)}'
        '-${two(time.hour)}${two(time.minute)}${two(time.second)}'
        '${tag.isEmpty ? '' : '-$tag'}'
        '${_nameParts.ext}';
  }

  bool _isDatedName(String name) {
    final parts = _nameParts;
    return RegExp(
      '^(${RegExp.escape(parts.stem)}-)?\\d{8}-\\d{6}(-.+)?'
      '${RegExp.escape(parts.ext)}\$',
    ).hasMatch(name);
  }

  /// Old names carry the stem, new ones start with the date, so plain name
  /// order would rank every old copy above every new one.
  int _datedOrder(String a, String b) {
    String stamp(String name) =>
        RegExp(r'\d{8}-\d{6}').firstMatch(name)?.group(0) ?? '';
    final byStamp = stamp(b).compareTo(stamp(a));
    return byStamp != 0 ? byStamp : b.compareTo(a);
  }

  /// Latest fixed name plus a dated copy, keeping the newest 7 dated
  /// copies. Cleanup failures only log; the backup itself already landed.
  Future<void> uploadWithRotation(
    String localPath, {
    String? deviceName,
  }) async {
    final bytes = await io.File(localPath).readAsBytes();
    await _transport.mkcol(root);
    await _transport.put(
      '$root/${datedName(DateTime.now(), deviceName: deviceName)}',
      bytes,
    );
    await _transport.put(backupFile, bytes);
    try {
      final dated = (await _transport.propfind(root))
          .where(_isDatedName)
          .toList()
        ..sort(_datedOrder);
      for (final name in dated.skip(7)) {
        await _transport.delete('$root/$name');
      }
    } catch (e) {
      commonPrint.log(
        'dav rotation cleanup error ${e.toString()}',
        logLevel: LogLevel.warning,
      );
    }
  }

  Future<List<String>> listDatedBackups() async {
    final dated = (await _transport.propfind(root))
        .where(_isDatedName)
        .toList()
      ..sort(_datedOrder);
    return dated;
  }

  Future<void> downloadFile(String name, String localPath) async {
    final bytes = await _transport.get('$root/$name');
    await io.File(localPath).safeWriteAsBytes(bytes);
  }
}

class DAVConnectionController extends ValueNotifier<bool?> {
  DAVConnectionController({DAVClientFactory? createClient})
    : _createClient = createClient ?? DAVClient.new,
      super(null);

  final DAVClientFactory _createClient;

  DAVProps? _lastProps;
  bool _hasUpdated = false;
  int _requestId = 0;
  bool _disposed = false;

  DAVClient? client;

  Future<void> update(DAVProps? props) async {
    final nextClient = props == null ? null : _createClient(props);
    client = nextClient;

    final rawProps = props?.copyWith(fileName: '');
    final rawLastProps = _lastProps?.copyWith(fileName: '');
    final isSameCredentials = _hasUpdated && rawProps == rawLastProps;
    _lastProps = props;
    _hasUpdated = true;
    if (isSameCredentials) {
      return;
    }

    final requestId = ++_requestId;
    value = null;
    final result = await nextClient?.ping() ?? false;
    if (!_disposed && requestId == _requestId) {
      value = result;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _requestId++;
    super.dispose();
  }
}
