import 'package:fl_clash/views/profiles/custom/custom_proxy_fields.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('bandwidth shows only the Mbps number', () {
    expect(bandwidthMbpsText(null), '');
    expect(bandwidthMbpsText(''), '');
    expect(bandwidthMbpsText('100 Mbps'), '100');
    expect(bandwidthMbpsText('200'), '200');
    expect(bandwidthMbpsText(200), '200');
    expect(bandwidthMbpsText('12.5 Mbps'), '12.5');
    expect(bandwidthMbpsText('1 Gbps'), '1000');
    expect(bandwidthMbpsText('500 Kbps'), '0.5');
  });
}
