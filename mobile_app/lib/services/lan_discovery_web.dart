import 'dart:async';
import '../models/remote_models.dart';
import 'lan_discovery_service.dart';

class WebLanDiscovery implements LanDiscoveryPlatform {
  final _controller = StreamController<DiscoveredHost>.broadcast();

  @override
  Stream<DiscoveredHost> get stream => _controller.stream;

  @override
  Future<void> start({int port = 8788}) async {}

  @override
  void sendProbe({int port = 8788}) {}

  @override
  void setPaused(bool paused) {}

  @override
  void dispose() {
    _controller.close();
  }
}

LanDiscoveryPlatform createPlatformDiscovery() => WebLanDiscovery();
