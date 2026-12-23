import 'dart:async';
import 'dart:io';

const speedTestUrl = 'https://speed.cloudflare.com/__down?bytes=25000000';
const speedTestMaxMegabytes = 25;
const speedTestTimeout = Duration(seconds: 10);

/// Peak download speed in MB/s through the loopback listener on [port],
/// sampled in one-second windows from the first byte, like v2rayN;
/// null when nothing came through.
Future<double?> downloadSpeedMbps(
  int port, {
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
  try {
    final request = await client.getUrl(Uri.parse(speedTestUrl));
    request.headers.set(
      HttpHeaders.userAgentHeader,
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0 Mobile Safari/537.36',
    );
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok) return null;
    await for (final chunk in response) {
      if (!watch.isRunning) watch.start();
      windowBytes += chunk.length;
      totalBytes += chunk.length;
      sample(false);
      if (isCancelled() || overall.elapsed >= speedTestTimeout) break;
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
