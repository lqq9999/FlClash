import 'dart:async';
import 'dart:io';

const speedTestTimeout = Duration(seconds: 10);

/// A downloadable file a speed test measures against; several are offered
/// because Cloudflare-fronted nodes cannot reach Cloudflare's own endpoint.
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

/// [future]'s value, or null once [isCancelled] turns true first, so a
/// hung connect or stream cannot hold a stop press hostage.
Future<T?> _unlessCancelled<T>(
  Future<T> future,
  bool Function() isCancelled,
) {
  final completer = Completer<T?>();
  void settle(T? value) {
    if (!completer.isCompleted) completer.complete(value);
  }

  unawaited(future.then(settle, onError: (_) => settle(null)));
  final timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
    if (isCancelled()) settle(null);
  });
  return completer.future.whenComplete(timer.cancel);
}

/// Peak download speed in MB/s through the loopback listener on [port],
/// sampled in one-second windows from the first byte, like v2rayN;
/// null when nothing came through.
Future<double?> downloadSpeedMbps(
  int port, {
  required String url,
  required bool Function() isCancelled,
  void Function(double mbps)? onSample,
}) async {
  final client = HttpClient()
    ..connectionTimeout = speedTestTimeout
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
    if (elapsed.inMilliseconds <= 0) return;
    sampled = true;
    final mbps = windowBytes / 1000000 / (elapsed.inMilliseconds / 1000);
    if (mbps > peak) peak = mbps;
    onSample?.call(mbps);
    windowBytes = 0;
    windowStart = watch.elapsed;
  }

  final guard = Timer.periodic(const Duration(milliseconds: 200), (_) {
    if (isCancelled() || overall.elapsed >= speedTestTimeout) {
      client.close(force: true);
    } else {
      sample(false);
    }
  });
  bool stopped() => isCancelled() || overall.elapsed >= speedTestTimeout;
  try {
    final request = await _unlessCancelled(
      client.getUrl(Uri.parse(url)),
      stopped,
    );
    if (request == null) return null;
    request.headers.set(
      HttpHeaders.userAgentHeader,
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0 Mobile Safari/537.36',
    );
    final response = await _unlessCancelled(request.close(), stopped);
    if (response == null || response.statusCode != HttpStatus.ok) {
      return null;
    }
    final chunks = StreamIterator<List<int>>(response);
    try {
      while (true) {
        final hasChunk = await _unlessCancelled(chunks.moveNext(), stopped);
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
  } catch (_) {
    sample(true);
  } finally {
    guard.cancel();
    client.close(force: true);
  }
  return totalBytes == 0 ? null : peak;
}

Future<int> freeLoopbackPort({Set<int> exclude = const {}}) async {
  while (true) {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    if (!exclude.contains(port)) return port;
  }
}
