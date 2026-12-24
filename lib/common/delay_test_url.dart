/// A URL every delay test measures against, whichever group the node sits
/// in. The first entry is the default.
class DelayTestUrlOption {
  const DelayTestUrlOption({
    required this.id,
    required this.name,
    required this.url,
  });

  final String id;
  final String name;
  final String url;
}

const delayTestUrlOptions = [
  DelayTestUrlOption(
    id: 'cloudflare',
    name: 'Cloudflare（默认）',
    url: 'https://cp.cloudflare.com/generate_204',
  ),
  DelayTestUrlOption(
    id: 'google',
    name: 'Google',
    url: 'https://www.gstatic.com/generate_204',
  ),
  DelayTestUrlOption(
    id: 'microsoft',
    name: '微软',
    url: 'http://www.msftconnecttest.com/connecttest.txt',
  ),
  DelayTestUrlOption(
    id: 'apple',
    name: 'Apple',
    url: 'https://captive.apple.com/hotspot-detect.html',
  ),
];

DelayTestUrlOption delayTestUrlOptionById(String? id) {
  for (final option in delayTestUrlOptions) {
    if (option.id == id) return option;
  }
  return delayTestUrlOptions.first;
}
