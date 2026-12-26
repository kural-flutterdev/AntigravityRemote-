import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/remote_models.dart';
import 'bridge_api_client.dart';
import 'lan_discovery_service.dart';

enum ConnectionPhase { disconnected, connecting, connected, reconnecting }

class RemoteController extends ChangeNotifier {
  static const _hostsKey = 'antigravity_remote_saved_hosts_v1';
  static const _activeHostKey = 'antigravity_remote_active_host_v1';
  static const _darkModeKey = 'antigravity_remote_dark_mode_v1';

  final BridgeApiClient _api;
  final LanDiscoveryPlatform _discovery;

  List<HostProfile> _savedHosts = [];
  HostProfile? _activeHost;
  final Map<String, DiscoveredHost> _discovered = {};
  StreamSubscription<DiscoveredHost>? _discoverySub;

  ConnectionPhase _phase = ConnectionPhase.disconnected;
  String? _lastError;
  bool _sidecarConnected = false;
  bool _allowScreenWatch = true;
  bool _allowWorkspaceExec = false;
  bool? _darkModeOverride;

  static const _defaultModelId = 'gemini-4-hydrogen-xhigh';

  List<AgentConversation> _conversations = [];
  List<ProjectWorkspace> _projects = [];
  List<ModelOption> _models = const [
    ModelOption(id: 'gemini-4-hydrogen-xhigh', label: 'Gemini 4 Hydrogen (XHigh)', tier: 'fast'),
    ModelOption(id: 'gemini-4-hydrogen-high', label: 'Gemini 4 Hydrogen (High)', tier: 'fast'),
    ModelOption(id: 'gemini-4-hydrogen-medium', label: 'Gemini 4 Hydrogen (Medium)', tier: 'fast'),
    ModelOption(id: 'gemini-4-neon-xhigh', label: 'Gemini 4 Neon (XHigh)', tier: 'frontier'),
    ModelOption(id: 'gemini-4-neon-high', label: 'Gemini 4 Neon (High)', tier: 'frontier'),
    ModelOption(id: 'gemini-4-carbon-high', label: 'Gemini 4 Carbon (High)', tier: 'frontier'),
    ModelOption(id: 'gemini-pro-orchestrator-neon', label: 'Orchestrator (Neon)', tier: 'orchestrator'),
  ];

  String? _selectedConversationId;
  String _selectedModelId = _defaultModelId;
  String _selectedProjectId = 'outside-of-project';
  String _selectedRunState = 'RUN_STATE_IDLE';
  List<TimelineStep> _timeline = [];
  List<ArtifactItem> _artifacts = [];
  List<Map<String, dynamic>> _queuedMessages = [];
  TokenUsage? _latestUsage;
  SystemTelemetry? _telemetry;

  // Screen watch state
  bool _screenWatchActive = false;
  final ValueNotifier<ScreenFrame?> _screenFrameNotifier = ValueNotifier<ScreenFrame?>(null);
  String _screenTarget = 'antigravity';
  int _screenFps = 4;
  int _screenWidth = 960;
  int _screenQuality = 65;
  int _frameCount = 0;
  double _measuredFps = 0;
  DateTime _fpsWindowStart = DateTime.now();

  // Command composer state
  bool _sendingCommand = false;
  String? _bannerNotice;
  String? _revocationNotice;

  // WebSocket internals
  WebSocketChannel? _ws;
  StreamSubscription? _wsSub;
  Timer? _pingTimer;
  Timer? _reconnectTimer;
  int _reconnectAttempts = 0;
  bool _disposed = false;

  RemoteController({
    BridgeApiClient? api,
    LanDiscoveryPlatform? discovery,
  })  : _api = api ?? BridgeApiClient(),
        _discovery = discovery ?? createLanDiscovery();

  // Public getters
  List<HostProfile> get savedHosts => List.unmodifiable(_savedHosts);
  HostProfile? get activeHost => _activeHost;
  List<DiscoveredHost> get discoveredHosts => _discovered.values.toList()
    ..sort((a, b) => b.seenAt.compareTo(a.seenAt));
  ConnectionPhase get phase => _phase;
  bool get isConnected => _activeHost != null && _phase == ConnectionPhase.connected;
  bool get hasActiveSession => _activeHost != null;
  String? get lastError => _lastError;
  bool get sidecarConnected => _sidecarConnected;
  bool get allowScreenWatch => _allowScreenWatch;
  bool get allowWorkspaceExec => _allowWorkspaceExec;
  bool get isDarkMode => _darkModeOverride ?? false;
  ThemeMode get themeMode {
    if (_darkModeOverride == null) return ThemeMode.system;
    return _darkModeOverride! ? ThemeMode.dark : ThemeMode.light;
  }

  List<AgentConversation> get conversations => _conversations;
  List<ProjectWorkspace> get projects => _projects;
  List<ModelOption> get models => _models;
  String? get selectedConversationId => _selectedConversationId;
  String get selectedModelId => _selectedModelId;
  String get selectedProjectId => _selectedProjectId;
  String get selectedRunState => _selectedRunState;
  List<TimelineStep> get timeline => _timeline;
  List<ArtifactItem> get artifacts => _artifacts;
  List<Map<String, dynamic>> get queuedMessages => _queuedMessages;
  TokenUsage? get latestUsage => _latestUsage;
  SystemTelemetry? get telemetry => _telemetry;

  bool get screenWatchActive => _screenWatchActive;
  ScreenFrame? get latestScreenFrame => _screenFrameNotifier.value;
  ValueListenable<ScreenFrame?> get screenFrameListenable => _screenFrameNotifier;
  String get screenTarget => _screenTarget;
  int get screenFps => _screenFps;
  int get screenWidth => _screenWidth;
  int get screenQuality => _screenQuality;
  double get measuredFps => _measuredFps;

  bool get sendingCommand => _sendingCommand;
  String? get bannerNotice => _bannerNotice;
  String? get revocationNotice => _revocationNotice;
  BridgeApiClient get api => _api;

  AgentConversation? get selectedConversation {
    if (_selectedConversationId == null) return null;
    for (final c in _conversations) {
      if (c.id == _selectedConversationId) return c;
    }
    return null;
  }

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.containsKey(_darkModeKey)) {
      _darkModeOverride = prefs.getBool(_darkModeKey);
    }
    final rawHosts = prefs.getString(_hostsKey);
    if (rawHosts != null) {
      try {
        final list = (jsonDecode(rawHosts) as List)
            .whereType<Map<String, dynamic>>()
            .map(HostProfile.fromJson)
            .toList();
        _savedHosts = list;
      } catch (_) {}
    }

    _discoverySub = _discovery.stream.listen((host) {
      _discovered[host.key] = host;
      notifyListeners();
    });
    unawaited(_discovery.start());

    final lastId = prefs.getString(_activeHostKey);
    if (lastId != null && _savedHosts.isNotEmpty) {
      final match = _savedHosts.where((h) => h.id == lastId).firstOrNull;
      if (match != null) {
        unawaited(connectToSavedHost(match));
      }
    }
    notifyListeners();
  }

  Future<void> toggleDarkMode([bool? currentlyDark]) async {
    final next = !(currentlyDark ?? (_darkModeOverride ?? false));
    _darkModeOverride = next;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_darkModeKey, next);
  }

  void clearBannerNotice() {
    _bannerNotice = null;
    notifyListeners();
  }

  void clearRevocationNotice() {
    if (_revocationNotice == null) return;
    _revocationNotice = null;
    notifyListeners();
  }

  void refreshLanDiscovery() {
    _discovery.sendProbe();
  }

  Future<void> _persistHosts() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _hostsKey,
      jsonEncode(_savedHosts.map((e) => e.toJson()).toList()),
    );
    if (_activeHost != null) {
      await prefs.setString(_activeHostKey, _activeHost!.id);
    } else {
      await prefs.remove(_activeHostKey);
    }
  }

  Future<void> pairWithQrPayload(QrPairingPayload qr, String deviceName) async {
    _lastError = null;
    _revocationNotice = null;
    _phase = ConnectionPhase.connecting;
    notifyListeners();
    try {
      final baseUrl = await _api.pickReachableBaseUrl(qr.hosts, qr.port);
      await pairWithHost(
        baseUrl: baseUrl,
        pin: qr.pin,
        pairingSecret: qr.pairingSecret,
        deviceName: deviceName,
      );
    } catch (e) {
      _phase = ConnectionPhase.disconnected;
      _lastError = e.toString();
      notifyListeners();
      rethrow;
    }
  }

  Future<void> pairWithHost({
    required String baseUrl,
    String? pin,
    String? pairingSecret,
    String deviceName = 'Flutter Remote',
  }) async {
    final normalized = BridgeApiClient.normalizeBaseUrl(baseUrl);
    _lastError = null;
    _revocationNotice = null;
    _phase = ConnectionPhase.connecting;
    notifyListeners();

    try {
      final platformLabel = kIsWeb
          ? 'web'
          : defaultTargetPlatform.name.toLowerCase();
      final res = await _api.pair(
        normalized,
        pin: pin,
        pairingSecret: pairingSecret,
        deviceName: deviceName,
        platform: platformLabel,
      );
      final token = res['token']?.toString() ?? '';
      final dev = res['device'] as Map<String, dynamic>? ?? {};
      final hostInfo = res['host'] as Map<String, dynamic>? ?? {};

      final profile = HostProfile(
        id: dev['id']?.toString() ?? '${DateTime.now().millisecondsSinceEpoch}',
        name: hostInfo['deviceName']?.toString() ?? Uri.parse(normalized).host,
        baseUrl: normalized,
        token: token,
        lastConnectedAt: DateTime.now(),
      );

      _savedHosts.removeWhere((h) => h.baseUrl == normalized);
      _savedHosts.insert(0, profile);
      _activeHost = profile;
      try {
        await _bootstrapAndConnectWs();
        await _persistHosts();
      } catch (e) {
        _activeHost = null;
        await _persistHosts();
        rethrow;
      }
    } catch (e) {
      _phase = ConnectionPhase.disconnected;
      _lastError = e.toString();
      notifyListeners();
      rethrow;
    }
  }

  Future<void> connectToSavedHost(HostProfile host) async {
    _activeHost = host;
    _lastError = null;
    _revocationNotice = null;
    _phase = ConnectionPhase.connecting;
    notifyListeners();
    await _persistHosts();
    try {
      await _bootstrapAndConnectWs();
    } on BridgeApiException catch (e) {
      if (e.statusCode == 401) {
        _handleRevokedSession(
          hostId: host.id,
          reason: 'Device access was revoked on your PC. Please pair again.',
        );
        return;
      }
      await _handleConnectFailure(host, e);
    } catch (e) {
      await _handleConnectFailure(host, e);
    }
  }

  Future<void> _handleConnectFailure(HostProfile host, Object error) async {
    if (_disposed || _activeHost?.id != host.id) return;
    // Fallback: if saved IP is unreachable (e.g. switched to USB ADB or IP changed), probe loopback & discovered hosts
    try {
      final fallbackUrl = await _findReachableFallbackUrl(host);
      if (fallbackUrl != null && fallbackUrl != host.baseUrl) {
        final updated = HostProfile(
          id: host.id,
          name: host.name,
          baseUrl: fallbackUrl,
          token: host.token,
          lastConnectedAt: DateTime.now(),
        );
        _savedHosts.removeWhere((h) => h.id == host.id);
        _savedHosts.insert(0, updated);
        _activeHost = updated;
        await _persistHosts();
        try {
          await _bootstrapAndConnectWs();
          return;
        } on BridgeApiException catch (e) {
          if (e.statusCode == 401) {
            _handleRevokedSession(
              hostId: host.id,
              reason: 'Device access was revoked on your PC. Please pair again.',
            );
            return;
          }
        } catch (_) {}
      }
    } on BridgeApiException catch (e) {
      if (e.statusCode == 401) {
        _handleRevokedSession(
          hostId: host.id,
          reason: 'Device access was revoked on your PC. Please pair again.',
        );
        return;
      }
    }
    if (_disposed || _activeHost?.id != host.id) return;
    _phase = ConnectionPhase.reconnecting;
    _lastError = error.toString();
    notifyListeners();
    _scheduleReconnect();
  }

  Future<String?> _findReachableFallbackUrl(HostProfile host) async {
    final port = Uri.tryParse(host.baseUrl)?.port ?? 8787;
    final candidates = <String>{
      'http://127.0.0.1:$port',
      for (final d in _discovered.values)
        for (final ip in d.hosts) BridgeApiClient.normalizeBaseUrl(ip, defaultPort: d.port),
    }..remove(host.baseUrl);

    for (final url in candidates) {
      try {
        await _api.getJson(
          url,
          host.token,
          '/api/telemetry',
          timeout: const Duration(seconds: 2),
        );
        return url;
      } on BridgeApiException catch (e) {
        if (e.statusCode == 401) rethrow;
      } catch (_) {}
    }
    return null;
  }

  Future<void> removeSavedHost(String hostId) async {
    if (_activeHost?.id == hostId) {
      await disconnect();
    }
    _savedHosts.removeWhere((h) => h.id == hostId);
    await _persistHosts();
    notifyListeners();
  }

  ({StreamSubscription? sub, WebSocketChannel? ws}) _resetSessionStateSync() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _pingTimer?.cancel();
    _pingTimer = null;
    _reconnectAttempts = 0;

    final sub = _wsSub;
    _wsSub = null;
    final ws = _ws;
    _ws = null;

    _activeHost = null;
    _discovery.setPaused(false);
    _screenWatchActive = false;
    _screenFrameNotifier.value = null;
    _frameCount = 0;
    _measuredFps = 0;
    _phase = ConnectionPhase.disconnected;
    _sidecarConnected = false;
    _conversations = [];
    _projects = [];
    _timeline = [];
    _artifacts = [];
    _queuedMessages = [];
    _latestUsage = null;
    _telemetry = null;
    _selectedConversationId = null;
    _selectedRunState = 'RUN_STATE_IDLE';
    _bannerNotice = null;
    notifyListeners();
    return (sub: sub, ws: ws);
  }

  void _handleRevokedSession({String? hostId, String? reason}) {
    if (_disposed) return;
    final targetId = (hostId != null && hostId.isNotEmpty) ? hostId : _activeHost?.id;
    final msg = (reason != null && reason.trim().isNotEmpty)
        ? reason.trim()
        : 'Device access was revoked on your PC. Please pair again.';
    final removedSaved =
        targetId != null && _savedHosts.any((h) => h.id == targetId);
    if (removedSaved) {
      _savedHosts.removeWhere((h) => h.id == targetId);
    }
    final isActiveTarget =
        _activeHost != null && (targetId == null || _activeHost!.id == targetId);

    _revocationNotice = msg;
    _lastError = msg;

    if (isActiveTarget) {
      final handles = _resetSessionStateSync();
      if (handles.sub != null) unawaited(handles.sub!.cancel());
      if (handles.ws != null) unawaited(handles.ws!.sink.close());
    } else {
      notifyListeners();
    }
    if (removedSaved || isActiveTarget) {
      unawaited(_persistHosts());
    }
  }

  Future<T> _guardAuth<T>(HostProfile host, Future<T> Function() action) async {
    try {
      return await action();
    } on BridgeApiException catch (e) {
      if (e.statusCode == 401) {
        _handleRevokedSession(
          hostId: host.id,
          reason: 'Device access was revoked on your PC. Please pair again.',
        );
      }
      rethrow;
    }
  }

  Future<void> disconnect() async {
    _revocationNotice = null;
    final handles = _resetSessionStateSync();
    await handles.sub?.cancel();
    await handles.ws?.sink.close();
    await _persistHosts();
  }

  Future<void> _bootstrapAndConnectWs() async {
    final host = _activeHost;
    if (host == null) return;

    final boot = await _api.getJson(host.baseUrl, host.token, '/api/bootstrap');
    _applyBootstrap(boot);
    _openWebSocket(host);
  }

  void _applyBootstrap(Map<String, dynamic> boot) {
    final agy = boot['antigravity'] as Map<String, dynamic>? ?? {};
    final settings = boot['settings'] as Map<String, dynamic>? ?? {};

    _sidecarConnected = agy['connected'] == true;
    _allowScreenWatch = settings['allowScreenWatch'] != false;
    _allowWorkspaceExec = settings['allowWorkspaceExec'] == true;

    final rawModels = (boot['models'] as List?)?.whereType<Map<String, dynamic>>().toList();
    if (rawModels != null && rawModels.isNotEmpty) {
      _models = rawModels.map(ModelOption.fromJson).toList();
    }
    if (_models.isNotEmpty && !_models.any((m) => m.id == _selectedModelId)) {
      final serverDefault = settings['defaultModel']?.toString() ?? '';
      if (_models.any((m) => m.id == serverDefault)) {
        _selectedModelId = serverDefault;
      } else {
        _selectedModelId = _models.first.id;
      }
    }

    final rawProjects = (boot['projects'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? [];
    _projects = rawProjects.map(ProjectWorkspace.fromJson).toList();

    final rawConvs = (boot['conversations'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? [];
    _conversations = rawConvs.map(AgentConversation.fromJson).toList();

    if (boot['telemetry'] is Map<String, dynamic>) {
      _telemetry = SystemTelemetry.fromJson(boot['telemetry'] as Map<String, dynamic>);
    }

    if (_selectedConversationId == null && _conversations.isNotEmpty) {
      _selectedConversationId = _conversations.first.id;
      unawaited(selectConversation(_selectedConversationId!));
    }
    notifyListeners();
  }

  void _openWebSocket(HostProfile host) {
    _wsSub?.cancel();
    _ws?.sink.close();
    _pingTimer?.cancel();
    _discovery.setPaused(true);

    final uri = Uri.parse(host.baseUrl);
    final wsScheme = uri.scheme == 'https' ? 'wss' : 'ws';
    final wsUri = Uri.parse(
      '$wsScheme://${uri.host}:${uri.port}/ws?token=${Uri.encodeQueryComponent(host.token)}',
    );

    try {
      _ws = WebSocketChannel.connect(wsUri);
      unawaited(
        _ws!.ready.catchError((Object err) {
          if (!_disposed) {
            _lastError = err.toString();
          }
        }),
      );
      _phase = ConnectionPhase.connected;
      _reconnectAttempts = 0;
      _lastError = null;
      notifyListeners();

      if (_selectedConversationId != null) {
        _sendWs({'type': 'watch_conversation', 'conversationId': _selectedConversationId});
      }
      if (_screenWatchActive) {
        _sendWs({
          'type': 'screen_subscribe',
          'enabled': true,
          'config': {
            'target': _screenTarget,
            'fps': _screenFps,
            'width': _screenWidth,
            'quality': _screenQuality,
          },
        });
      }

      _pingTimer = Timer.periodic(const Duration(seconds: 20), (_) {
        _sendWs({'type': 'ping'});
      });

      _wsSub = _ws!.stream.listen(
        (event) {
          if (event is Uint8List) {
            _handleBinaryFrame(event);
          } else if (event is List<int>) {
            _handleBinaryFrame(Uint8List.fromList(event));
          } else if (event is String) {
            _handleTextEvent(event);
          }
        },
        onError: (err) {
          _lastError = err.toString();
          _onWsDisconnected(error: err);
        },
        onDone: _onWsDisconnected,
      );
    } catch (e) {
      _lastError = e.toString();
      _onWsDisconnected(error: e);
    }
  }

  void _onWsDisconnected({Object? error}) {
    if (_disposed || _activeHost == null) return;
    final closeCode = _ws?.closeCode;
    final closeReason = _ws?.closeReason;
    final errText = error?.toString() ?? '';
    final revokedByClose = closeCode == 4001 ||
        (closeReason != null && closeReason.toLowerCase().contains('revoked'));
    final revokedByHandshake =
        errText.contains('401') && errText.toLowerCase().contains('unauthorized');
    if (revokedByClose || revokedByHandshake) {
      _handleRevokedSession(
        reason: (closeReason != null && closeReason.trim().isNotEmpty)
            ? closeReason
            : null,
      );
      return;
    }
    _pingTimer?.cancel();
    _phase = ConnectionPhase.reconnecting;
    notifyListeners();
    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (_disposed || _activeHost == null) return;
    _reconnectTimer?.cancel();
    _reconnectAttempts += 1;
    final delaySec = (_reconnectAttempts <= 3) ? 2 : 5;
    _reconnectTimer = Timer(Duration(seconds: delaySec), () {
      if (_activeHost != null && !_disposed) {
        unawaited(connectToSavedHost(_activeHost!));
      }
    });
  }

  void _sendWs(Map<String, dynamic> payload) {
    try {
      _ws?.sink.add(jsonEncode(payload));
    } catch (_) {}
  }

  void _handleBinaryFrame(Uint8List bytes) {
    final frame = ScreenFrame.tryDecodeBinary(bytes);
    if (frame == null) return;
    _frameCount += 1;
    final now = DateTime.now();
    final elapsedMs = now.difference(_fpsWindowStart).inMilliseconds;
    if (elapsedMs >= 1000) {
      _measuredFps = (_frameCount * 1000) / elapsedMs;
      _frameCount = 0;
      _fpsWindowStart = now;
    }
    _screenFrameNotifier.value = frame;
  }

  void _handleTextEvent(String raw) {
    try {
      final msg = jsonDecode(raw);
      if (msg is! Map<String, dynamic>) return;
      final type = msg['type']?.toString();
      if (type == 'conversations_list') {
        final rawList = (msg['conversations'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? [];
        _conversations = rawList.map(AgentConversation.fromJson).toList();
        notifyListeners();
      } else if (type == 'transcript_update') {
        if (msg['conversationId'] == _selectedConversationId) {
          _selectedRunState = msg['runState']?.toString() ?? 'RUN_STATE_IDLE';
          final rawTl = (msg['timeline'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? [];
          _timeline = rawTl.map(TimelineStep.fromJson).toList();
          final rawArt = (msg['artifacts'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? [];
          _artifacts = rawArt.map(ArtifactItem.fromJson).toList();
          _queuedMessages = (msg['queued'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? [];
          if (msg['latestUsage'] is Map<String, dynamic>) {
            _latestUsage = TokenUsage.fromJson(msg['latestUsage'] as Map<String, dynamic>);
          }
          notifyListeners();
        }
      } else if (type == 'device_revoked') {
        _handleRevokedSession(
          hostId: msg['deviceId']?.toString(),
          reason: msg['reason']?.toString(),
        );
      } else if (type == 'agent_finished') {
        final title = msg['title']?.toString() ?? 'Antigravity task';
        _bannerNotice = 'Finished: $title';
        notifyListeners();
      } else if (type == 'welcome') {
        final agy = msg['antigravity'] as Map<String, dynamic>? ?? {};
        _sidecarConnected = agy['connected'] == true;
        final settings = msg['settings'] as Map<String, dynamic>? ?? {};
        _allowScreenWatch = settings['allowScreenWatch'] != false;
        _allowWorkspaceExec = settings['allowWorkspaceExec'] == true;
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> refreshConversations() async {
    final host = _activeHost;
    if (host == null) return;
    try {
      final res = await _guardAuth(
        host,
        () => _api.getJson(host.baseUrl, host.token, '/api/conversations'),
      );
      if (_disposed || _activeHost?.id != host.id) return;
      final list = (res['conversations'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? [];
      _conversations = list.map(AgentConversation.fromJson).toList();
      notifyListeners();
    } catch (e) {
      if (_disposed) return;
      _lastError = e.toString();
      notifyListeners();
    }
  }

  Future<void> selectConversation(String conversationId) async {
    _selectedConversationId = conversationId;
    _timeline = [];
    _artifacts = [];
    notifyListeners();

    _sendWs({'type': 'watch_conversation', 'conversationId': conversationId});

    final host = _activeHost;
    if (host == null) return;
    try {
      final res = await _guardAuth(
        host,
        () => _api.getJson(
          host.baseUrl,
          host.token,
          '/api/conversations/$conversationId',
        ),
      );
      if (_disposed || _activeHost?.id != host.id || _selectedConversationId != conversationId) return;
      final conv = res['conversation'] as Map<String, dynamic>?;
      final state = conv?['state'] as Map<String, dynamic>?;
      _selectedRunState = state?['runState']?.toString() ?? 'RUN_STATE_IDLE';
      _timeline = ((res['timeline'] as List?) ?? [])
          .whereType<Map<String, dynamic>>()
          .map(TimelineStep.fromJson)
          .toList();
      _artifacts = ((res['artifacts'] as List?) ?? [])
          .whereType<Map<String, dynamic>>()
          .map(ArtifactItem.fromJson)
          .toList();
      _queuedMessages = ((res['queued'] as List?) ?? [])
          .whereType<Map<String, dynamic>>()
          .toList();
      if (res['latestUsage'] is Map<String, dynamic>) {
        _latestUsage = TokenUsage.fromJson(res['latestUsage'] as Map<String, dynamic>);
      } else {
        _latestUsage = null;
      }
      notifyListeners();
    } catch (e) {
      if (_disposed) return;
      _lastError = e.toString();
      notifyListeners();
    }
  }

  void setSelectedModel(String modelId) {
    _selectedModelId = modelId;
    notifyListeners();
  }

  void setSelectedProject(String projectId) {
    _selectedProjectId = projectId;
    notifyListeners();
  }

  Future<List<UploadedAttachment>> uploadAttachments(
    List<PendingAttachment> attachments,
  ) async {
    final host = _activeHost;
    if (host == null) {
      throw BridgeApiException('Not connected to a PC bridge.');
    }
    final uploaded = <UploadedAttachment>[];
    for (final att in attachments) {
      final Map<String, dynamic> res;
      try {
        res = await _guardAuth(
          host,
          () => _api.uploadFile(
            host.baseUrl,
            host.token,
            filename: att.name,
            bytes: att.bytes,
            mimeType: att.mimeType,
          ),
        );
      } on BridgeApiException catch (e) {
        if (e.statusCode == 404) {
          throw BridgeApiException(
            'PC Bridge needs a restart to enable file uploads (404 on /api/uploads). Reload Antigravity Desktop or restart the bridge.',
            404,
          );
        }
        rethrow;
      }
      final fileMap = res['file'] as Map<String, dynamic>? ?? res;
      uploaded.add(UploadedAttachment.fromJson(fileMap));
    }
    return uploaded;
  }

  Future<Map<String, dynamic>> sendCommand({
    required String prompt,
    required String mode, // 'new', 'continue', 'shell'
    String? title,
    String? conversationId,
    String? projectId,
    List<PendingAttachment> attachments = const [],
  }) async {
    final host = _activeHost;
    if (host == null) {
      throw BridgeApiException('Not connected to a PC bridge.');
    }
    _sendingCommand = true;
    notifyListeners();
    try {
      final uploaded = attachments.isNotEmpty
          ? await uploadAttachments(attachments)
          : const <UploadedAttachment>[];
      final targetConvId = conversationId ?? _selectedConversationId;
      final targetConvProjectId = (mode == 'continue')
          ? _conversations
              .where((c) => c.id == targetConvId)
              .firstOrNull
              ?.projectId
          : null;
      final rawProjectId = projectId ??
          ((targetConvProjectId != null && targetConvProjectId.isNotEmpty)
              ? targetConvProjectId
              : _selectedProjectId);
      final effectiveProjectId =
          rawProjectId.trim().isEmpty ? 'outside-of-project' : rawProjectId.trim();

      final Map<String, dynamic> res;
      try {
        res = await _guardAuth(
          host,
          () => _api.postJson(host.baseUrl, host.token, '/api/commands', {
            'mode': mode,
            'prompt': prompt,
            'model': _selectedModelId,
            'projectId': effectiveProjectId,
            if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
            if (mode == 'continue') 'conversationId': targetConvId,
            if (uploaded.isNotEmpty)
              'attachments': uploaded.map((e) => e.toJson()).toList(),
          }),
        );
      } on BridgeApiException catch (e) {
        if (e.statusCode == 401) {
          throw BridgeApiException(
            'Device session expired or revoked (401). Please re-pair with your PC.',
            401,
          );
        }
        rethrow;
      }

      if (mode == 'new' && res['conversation'] is Map<String, dynamic>) {
        final created = AgentConversation.fromJson(res['conversation'] as Map<String, dynamic>);
        _conversations.removeWhere((c) => c.id == created.id);
        _conversations.insert(0, created);
        await selectConversation(created.id);
      } else if (mode == 'continue') {
        final targetId = conversationId ?? _selectedConversationId;
        if (targetId != null) {
          unawaited(selectConversation(targetId));
        }
      }
      unawaited(refreshConversations());
      return res;
    } finally {
      _sendingCommand = false;
      notifyListeners();
    }
  }

  Future<void> updateConversationFlags(
    String conversationId, {
    String? title,
    bool? pinned,
    bool? starred,
    bool? archived,
  }) async {
    final host = _activeHost;
    if (host == null) return;
    await _guardAuth(
      host,
      () => _api.patchJson(host.baseUrl, host.token, '/api/conversations/$conversationId', {
        'annotations': {
          'title': ?title,
          'pinned': ?pinned,
          'starred': ?starred,
          'archived': ?archived,
        },
      }),
    );
    await refreshConversations();
  }

  Future<void> deleteConversation(String conversationId) async {
    final host = _activeHost;
    if (host == null) return;
    await _guardAuth(
      host,
      () => _api.deleteJson(host.baseUrl, host.token, '/api/conversations/$conversationId'),
    );
    _conversations.removeWhere((c) => c.id == conversationId);
    if (_selectedConversationId == conversationId) {
      _selectedConversationId = _conversations.isNotEmpty ? _conversations.first.id : null;
      if (_selectedConversationId != null) {
        unawaited(selectConversation(_selectedConversationId!));
      } else {
        _timeline = [];
        _artifacts = [];
      }
    }
    notifyListeners();
  }

  void setScreenWatch(bool enabled) {
    _screenWatchActive = enabled;
    if (!enabled) {
      _frameCount = 0;
      _measuredFps = 0;
      _fpsWindowStart = DateTime.now();
    }
    _sendWs({
      'type': 'screen_subscribe',
      'enabled': enabled,
      'config': {
        'target': _screenTarget,
        'fps': _screenFps,
        'width': _screenWidth,
        'quality': _screenQuality,
      },
    });
    notifyListeners();
  }

  void updateScreenConfig({String? target, int? fps, int? width, int? quality}) {
    if (target != null) _screenTarget = target;
    if (fps != null) _screenFps = fps;
    if (width != null) _screenWidth = width;
    if (quality != null) _screenQuality = quality;
    _sendWs({
      'type': 'screen_config',
      'config': {
        'target': _screenTarget,
        'fps': _screenFps,
        'width': _screenWidth,
        'quality': _screenQuality,
      },
    });
    notifyListeners();
  }

  Future<void> refreshTelemetry() async {
    final host = _activeHost;
    if (host == null) return;
    try {
      final res = await _guardAuth(
        host,
        () => _api.getJson(host.baseUrl, host.token, '/api/telemetry'),
      );
      if (_disposed || _activeHost?.id != host.id) return;
      if (res['telemetry'] is Map<String, dynamic>) {
        _telemetry = SystemTelemetry.fromJson(res['telemetry'] as Map<String, dynamic>);
        notifyListeners();
      }
    } catch (e) {
      if (_disposed) return;
      _lastError = e.toString();
      notifyListeners();
    }
  }

  Future<void> refreshProjects() async {
    final host = _activeHost;
    if (host == null) return;
    try {
      final res = await _guardAuth(
        host,
        () => _api.getJson(host.baseUrl, host.token, '/api/projects'),
      );
      if (_disposed || _activeHost?.id != host.id) return;
      final list = (res['projects'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? [];
      _projects = list.map(ProjectWorkspace.fromJson).toList();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> addWorkspacePath(String path) async {
    final host = _activeHost;
    if (host == null) return;
    final res = await _guardAuth(
      host,
      () => _api.postJson(host.baseUrl, host.token, '/api/projects', {'path': path}),
    );
    if (_disposed || _activeHost?.id != host.id) return;
    final list = (res['projects'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? [];
    _projects = list.map(ProjectWorkspace.fromJson).toList();
    notifyListeners();
  }

  Future<GitWorkspaceStatus> fetchGitStatus(String projectId) async {
    final host = _activeHost;
    if (host == null) throw BridgeApiException('Not connected to a PC bridge.');
    final res = await _guardAuth(
      host,
      () => _api.getJson(
        host.baseUrl,
        host.token,
        '/api/workspace/git?projectId=${Uri.encodeQueryComponent(projectId)}',
      ),
    );
    return GitWorkspaceStatus.fromJson(res);
  }

  Future<String> fetchGitDiff(String projectId, {String file = ''}) async {
    final host = _activeHost;
    if (host == null) throw BridgeApiException('Not connected to a PC bridge.');
    final res = await _guardAuth(
      host,
      () => _api.getJson(
        host.baseUrl,
        host.token,
        '/api/workspace/diff?projectId=${Uri.encodeQueryComponent(projectId)}&file=${Uri.encodeQueryComponent(file)}',
      ),
    );
    return res['diff']?.toString() ?? '';
  }

  Future<List<WorkspaceEntry>> fetchDirectory(String projectId, {String path = ''}) async {
    final host = _activeHost;
    if (host == null) throw BridgeApiException('Not connected to a PC bridge.');
    final res = await _guardAuth(
      host,
      () => _api.getJson(
        host.baseUrl,
        host.token,
        '/api/workspace/files?projectId=${Uri.encodeQueryComponent(projectId)}&path=${Uri.encodeQueryComponent(path)}',
      ),
    );
    return ((res['entries'] as List?) ?? [])
        .whereType<Map<String, dynamic>>()
        .map(WorkspaceEntry.fromJson)
        .toList();
  }

  Future<String> fetchFileContent(String projectId, String relPath) async {
    final host = _activeHost;
    if (host == null) throw BridgeApiException('Not connected to a PC bridge.');
    final res = await _guardAuth(
      host,
      () => _api.getJson(
        host.baseUrl,
        host.token,
        '/api/workspace/file?projectId=${Uri.encodeQueryComponent(projectId)}&path=${Uri.encodeQueryComponent(relPath)}',
      ),
    );
    return res['content']?.toString() ?? '';
  }

  Future<String> fetchArtifactText(String conversationId, String relPath) async {
    final host = _activeHost;
    if (host == null) throw BridgeApiException('Not connected to a PC bridge.');
    final res = await _guardAuth(
      host,
      () => _api.getJson(
        host.baseUrl,
        host.token,
        '/api/conversations/$conversationId/artifact?path=${Uri.encodeQueryComponent(relPath)}',
      ),
    );
    return res['content']?.toString() ?? '';
  }

  Future<Uint8List> fetchArtifactBytes(String conversationId, String relPath) async {
    final host = _activeHost;
    if (host == null) throw BridgeApiException('Not connected to a PC bridge.');
    return _guardAuth(
      host,
      () => _api.getBytes(
        host.baseUrl,
        host.token,
        '/api/conversations/$conversationId/artifact?path=${Uri.encodeQueryComponent(relPath)}',
      ),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _discoverySub?.cancel();
    _discovery.dispose();
    _reconnectTimer?.cancel();
    _pingTimer?.cancel();
    _wsSub?.cancel();
    _ws?.sink.close();
    _screenFrameNotifier.dispose();
    _api.dispose();
    super.dispose();
  }
}
