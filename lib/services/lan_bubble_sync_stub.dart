class LanBubblePeer {
  final String deviceId;
  final String deviceName;
  final String host;
  final int port;
  final String bubbleId;
  final DateTime lastSeen;

  const LanBubblePeer({
    required this.deviceId,
    required this.deviceName,
    required this.host,
    required this.port,
    required this.bubbleId,
    required this.lastSeen,
  });

  String get endpoint => '$host:$port';
}

typedef LanPayloadProvider = Future<Map<String, dynamic>> Function();
typedef LanPayloadReceiver = Future<Map<String, dynamic>> Function(
  Map<String, dynamic> payload,
);
typedef LanPeerCallback = void Function(LanBubblePeer peer);

Future<String> getLocalLanIp() async => '127.0.0.1';

class LanBubbleTransport {
  bool get isSupported => false;
  bool get isRunning => false;

  Future<bool> start({
    required int tcpPort,
    required int udpPort,
    required bool enableDiscovery,
    required String deviceId,
    required String deviceName,
    required String bubbleId,
    required String pairingCode,
    required LanPayloadProvider onExportPayload,
    required LanPayloadReceiver onImportPayload,
    required LanPeerCallback onPeerDiscovered,
  }) async {
    return false;
  }

  Future<void> stop() async {}

  Future<void> broadcastDiscovery({
    required int udpPort,
    required int tcpPort,
    required String deviceId,
    required String deviceName,
    required String bubbleId,
  }) async {}

  Future<Map<String, dynamic>> exchangeWithPeer({
    required String host,
    required int port,
    required String pairingCode,
    required Map<String, dynamic> payload,
  }) async {
    throw UnsupportedError(
      'LAN Bubble Sync sockets are available on native Android and Desktop builds only.',
    );
  }
}
