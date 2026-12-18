import 'lan_discovery_web.dart'
    if (dart.library.io) 'lan_discovery_io.dart' as impl;
import '../models/remote_models.dart';

abstract class LanDiscoveryPlatform {
  Stream<DiscoveredHost> get stream;
  Future<void> start({int port = 8788});
  void sendProbe({int port = 8788});
  void setPaused(bool paused);
  void dispose();
}

LanDiscoveryPlatform createLanDiscovery() => impl.createPlatformDiscovery();
