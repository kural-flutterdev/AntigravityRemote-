import 'dart:convert';
import 'dart:typed_data';

import 'package:antigravity_remote/main.dart';
import 'package:antigravity_remote/models/remote_models.dart';
import 'package:antigravity_remote/screens/home_shell.dart';
import 'package:antigravity_remote/screens/qr_scanner_screen.dart';
import 'package:antigravity_remote/screens/workspace_screen.dart';
import 'package:antigravity_remote/services/bridge_api_client.dart';
import 'package:antigravity_remote/services/lan_discovery_service.dart';
import 'package:antigravity_remote/services/remote_controller.dart';
import 'package:antigravity_remote/theme/app_theme.dart';
import 'package:antigravity_remote/widgets/command_composer.dart';
import 'package:antigravity_remote/widgets/project_allocator_sheet.dart';
import 'package:antigravity_remote/widgets/timeline_card.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoopLanDiscovery implements LanDiscoveryPlatform {
  @override
  void dispose() {}

  @override
  void sendProbe({int port = 8788}) {}

  @override
  void setPaused(bool paused) {}

  @override
  Future<void> start({int port = 8788}) async {}

  @override
  Stream<DiscoveredHost> get stream => const Stream.empty();
}

class _TestWorkspaceController extends RemoteController {
  final List<ProjectWorkspace> _mockProjects;
  final List<AgentConversation> mockConvs;
  final HostProfile? mockHost;

  _TestWorkspaceController(
    this._mockProjects, {
    this.mockConvs = const [],
    this.mockHost,
  }) : super(discovery: _NoopLanDiscovery());

  @override
  HostProfile? get activeHost => mockHost;

  @override
  ConnectionPhase get phase =>
      mockHost != null ? ConnectionPhase.connected : ConnectionPhase.disconnected;

  @override
  bool get sidecarConnected => mockHost != null;

  @override
  List<ProjectWorkspace> get projects => _mockProjects;

  @override
  List<AgentConversation> get conversations => mockConvs;

  @override
  Future<void> refreshProjects() async {}

  @override
  Future<void> refreshTelemetry() async {}

  @override
  Future<GitWorkspaceStatus> fetchGitStatus(String projectId) async {
    return const GitWorkspaceStatus(
      workspacePath: r'D:\Projects\SampleApi',
      isGitRepo: true,
      branch: 'main',
      changedCount: 0,
      changes: [],
      recentCommits: [],
    );
  }

  @override
  Future<List<WorkspaceEntry>> fetchDirectory(String projectId, {String path = ''}) async {
    return const [];
  }
}

void main() {
  test('QrPairingPayload.tryParse parses valid payload and rejects unrelated or credential-less QR', () {
    final valid = jsonEncode({
      'service': 'antigravity-remote',
      'name': 'Workstation',
      'hosts': ['192.168.1.25', ''],
      'port': 8787,
      'pin': '654321',
      'pairingSecret': 'sec123',
    });
    final parsed = QrPairingPayload.tryParse('\uFEFF $valid ');
    expect(parsed, isNotNull);
    expect(parsed!.name, 'Workstation');
    expect(parsed.hosts, ['192.168.1.25']);
    expect(parsed.port, 8787);
    expect(parsed.pin, '654321');
    expect(parsed.pairingSecret, 'sec123');
    expect(QrPairingPayload.tryParse('https://example.com'), isNull);
    // UDP discovery announcements carry service but no pin/pairingSecret
    expect(
      QrPairingPayload.tryParse(jsonEncode({
        'service': 'antigravity-remote',
        'hosts': ['192.168.1.25'],
        'port': 8787,
      })),
      isNull,
    );
  });

  test('BridgeApiClient.pickReachableBaseUrl selects healthy bridge and falls back to 127.0.0.1 for USB ADB', () async {
    final lanClient = MockClient((req) async {
      if (req.url.host == '172.25.0.1') {
        return http.Response('error', 503);
      }
      if (req.url.host == '192.168.1.50' && req.url.path == '/api/health') {
        return http.Response(
          jsonEncode({'ok': true, 'service': 'antigravity-remote'}),
          200,
        );
      }
      return http.Response('{}', 404);
    });
    final lanApi = BridgeApiClient(client: lanClient);
    expect(
      await lanApi.pickReachableBaseUrl(['172.25.0.1', '192.168.1.50'], 8787),
      'http://192.168.1.50:8787',
    );

    final usbFallbackClient = MockClient((req) async {
      if (req.url.host == '127.0.0.1' && req.url.path == '/api/health') {
        return http.Response(
          jsonEncode({'ok': true, 'service': 'antigravity-remote'}),
          200,
        );
      }
      throw http.ClientException('unreachable', req.url);
    });
    final usbApi = BridgeApiClient(client: usbFallbackClient);
    expect(
      await usbApi.pickReachableBaseUrl(['192.168.1.50'], 8787),
      'http://127.0.0.1:8787',
    );
  });

  test('RemoteController.pairWithHost keeps hasActiveSession false when bootstrap fails', () async {
    SharedPreferences.setMockInitialValues({});
    final client = MockClient((req) async {
      if (req.url.path == '/api/pair') {
        return http.Response(
          jsonEncode({
            'token': 'tok-123',
            'device': {'id': 'dev-1', 'name': 'Phone', 'platform': 'android'},
            'host': {'deviceName': 'TestPC', 'port': 8787},
          }),
          200,
        );
      }
      if (req.url.path == '/api/bootstrap') {
        return http.Response(jsonEncode({'error': 'Bootstrap failed'}), 500);
      }
      return http.Response('{}', 404);
    });

    final controller = RemoteController(
      api: BridgeApiClient(client: client),
      discovery: _NoopLanDiscovery(),
    );

    await expectLater(
      controller.pairWithHost(
        baseUrl: 'http://192.168.1.50:8787',
        pairingSecret: 'sec123',
      ),
      throwsA(isA<BridgeApiException>()),
    );
    expect(controller.hasActiveSession, isFalse);
    expect(controller.phase, ConnectionPhase.disconnected);
    expect(
      controller.models.any((m) => m.id == 'flash' || m.id == 'pro' || m.id == 'flash_lite'),
      isFalse,
    );
    expect(controller.selectedModelId, 'gemini-4-hydrogen-xhigh');
    controller.dispose();
  });

  testWidgets(
    'QrScannerScreen paste mode rejects invalid text and returns parsed QrPairingPayload',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      QrPairingPayload? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  result = await Navigator.of(ctx).push<QrPairingPayload>(
                    MaterialPageRoute(builder: (_) => const QrScannerScreen()),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'not-json');
    await tester.tap(find.text('Pair with Payload'));
    await tester.pump();
    expect(find.text('Not an Antigravity Remote pairing QR code.'), findsOneWidget);
    expect(result, isNull);

    final validJson = jsonEncode({
      'service': 'antigravity-remote',
      'name': 'Workstation',
      'hosts': ['192.168.1.50'],
      'port': 8787,
      'pin': '123456',
      'pairingSecret': 'sec999',
    });
    await tester.enterText(find.byType(TextField), validJson);
    await tester.tap(find.text('Pair with Payload'));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.pairingSecret, 'sec999');
    expect(result!.hosts, ['192.168.1.50']);
  });

  test('ScreenFrame.tryDecodeBinary decodes magic header, metadata, and JPEG payload', () {
    final metaBytes = utf8.encode(jsonEncode({
      'width': 960,
      'height': 540,
      'target': 'antigravity',
      'windowTitle': 'Antigravity',
      'fallback': false,
      'ts': 123456,
    }));
    final jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9]);
    final packet = BytesBuilder()
      ..addByte(0x53)
      ..addByte((metaBytes.length >> 8) & 0xFF)
      ..addByte(metaBytes.length & 0xFF)
      ..add(metaBytes)
      ..add(jpeg);

    final frame = ScreenFrame.tryDecodeBinary(packet.toBytes());
    expect(frame, isNotNull);
    expect(frame!.width, 960);
    expect(frame.height, 540);
    expect(frame.windowTitle, 'Antigravity');
    expect(frame.jpegBytes, jpeg);
  });

  test('BridgeApiClient.normalizeBaseUrl handles bare IPs and full URLs', () {
    expect(BridgeApiClient.normalizeBaseUrl('192.168.1.10'), 'http://192.168.1.10:8787');
    expect(BridgeApiClient.normalizeBaseUrl('192.168.1.10:9000'), 'http://192.168.1.10:9000');
    expect(BridgeApiClient.normalizeBaseUrl('http://127.0.0.1:8787/'), 'http://127.0.0.1:8787');
  });

  testWidgets('PairingScreen renders QR, USB ADB, LAN empty state, and hints when USB tunnel is offline', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final offlineClient = MockClient((req) async {
      throw http.ClientException('Connection refused', req.url);
    });
    final offlineController = RemoteController(
      api: BridgeApiClient(client: offlineClient),
      discovery: _NoopLanDiscovery(),
    );
    addTearDown(offlineController.dispose);

    await tester.pumpWidget(AntigravityRemoteApp(controller: offlineController));
    await tester.pumpAndSettle();

    expect(find.text('Antigravity Remote'), findsOneWidget);
    expect(find.text('Scan Host QR'), findsOneWidget);
    expect(find.text('USB ADB'), findsOneWidget);
    expect(find.text('Pair & Connect'), findsOneWidget);
    expect(find.text('No PC found on Wi-Fi yet'), findsOneWidget);
    expect(find.text('Scan again'), findsOneWidget);

    await tester.tap(find.text('USB ADB'));
    await tester.pumpAndSettle();
    expect(find.textContaining('USB tunnel not detected'), findsOneWidget);
  });

  testWidgets('PairingScreen USB ADB button opens PIN dialog when 127.0.0.1:8787 is healthy', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final onlineClient = MockClient((req) async {
      if (req.url.host == '127.0.0.1' && req.url.path == '/api/health') {
        return http.Response(
          jsonEncode({'ok': true, 'service': 'antigravity-remote', 'deviceName': 'DevPC'}),
          200,
        );
      }
      return http.Response('{}', 404);
    });
    final onlineController = RemoteController(
      api: BridgeApiClient(client: onlineClient),
      discovery: _NoopLanDiscovery(),
    );
    addTearDown(onlineController.dispose);

    await tester.pumpWidget(AntigravityRemoteApp(controller: onlineController));
    await tester.pumpAndSettle();

    await tester.tap(find.text('USB ADB'));
    await tester.pumpAndSettle();
    expect(find.text('Pair with DevPC'), findsOneWidget);
    expect(find.text('Endpoint: 127.0.0.1:8787 (USB ADB)'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });

  testWidgets('TimelineCard renders user, tool, and assistant steps', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: const [
              TimelineCard(
                step: TimelineStep(
                  id: '1',
                  stepIndex: 0,
                  kind: 'user',
                  status: 'DONE',
                  text: 'Build feature X',
                ),
              ),
              TimelineCard(
                step: TimelineStep(
                  id: '2',
                  stepIndex: 1,
                  kind: 'tool',
                  status: 'DONE',
                  name: 'run_command',
                  args: {'CommandLine': 'flutter test'},
                  output: 'All tests passed',
                ),
              ),
              TimelineCard(
                step: TimelineStep(
                  id: '3',
                  stepIndex: 2,
                  kind: 'assistant',
                  status: 'DONE',
                  model: 'Gemini 4',
                  text: 'Done building **feature X**.',
                ),
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.text('Build feature X'), findsOneWidget);
    expect(find.text('run_command'), findsOneWidget);
    expect(find.text('Gemini 4'), findsOneWidget);
  });

  testWidgets('ProjectAllocatorSheet renders drive filters and custom folder allocator', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = RemoteController(discovery: _NoopLanDiscovery());

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProjectAllocatorSheet(
            controller: controller,
            currentProjectId: 'outside-of-project',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Allocate Project Workspace'), findsOneWidget);
    expect(find.text('Global Context'), findsOneWidget);
    expect(find.text('Allocate Custom Folder on PC'), findsOneWidget);

    controller.dispose();
  });

  testWidgets('CommandComposer automatically switches to Active Chat when a conversation is selected', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = RemoteController(discovery: _NoopLanDiscovery());

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommandComposer(controller: controller),
        ),
      ),
    );
    await tester.pump();

    // Initially no conversation selected -> New Chat mode
    expect(find.text('Active Chat'), findsNothing);
    expect(find.textContaining('Start new chat'), findsOneWidget);

    // Selecting a conversation after mount must switch composer to Active Chat (continue) mode
    await controller.selectConversation('11111111-2222-3333-4444-555555555555');
    await tester.pump();

    expect(find.text('Active Chat'), findsOneWidget);
    expect(find.textContaining('Reply in'), findsOneWidget);

    // Tapping the model pill opens Choose model sheet with current models only (no legacy flash/pro/flash_lite)
    await tester.tap(find.text('Gemini 4 Hydrogen'));
    await tester.pumpAndSettle();
    expect(find.text('Choose model'), findsOneWidget);
    expect(find.text('Gemini 4 Hydrogen (XHigh)'), findsOneWidget);
    expect(find.text('Gemini 4 Neon (XHigh)'), findsOneWidget);
    expect(find.text('Gemini Flash (Default)'), findsNothing);
    expect(find.text('Gemini Pro (Balanced)'), findsNothing);
    expect(find.text('Gemini Flash Lite'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('Orchestrator (Neon)'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Orchestrator (Neon)'), findsOneWidget);

    controller.dispose();
  });

  testWidgets('WorkspaceScreen shows all desktop projects, search, and drive filters', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = _TestWorkspaceController(const [
      ProjectWorkspace(
        id: 'uuid-sample-api',
        name: 'SampleApi',
        path: r'D:\Projects\SampleApi',
        exists: true,
        source: 'antigravity',
      ),
      ProjectWorkspace(
        id: 'local-sample-mobile',
        name: 'sample_mobile',
        path: r'D:\Projects\sample_mobile',
        exists: true,
        source: 'antigravity',
      ),
      ProjectWorkspace(
        id: 'local-legacy',
        name: 'LegacyApp',
        path: r'C:\Old\LegacyApp',
        exists: false,
        source: 'antigravity',
      ),
    ]);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: WorkspaceScreen(controller: controller),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Projects (3)'), findsOneWidget);
    expect(find.text('SampleApi'), findsWidgets);
    expect(find.text('sample_mobile'), findsOneWidget);
    expect(find.text('LegacyApp'), findsOneWidget);

    // Filter to On Disk (2)
    await tester.tap(find.text('On Disk (2)'));
    await tester.pumpAndSettle();
    expect(find.text('LegacyApp'), findsNothing);
    expect(find.text('sample_mobile'), findsOneWidget);

    // Restore All (3)
    await tester.tap(find.text('All (3)'));
    await tester.pumpAndSettle();
    expect(find.text('LegacyApp'), findsOneWidget);

    // Filter to D: Drive (2)
    await tester.tap(find.text('D: Drive (2)'));
    await tester.pumpAndSettle();
    expect(find.text('LegacyApp'), findsNothing);
    expect(find.text('sample_mobile'), findsOneWidget);

    // Search narrows down further
    await tester.enterText(
      find.widgetWithText(TextField, 'Search all Antigravity desktop projects...'),
      'mobile',
    );
    await tester.pumpAndSettle();
    expect(find.text('sample_mobile'), findsOneWidget);

    controller.dispose();
  });

  testWidgets('HomeShell Google Material 3 UI renders without overflow in light and dark modes', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = _TestWorkspaceController(
      const [
        ProjectWorkspace(
          id: 'uuid-ag',
          name: 'AntigravityRemote',
          path: r'D:\Projects\AntigravityRemote',
          exists: true,
          source: 'antigravity',
        ),
      ],
      mockHost: HostProfile(
        id: 'host-1',
        name: 'Workstation-PC',
        baseUrl: 'http://127.0.0.1:8787',
        token: 'tok',
        lastConnectedAt: DateTime(2026),
      ),
      mockConvs: const [
        AgentConversation(
          id: 'conv-1',
          title: 'Build Google Material 3 UI',
          summary: 'Updated cards and Gemini-style composer.',
          runState: 'RUN_STATE_IDLE',
          projectId: 'uuid-ag',
          projectName: 'AntigravityRemote',
          starred: true,
        ),
      ],
    );

    for (final theme in [AppTheme.light(), AppTheme.dark()]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: HomeShell(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Workstation-PC'), findsOneWidget);
      expect(find.text('Live'), findsOneWidget);
      expect(find.text('Chats'), findsOneWidget);
      expect(find.text('Projects'), findsOneWidget);

      await tester.tap(find.text('Chats'));
      await tester.pumpAndSettle();
      expect(find.text('Build Google Material 3 UI'), findsOneWidget);

      await tester.tap(find.text('Projects'));
      await tester.pumpAndSettle();
      expect(find.text('Projects (1)'), findsOneWidget);
    }

    controller.dispose();
  });
}
