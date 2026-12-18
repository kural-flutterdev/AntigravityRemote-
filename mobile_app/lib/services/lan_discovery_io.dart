import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/remote_models.dart';
import 'lan_discovery_service.dart';

class IoLanDiscovery implements LanDiscoveryPlatform {
  RawDatagramSocket? _socket;
  final _controller = StreamController<DiscoveredHost>.broadcast();
  Timer? _probeTimer;
  bool _paused = false;

  @override
  Stream<DiscoveredHost> get stream => _controller.stream;

  @override
  void setPaused(bool paused) {
    _paused = paused;
  }

  void _attachSocketListeners(RawDatagramSocket sock) {
    sock.listen(
      (event) {
        if (event != RawSocketEvent.read) return;
        final dg = sock.receive();
        if (dg == null) return;
        try {
          final raw = utf8.decode(dg.data);
          final parsed = jsonDecode(raw);
          if (parsed is Map<String, dynamic> &&
              parsed['service'] == 'antigravity-remote') {
            final hosts = (parsed['hosts'] as List?)?.map((e) => e.toString()).toList() ?? [];
            final senderIp = dg.address.address;
            if (!hosts.contains(senderIp)) {
              hosts.insert(0, senderIp);
            }
            parsed['hosts'] = hosts;
            _controller.add(DiscoveredHost.fromJson(parsed));
          }
        } catch (_) {
          // Ignore malformed UDP packets
        }
      },
      onError: (_) {
        // Ignore asynchronous socket errors on restricted Android networks
      },
      cancelOnError: false,
    );
  }

  @override
  Future<void> start({int port = 8788}) async {
    if (_socket != null) {
      sendProbe(port: port);
      return;
    }
    try {
      _socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        port,
        reuseAddress: true,
        reusePort: false,
      );
      _socket!.broadcastEnabled = true;
      _attachSocketListeners(_socket!);
      sendProbe(port: port);
      _probeTimer = Timer.periodic(
        const Duration(seconds: 4),
        (_) {
          if (!_paused) sendProbe(port: port);
        },
      );
    } catch (_) {
      try {
        _socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
        _socket!.broadcastEnabled = true;
        _attachSocketListeners(_socket!);
        sendProbe(port: port);
        _probeTimer = Timer.periodic(
          const Duration(seconds: 4),
          (_) {
            if (!_paused) sendProbe(port: port);
          },
        );
      } catch (_) {}
    }
  }

  @override
  void sendProbe({int port = 8788}) {
    final sock = _socket;
    if (sock == null) return;
    final payload = utf8.encode('ANTIGRAVITY_REMOTE_DISCOVER');
    runZonedGuarded(() {
      try {
        sock.send(payload, InternetAddress('255.255.255.255'), port);
      } catch (_) {}
      try {
        sock.send(payload, InternetAddress('127.0.0.1'), port);
      } catch (_) {}
    }, (_, _) {
      // Android 14 may reject raw UDP broadcast asynchronously (EPERM) when Wi-Fi/screen changes
    });
  }

  @override
  void dispose() {
    _probeTimer?.cancel();
    _probeTimer = null;
    _socket?.close();
    _socket = null;
    _controller.close();
  }
}

LanDiscoveryPlatform createPlatformDiscovery() => IoLanDiscovery();
