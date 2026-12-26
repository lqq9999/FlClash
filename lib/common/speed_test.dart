import 'dart:async';
import 'dart:io';

/// Per-node download caps the user can pick, in seconds; slow-starting
/// nodes (Cloudflare egress) need the longer ones to reach peak speed.
const speedTestDurationOptions = [5, 8, 12, 20];
const defaultSpeedTestSeconds = 8;

/// A downloadable file a speed test measures against. The first entry is
/// the default: Google and Firefox stay reachable through Cloudflare
/// nodes, while CacheFly, Hetzner and Cloudflare fail the TLS handshake
/// from a Cloudflare egress.
class SpeedTestSource {
  const SpeedTestSource({
    required this.id,
    required this.name,
    required this.url,
    required this.megabytes,
  });

  final String id;
  final String name;
  final String url;
  final int megabytes;
}

const speedTestSources = [
  SpeedTestSource(
    id: 'google152',
    name: 'Google 152MB（默认）',
    url: 'https://dl.google.com/linux/direct/'
        'google-chrome-stable_current_amd64.deb',
    megabytes: 152,
  ),
  SpeedTestSource(
    id: 'cachefly50',
    name: 'CacheFly 50MB',
    url: 'https://cachefly.cachefly.net/50mb.test',
    megabytes: 50,
  ),
  SpeedTestSource(
    id: 'cachefly10',
    name: 'CacheFly 10MB',
    url: 'https://cachefly.cachefly.net/10mb.test',
    megabytes: 10,
  ),
  SpeedTestSource(
    id: 'hetzner100',
    name: 'Hetzner 100MB',
    url: 'https://speed.hetzner.de/100MB.bin',
    megabytes: 100,
  ),
  SpeedTestSource(
    id: 'firefox93',
    name: 'Firefox 93MB',
    url: 'https://download.mozilla.org/'
        '?product=firefox-latest&os=linux64&lang=en-US',
    megabytes: 93,
  ),
  SpeedTestSource(
    id: 'cloudflare25',
    name: 'Cloudflare 25MB',
    url: 'https://speed.cloudflare.com/__down?bytes=25000000',
    megabytes: 25,
  ),
];

SpeedTestSource speedTestSourceById(String? id) {
  for (final source in speedTestSources) {
    if (source.id == id) return source;
  }
  return speedTestSources.first;
}

/// Backup source retried once when [source] fails: Google and Firefox
/// cover each other, everything else falls back to Google.
SpeedTestSource speedTestFallbackSource(SpeedTestSource source) {
  return switch (source.id) {
    'google152' => speedTestSourceById('firefox93'),
    _ => speedTestSourceById('google152'),
  };
}

/// Outcome of one node's download: a peak speed, or why there is none.
/// [failure] is null only when the test was stopped mid-download.
class SpeedTestResult {
  const SpeedTestResult.success(this.mbps) : failure = null;
  const SpeedTestResult.failed(this.failure) : mbps = null;
  const SpeedTestResult.stopped() : mbps = null, failure = null;

  final double? mbps;
  final String? failure;
}

String probeFailureReason(Object error) {
  final message = error.toString();
  if (error is TimeoutException || message.contains('timed out')) {
    return '连接超时';
  }
  if (message.contains('Connection reset')) return '连接被重置';
  if (message.contains('Connection refused')) return '连接被拒绝';
  if (message.contains('Failed host lookup')) return '域名解析失败';
  if (message.contains('Connection closed')) return '连接被关闭';
  if (error is HandshakeException) return 'TLS 握手失败';
  if (error is SocketException) return '连不上服务器';
  return '下载失败（${error.runtimeType}）';
}

/// [future]'s value or error, or neither once [isCancelled] turns true
/// first, so a hung connect or stream cannot hold a stop press hostage.
Future<(T?, Object?)> _unlessCancelled<T>(
  Future<T> future,
  bool Function() isCancelled,
) {
  final completer = Completer<(T?, Object?)>();
  void settle(T? value, [Object? error]) {
    if (!completer.isCompleted) completer.complete((value, error));
  }

  unawaited(
    future.then(
      (value) => settle(value),
      onError: (Object e) => settle(null, e),
    ),
  );
  final timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
    if (isCancelled()) settle(null);
  });
  return completer.future.whenComplete(timer.cancel);
}

/// Peak download speed in MB/s through the loopback listener on [port],
/// sampled in one-second windows from the first byte, like v2rayN;
/// a failure reason when nothing came through.
Future<SpeedTestResult> downloadSpeedMbps(
  int port, {
  required String url,
  required Duration timeout,
  required bool Function() isCancelled,
  void Function(double mbps)? onSample,
}) async {
  final client = HttpClient()
    ..connectionTimeout = timeout
    ..findProxy = (_) => 'PROXY 127.0.0.1:$port';
  final overall = Stopwatch()..start();
  final watch = Stopwatch();
  var windowBytes = 0;
  var windowStart = Duration.zero;
  var totalBytes = 0;
  var peak = 0.0;
  var sampled = false;
  void sample(bool force) {
    if (!watch.isRunning) return;
    final elapsed = watch.elapsed - windowStart;
    if (elapsed < const Duration(seconds: 1) && (!force || sampled)) return;
    sampled = true;
    // Floor the divisor so a sub-millisecond window still reports a speed.
    final milliseconds = elapsed.inMilliseconds < 1
        ? 1
        : elapsed.inMilliseconds;
    final mbps = windowBytes / 1000000 / (milliseconds / 1000);
    if (mbps > peak) peak = mbps;
    onSample?.call(mbps);
    windowBytes = 0;
    windowStart = watch.elapsed;
  }

  final guard = Timer.periodic(const Duration(milliseconds: 200), (_) {
    if (isCancelled() || overall.elapsed >= timeout) {
      client.close(force: true);
    } else {
      sample(false);
    }
  });
  bool stopped() => isCancelled() || overall.elapsed >= timeout;
  SpeedTestResult noData(Object? error) {
    if (isCancelled()) return const SpeedTestResult.stopped();
    // The guard force-closes the client at the timeout, so a close/reset
    // error racing in at that point is the timeout, not the cause.
    if (overall.elapsed >= timeout) {
      return const SpeedTestResult.failed('连接超时（没收到数据）');
    }
    if (error != null) {
      return SpeedTestResult.failed(probeFailureReason(error));
    }
    return const SpeedTestResult.failed('没收到数据');
  }

  try {
    final (request, requestError) = await _unlessCancelled(
      client.getUrl(Uri.parse(url)),
      stopped,
    );
    if (request == null) return noData(requestError);
    request.headers.set(
      HttpHeaders.userAgentHeader,
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0 Mobile Safari/537.36',
    );
    final (response, responseError) = await _unlessCancelled(
      request.close(),
      stopped,
    );
    if (response == null) return noData(responseError);
    if (response.statusCode != HttpStatus.ok) {
      return SpeedTestResult.failed('HTTP ${response.statusCode}');
    }
    Object? streamError;
    final chunks = StreamIterator<List<int>>(response);
    try {
      while (true) {
        final (hasChunk, error) = await _unlessCancelled(
          chunks.moveNext(),
          stopped,
        );
        streamError = error;
        if (hasChunk != true) break;
        final chunk = chunks.current;
        if (!watch.isRunning) watch.start();
        windowBytes += chunk.length;
        totalBytes += chunk.length;
        sample(false);
        if (stopped()) break;
      }
    } finally {
      unawaited(chunks.cancel());
    }
    sample(true);
    if (totalBytes == 0) return noData(streamError);
  } catch (error) {
    sample(true);
    if (totalBytes == 0) return noData(error);
  } finally {
    guard.cancel();
    client.close(force: true);
  }
  return SpeedTestResult.success(peak);
}

Future<int> freeLoopbackPort({Set<int> exclude = const {}}) async {
  while (true) {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    if (!exclude.contains(port)) return port;
  }
}
