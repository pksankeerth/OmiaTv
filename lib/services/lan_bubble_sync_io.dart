import 'dart:async';
import 'dart:convert';
import 'dart:io';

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

Future<String> getLocalLanIp() async {
  try {
    final interfaces = await NetworkInterface.list(
      includeLoopback: false,
      type: InternetAddressType.IPv4,
    );
    for (final iface in interfaces) {
      for (final addr in iface.addresses) {
        final ip = addr.address;
        if (!addr.isLoopback &&
            (ip.startsWith('192.168.') ||
                ip.startsWith('10.') ||
                ip.startsWith('172.'))) {
          return ip;
        }
      }
    }
    if (interfaces.isNotEmpty && interfaces.first.addresses.isNotEmpty) {
      return interfaces.first.addresses.first.address;
    }
  } catch (_) {}
  return '127.0.0.1';
}

class LanBubbleTransport {
  HttpServer? _httpServer;
  RawDatagramSocket? _udpSocket;
  Timer? _beaconTimer;
  String _deviceId = '';
  String _pairingCode = '';
  String _bubbleId = '';
  String _deviceName = '';
  int _tcpPort = 47832;

  bool get isSupported => true;
  bool get isRunning => _httpServer != null;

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
    await stop();
    _deviceId = deviceId;
    _deviceName = deviceName;
    _bubbleId = bubbleId;
    _pairingCode = pairingCode;
    _tcpPort = tcpPort;

    try {
      _httpServer = await HttpServer.bind(
        InternetAddress.anyIPv4,
        tcpPort,
        shared: true,
      );
      unawaited(
        _httpServer!.forEach((HttpRequest request) async {
          try {
            await _handleHttpRequest(
              request,
              onExportPayload: onExportPayload,
              onImportPayload: onImportPayload,
            );
          } catch (_) {
            try {
              request.response.statusCode = HttpStatus.internalServerError;
              await request.response.close();
            } catch (_) {}
          }
        }),
      );
    } catch (_) {
      await stop();
      return false;
    }

    if (enableDiscovery) {
      try {
        _udpSocket = await RawDatagramSocket.bind(
          InternetAddress.anyIPv4,
          udpPort,
          reuseAddress: true,
        );
        _udpSocket!.broadcastEnabled = true;
        _udpSocket!.listen((RawSocketEvent event) {
          if (event != RawSocketEvent.read) return;
          final dg = _udpSocket?.receive();
          if (dg == null) return;
          try {
            final msg = utf8.decode(dg.data, allowMalformed: true);
            final decoded = jsonDecode(msg);
            if (decoded is! Map) return;
            if (decoded['proto'] != 'omiatv_bubble_v1') return;
            final peerId = (decoded['deviceId'] ?? '').toString();
            if (peerId.isEmpty || peerId == _deviceId) return;
            final peer = LanBubblePeer(
              deviceId: peerId,
              deviceName: (decoded['deviceName'] ?? 'OmiaTV Device').toString(),
              host: dg.address.address,
              port: (decoded['port'] is num)
                  ? (decoded['port'] as num).toInt()
                  : _tcpPort,
              bubbleId: (decoded['bubbleId'] ?? '').toString(),
              lastSeen: DateTime.now(),
            );
            onPeerDiscovered(peer);
          } catch (_) {}
        });

        await broadcastDiscovery(
          udpPort: udpPort,
          tcpPort: tcpPort,
          deviceId: deviceId,
          deviceName: deviceName,
          bubbleId: bubbleId,
        );
        _beaconTimer = Timer.periodic(const Duration(seconds: 6), (_) {
          unawaited(
            broadcastDiscovery(
              udpPort: udpPort,
              tcpPort: tcpPort,
              deviceId: _deviceId,
              deviceName: _deviceName,
              bubbleId: _bubbleId,
            ),
          );
        });
      } catch (_) {
        // UDP discovery is optional; keep TCP sync server running.
      }
    }
    return true;
  }

  Future<void> _handleHttpRequest(
    HttpRequest request, {
    required LanPayloadProvider onExportPayload,
    required LanPayloadReceiver onImportPayload,
  }) async {
    request.response.headers.contentType = ContentType.json;
    final path = request.uri.path;

    if (request.method == 'GET' && path == '/health') {
      request.response.write(jsonEncode({
        'ok': true,
        'proto': 'omiatv_bubble_v1',
        'deviceId': _deviceId,
        'deviceName': _deviceName,
        'bubbleId': _bubbleId,
        'port': _tcpPort,
      }));
      await request.response.close();
      return;
    }

    if (request.method == 'POST' && path == '/bubble/sync') {
      final body = await utf8.decoder.bind(request).join();
      final decoded = jsonDecode(body);
      if (decoded is! Map) {
        request.response.statusCode = HttpStatus.badRequest;
        request.response.write(jsonEncode({'ok': false, 'error': 'Invalid JSON'}));
        await request.response.close();
        return;
      }
      final code = (decoded['pairingCode'] ?? '').toString().trim();
      if (_pairingCode.isNotEmpty && code != _pairingCode) {
        request.response.statusCode = HttpStatus.unauthorized;
        request.response
            .write(jsonEncode({'ok': false, 'error': 'Pairing code mismatch'}));
        await request.response.close();
        return;
      }
      final incomingPayload = decoded['payload'];
      if (incomingPayload is Map) {
        await onImportPayload(Map<String, dynamic>.from(incomingPayload));
      }
      final localPayload = await onExportPayload();
      request.response.write(jsonEncode({
        'ok': true,
        'deviceId': _deviceId,
        'deviceName': _deviceName,
        'bubbleId': _bubbleId,
        'payload': localPayload,
      }));
      await request.response.close();
      return;
    }

    request.response.statusCode = HttpStatus.notFound;
    request.response.write(jsonEncode({'ok': false, 'error': 'Not found'}));
    await request.response.close();
  }

  Future<void> stop() async {
    _beaconTimer?.cancel();
    _beaconTimer = null;
    try {
      _udpSocket?.close();
    } catch (_) {}
    _udpSocket = null;
    try {
      await _httpServer?.close(force: true);
    } catch (_) {}
    _httpServer = null;
  }

  Future<void> broadcastDiscovery({
    required int udpPort,
    required int tcpPort,
    required String deviceId,
    required String deviceName,
    required String bubbleId,
  }) async {
    final socket = _udpSocket;
    if (socket == null) return;
    final bytes = utf8.encode(jsonEncode({
      'proto': 'omiatv_bubble_v1',
      'deviceId': deviceId,
      'deviceName': deviceName,
      'bubbleId': bubbleId,
      'port': tcpPort,
    }));
    try {
      socket.send(bytes, InternetAddress('255.255.255.255'), udpPort);
    } catch (_) {}
  }

  Future<Map<String, dynamic>> exchangeWithPeer({
    required String host,
    required int port,
    required String pairingCode,
    required Map<String, dynamic> payload,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6);
    try {
      final uri = Uri(scheme: 'http', host: host, port: port, path: '/bubble/sync');
      final req = await client.postUrl(uri);
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({
        'pairingCode': pairingCode,
        'payload': payload,
      }));
      final res = await req.close().timeout(const Duration(seconds: 10));
      final body = await utf8.decoder.bind(res).join();
      final decoded = jsonDecode(body);
      if (res.statusCode != 200 || decoded is! Map) {
        final err = decoded is Map ? (decoded['error'] ?? 'HTTP ${res.statusCode}') : 'HTTP ${res.statusCode}';
        throw Exception('Sync failed: $err');
      }
      return Map<String, dynamic>.from(decoded);
    } finally {
      client.close(force: true);
    }
  }
}
