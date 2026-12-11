import 'package:flutter_test/flutter_test.dart';
import 'package:rose_agent/services/agent_link_client.dart';

void main() {
  group('AgentLinkClient.isAllowedHost', () {
    test('allows Tailscale CGNAT range 100.64.0.0/10', () {
      expect(AgentLinkClient.isAllowedHost('100.117.140.80'), isTrue);
      expect(AgentLinkClient.isAllowedHost('100.64.0.1'), isTrue);
      expect(AgentLinkClient.isAllowedHost('100.127.255.254'), isTrue);
    });

    test('rejects public IPs outside the tailnet range', () {
      expect(AgentLinkClient.isAllowedHost('100.63.0.1'), isFalse);
      expect(AgentLinkClient.isAllowedHost('100.128.0.1'), isFalse);
      expect(AgentLinkClient.isAllowedHost('8.8.8.8'), isFalse);
      expect(AgentLinkClient.isAllowedHost('1.2.3.4'), isFalse);
    });

    test('allows LAN, loopback and MagicDNS names', () {
      expect(AgentLinkClient.isAllowedHost('192.168.1.5'), isTrue);
      expect(AgentLinkClient.isAllowedHost('10.0.0.3'), isTrue);
      expect(AgentLinkClient.isAllowedHost('172.16.0.9'), isTrue);
      expect(AgentLinkClient.isAllowedHost('127.0.0.1'), isTrue);
      expect(AgentLinkClient.isAllowedHost('xyz.tail1234.ts.net'), isTrue);
      expect(AgentLinkClient.isAllowedHost('pc.local'), isTrue);
      expect(AgentLinkClient.isAllowedHost('example.com'), isFalse);
    });
  });

  group('AgentLinkClient.normalizeBase', () {
    test('adds scheme and default Agent Link port', () {
      expect(
        AgentLinkClient.normalizeBase('100.117.140.80'),
        'http://100.117.140.80:8767',
      );
      expect(
        AgentLinkClient.normalizeBase('xyz.tail1234.ts.net'),
        'http://xyz.tail1234.ts.net:8767',
      );
    });

    test('keeps explicit scheme and port, strips trailing slash', () {
      expect(
        AgentLinkClient.normalizeBase('http://100.117.140.80:9000/'),
        'http://100.117.140.80:9000',
      );
      expect(AgentLinkClient.normalizeBase('  '), '');
    });
  });
}
