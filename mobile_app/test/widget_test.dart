import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:antigravity_remote/main.dart';
import 'package:antigravity_remote/models/remote_models.dart';
import 'package:antigravity_remote/screens/home_shell.dart';
import 'package:antigravity_remote/screens/live_session_screen.dart';
import 'package:antigravity_remote/screens/pairing_screen.dart';
import 'package:antigravity_remote/screens/qr_scanner_screen.dart';
import 'package:antigravity_remote/screens/screen_watch_screen.dart';
import 'package:antigravity_remote/screens/workspace_screen.dart';
import 'package:antigravity_remote/services/bridge_api_client.dart';
import 'package:antigravity_remote/services/lan_discovery_service.dart';
import 'package:antigravity_remote/services/remote_controller.dart';
import 'package:antigravity_remote/theme/app_theme.dart';
import 'package:antigravity_remote/widgets/command_composer.dart';
import 'package:antigravity_remote/widgets/new_task_sheet.dart';
import 'package:antigravity_remote/widgets/project_allocator_sheet.dart';
import 'package:antigravity_remote/widgets/projects_drawer.dart';
import 'package:antigravity_remote/widgets/timeline_card.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

class _TestLiveController extends RemoteController {
  final List<TimelineStep> mockTimeline;
  final ValueNotifier<ScreenFrame?> mockFrameNotifier = ValueNotifier<ScreenFrame?>(null);

  _TestLiveController(this.mockTimeline) : super(discovery: _NoopLanDiscovery());

  @override
  List<TimelineStep> get timeline => mockTimeline;

  @override
  String? get selectedConversationId => 'conv-live';

  @override
  ValueListenable<ScreenFrame?> get screenFrameListenable => mockFrameNotifier;

  @override
  ScreenFrame? get latestScreenFrame => mockFrameNotifier.value;

  @override
  void dispose() {
    mockFrameNotifier.dispose();
    super.dispose();
  }
}

class _TestCommandController extends RemoteController {
  final List<Map<String, dynamic>> sentCommands = [];
  Object? nextError;

  _TestCommandController() : super(discovery: _NoopLanDiscovery());

  @override
  Future<Map<String, dynamic>> sendCommand({
    required String prompt,
    required String mode,
    String? title,
    String? conversationId,
    String? projectId,
    List<PendingAttachment> attachments = const [],
  }) async {
    if (nextError != null) {
      final err = nextError!;
      nextError = null;
      throw err;
    }
    sentCommands.add({
      'prompt': prompt,
      'mode': mode,
      'title': title,
      'conversationId': conversationId,
      'projectId': projectId,
      'attachments': attachments,
    });
    return {
      'mode': mode,
      'conversation': {
        'id': '11111111-2222-3333-4444-555555555555',
        'title': title?.isNotEmpty == true ? title : 'Quick Command',
        'projectId': projectId ?? 'outside-of-project',
        'runState': 'RUN_STATE_IDLE',
      },
    };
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

      await tester.tap(find.text('Screen'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Antigravity Window'), findsOneWidget);

      await tester.tap(find.text('Projects'));
      await tester.pumpAndSettle();
      expect(find.text('Projects (1)'), findsOneWidget);

      await tester.tap(find.text('Live'));
      await tester.pumpAndSettle();
    }

    controller.dispose();
  });

  testWidgets('LiveSessionScreen uses a single SelectionArea with no per-card EditableText widgets', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final steps = List<TimelineStep>.generate(
      12,
      (i) => TimelineStep(
        id: 'step-$i',
        stepIndex: i,
        kind: i % 3 == 0 ? 'user' : (i % 3 == 1 ? 'tool' : 'assistant'),
        status: 'DONE',
        name: 'run_command',
        args: const {'CommandLine': 'echo hi'},
        output: 'line 1\nline 2',
        model: 'Gemini 4',
        text: i % 3 == 0
            ? 'Prompt $i'
            : 'Paragraph one for step $i.\n\n- Bullet A\n- Bullet B\n\n`inline code`',
      ),
    );
    final controller = _TestLiveController(steps);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LiveSessionScreen(
            controller: controller,
            onOpenScreenWatch: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(SelectionArea), findsOneWidget);
    // Only the CommandComposer TextField should create an EditableText — zero inside TimelineCards.
    expect(find.byType(EditableText), findsOneWidget);
    // Initial load jumps straight to the bottom so the latest user prompt is visible.
    expect(find.text('Prompt 9'), findsOneWidget);
  });

  testWidgets('ScreenWatchScreen isolates frame updates and tolerates corrupt frames', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = _TestLiveController(const []);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ScreenWatchScreen(
            controller: controller,
            isVisible: true,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Connecting live Antigravity display stream...'), findsOneWidget);
    final composerStateBefore = tester.state(find.byType(CommandComposer));

    controller.mockFrameNotifier.value = ScreenFrame(
      jpegBytes: Uint8List.fromList([0x00, 0x01, 0x02, 0x03]),
      width: 960,
      height: 540,
      target: 'antigravity',
      windowTitle: 'TestWin',
      fallback: false,
      ts: 123,
    );
    // Pump once to mount the Image widget and start decoding, wait for the codec
    // failure in real async zone, then pump to render errorBuilder.
    await tester.pump();
    for (var i = 0; i < 15 && find.text('Dropped corrupted frame — waiting for next...').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump();
    }

    expect(find.textContaining('TestWin • 960x540'), findsOneWidget);
    expect(find.text('Dropped corrupted frame — waiting for next...'), findsOneWidget);
    expect(tester.state(find.byType(CommandComposer)), same(composerStateBefore));
  });

  test('formatCompactRelativeTime formats relative durations cleanly', () {
    final now = DateTime(2026, 12, 19, 12, 0);
    expect(formatCompactRelativeTime(null, now: now), '');
    expect(formatCompactRelativeTime(now.subtract(const Duration(seconds: 20)), now: now), 'now');
    expect(formatCompactRelativeTime(now.subtract(const Duration(minutes: 7)), now: now), '7m');
    expect(formatCompactRelativeTime(now.subtract(const Duration(hours: 13)), now: now), '13h');
    expect(formatCompactRelativeTime(now.subtract(const Duration(days: 6)), now: now), '6d');
    expect(formatCompactRelativeTime(now.subtract(const Duration(days: 62)), now: now), '2mo');
    expect(formatCompactRelativeTime(now.subtract(const Duration(days: 400)), now: now), '1y');
  });

  testWidgets('HomeShell menu drawer groups chat history per project with Show More and selection', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final now = DateTime.now();
    final muscleConvs = List<AgentConversation>.generate(
      9,
      (i) => AgentConversation(
        id: 'mm-$i',
        title: 'Muscle Chat $i',
        summary: '',
        runState: 'RUN_STATE_IDLE',
        projectId: 'uuid-mm',
        projectName: 'muscle_metric',
        updateTime: now.subtract(Duration(days: i + 1)),
      ),
    );
    final controller = _TestWorkspaceController(
      const [
        ProjectWorkspace(
          id: 'uuid-ag',
          name: 'AntigravityRemote',
          path: r'D:\AntigravityRemote',
          exists: true,
          source: 'antigravity',
        ),
        ProjectWorkspace(
          id: 'uuid-mm',
          name: 'muscle_metric',
          path: r'D:\muscle_metric',
          exists: true,
          source: 'antigravity',
        ),
        ProjectWorkspace(
          id: 'uuid-empty',
          name: 'EmptyRepo',
          path: r'D:\EmptyRepo',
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
      mockConvs: [
        AgentConversation(
          id: 'ag-1',
          title: 'Live Screen Breaking Issues',
          summary: '',
          runState: 'RUN_STATE_RUNNING',
          projectId: 'uuid-ag',
          projectName: 'AntigravityRemote',
          updateTime: now.subtract(const Duration(minutes: 7)),
        ),
        ...muscleConvs,
      ],
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: HomeShell(controller: controller),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Open the menu slide bar via the AppBar menu button
    await tester.tap(find.byTooltip('Projects & chat history'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.byType(ProjectsDrawer), findsOneWidget);
    expect(find.text('AntigravityRemote'), findsWidgets);
    expect(find.text('Live Screen Breaking Issues'), findsOneWidget);
    expect(find.text('muscle_metric'), findsOneWidget);
    expect(find.text('Muscle Chat 0'), findsOneWidget);
    expect(find.text('Muscle Chat 5'), findsOneWidget);
    // Items beyond index 5 are hidden until Show 3 More is tapped
    expect(find.text('Muscle Chat 6'), findsNothing);
    expect(find.text('Show 3 More'), findsOneWidget);

    await tester.tap(find.text('Show 3 More'));
    await tester.pump();
    expect(find.text('Muscle Chat 8'), findsOneWidget);
    expect(find.text('Show Less'), findsOneWidget);

    // Tapping a conversation selects it and closes the drawer
    await tester.tap(find.text('Muscle Chat 8'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(controller.selectedConversationId, 'mm-8');
    expect(find.byType(ProjectsDrawer), findsNothing);
  });

  testWidgets('showNewTaskSheet disposes TextEditingControllers cleanly after pop animation', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = _TestWorkspaceController(const [
      ProjectWorkspace(
        id: 'uuid-ag',
        name: 'AntigravityRemote',
        path: r'D:\AntigravityRemote',
        exists: true,
        source: 'antigravity',
      ),
    ]);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => showNewTaskSheet(
                  ctx,
                  controller: controller,
                  initialProjectId: 'uuid-ag',
                ),
                child: const Text('New Task'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('New Task'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Command / Prompt'), 'Inspect drawer');
    await tester.pump();

    // Dismiss the sheet via Navigator.pop and ensure closing transition frames do not throw
    Navigator.of(tester.element(find.text('Launch new task'))).pop(false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(find.text('Launch new task'), findsNothing);
  });

  testWidgets('CommandComposer quick chips apply slash presets cleanly and dispatch Status / Run Tests', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = _TestCommandController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommandComposer(controller: controller),
        ),
      ),
    );
    await tester.pump();

    // Open quick chips via '+' bottom sheet
    await tester.tap(find.byTooltip('Add image or file'));
    await tester.pumpAndSettle();
    expect(find.text('Add to chat'), findsOneWidget);
    expect(find.text('Image'), findsOneWidget);
    expect(find.text('File'), findsOneWidget);
    expect(find.text('Plan'), findsOneWidget);
    expect(find.text('Boost'), findsOneWidget);
    expect(find.text('Goal'), findsOneWidget);
    expect(find.text('Swarm'), findsOneWidget);
    expect(find.text('Status'), findsOneWidget);
    expect(find.text('Run Tests'), findsOneWidget);

    // Tapping Plan inserts '/plan ', closes sheet, and focuses input
    await tester.tap(find.text('Plan'));
    await tester.pumpAndSettle();
    expect(find.text('/plan '), findsOneWidget);
    expect(find.text('Add to chat'), findsNothing);

    // Tapping Boost replaces '/plan ' rather than stacking '/boost /plan '
    await tester.tap(find.byTooltip('Add image or file'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Boost'));
    await tester.pumpAndSettle();
    expect(find.text('/boost '), findsOneWidget);
    expect(find.text('/boost /plan '), findsNothing);

    // Tapping Status dispatches command immediately and closes sheet
    await tester.tap(find.byTooltip('Add image or file'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Status'));
    await tester.pumpAndSettle();
    expect(controller.sentCommands.length, 1);
    expect(controller.sentCommands.first['prompt'], 'Summarize current progress and next steps.');

    // Tapping Run Tests dispatches command immediately
    await tester.tap(find.byTooltip('Add image or file'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Run Tests'));
    await tester.pumpAndSettle();
    expect(controller.sentCommands.length, 2);
    expect(controller.sentCommands.last['prompt'], 'Run the test suite and report any failures.');
  });

  testWidgets('CommandComposer + icon adds image and file from phone, previews, and dispatches attachments', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = _TestCommandController();
    addTearDown(controller.dispose);

    // 1x1 transparent PNG
    final validPng = Uint8List.fromList([
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
      0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
      0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
      0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
      0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
      0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
      0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
      0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
      0x42, 0x60, 0x82,
    ]);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommandComposer(
            controller: controller,
            onPickImages: () async => [
              PendingAttachment(
                name: 'mockup.png',
                bytes: validPng,
                mimeType: 'image/png',
                isImage: true,
              ),
            ],
            onPickFiles: () async => [
              PendingAttachment(
                name: 'crash_log.txt',
                bytes: Uint8List.fromList(utf8.encode('stack trace')),
                mimeType: 'text/plain',
                isImage: false,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    // Tap '+' and pick Image
    await tester.tap(find.byTooltip('Add image or file'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Image'));
    await tester.pumpAndSettle();

    // Tap '+' and pick File
    await tester.tap(find.byTooltip('Add image or file'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('File'));
    await tester.pumpAndSettle();

    expect(find.text('crash_log.txt'), findsOneWidget);
    expect(find.textContaining('Ask about attached'), findsOneWidget);

    // Send with attachments and no text
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pumpAndSettle();

    expect(controller.sentCommands.length, 1);
    final sentAttachments = controller.sentCommands.first['attachments'] as List<PendingAttachment>;
    expect(sentAttachments.length, 2);
    expect(sentAttachments[0].name, 'mockup.png');
    expect(sentAttachments[0].isImage, isTrue);
    expect(sentAttachments[1].name, 'crash_log.txt');
    expect(sentAttachments[1].isImage, isFalse);
    // Previews cleared after send
    expect(find.text('crash_log.txt'), findsNothing);
  });

  test('BridgeApiClient.uploadFile sends binary body with Bearer token and filename', () async {
    late http.Request captured;
    final mockClient = MockClient((req) async {
      captured = req;
      return http.Response(
        jsonEncode({
          'ok': true,
          'file': {
            'id': '123-photo.jpg',
            'savedName': '123-photo.jpg',
            'name': 'photo.jpg',
            'path': r'D:\uploads\123-photo.jpg',
            'size': 3,
            'mimeType': 'image/jpeg',
            'isImage': true,
            'url': '/api/uploads/123-photo.jpg',
          },
        }),
        200,
      );
    });
    final api = BridgeApiClient(client: mockClient);
    final res = await api.uploadFile(
      'http://127.0.0.1:8787',
      'tok-abc',
      filename: 'my photo.jpg',
      bytes: Uint8List.fromList([1, 2, 3]),
      mimeType: 'image/jpeg',
    );
    expect(captured.url.path, '/api/uploads');
    expect(captured.url.queryParameters['name'], 'my photo.jpg');
    expect(captured.headers['Authorization'], 'Bearer tok-abc');
    expect(captured.headers['Content-Type'], 'image/jpeg');
    expect(captured.bodyBytes, [1, 2, 3]);
    expect(res['ok'], isTrue);
  });

  test('RemoteController.uploadAttachments reports clear restart hint when bridge returns 404', () async {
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
        return http.Response(jsonEncode({'models': [], 'projects': [], 'conversations': []}), 200);
      }
      if (req.url.path == '/api/uploads') {
        return http.Response(jsonEncode({'error': 'Not found'}), 404);
      }
      return http.Response('{}', 404);
    });
    final controller = RemoteController(
      api: BridgeApiClient(client: client),
      discovery: _NoopLanDiscovery(),
    );
    addTearDown(controller.dispose);

    await controller.pairWithHost(baseUrl: 'http://127.0.0.1:59999', pin: '123456');
    await expectLater(
      controller.uploadAttachments([
        PendingAttachment(
          name: 'test.png',
          bytes: Uint8List.fromList([1, 2, 3]),
          mimeType: 'image/png',
          isImage: true,
        ),
      ]),
      throwsA(
        isA<BridgeApiException>().having(
          (e) => e.message,
          'message',
          contains('PC Bridge needs a restart'),
        ),
      ),
    );
  });

  testWidgets('TimelineCard renders user bubble attachments cleanly without raw host path', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TimelineCard(
            step: TimelineStep(
              id: 'u-att',
              stepIndex: 0,
              kind: 'user',
              status: 'DONE',
              text: 'Inspect this screenshot\n\n[Attached from phone]\n'
                  '- screen.png (image/png, 42.0 KB): D:\\AntigravityRemote\\bridge\\data\\uploads\\123-screen.png\n'
                  'Use read_file on the attached file path(s) above to inspect them.',
            ),
          ),
        ),
      ),
    );
    expect(find.text('Inspect this screenshot'), findsOneWidget);
    expect(find.text('screen.png • image/png, 42.0 KB'), findsOneWidget);
    expect(find.textContaining('D:\\AntigravityRemote'), findsNothing);
  });

  testWidgets('showNewTaskSheet launches Global task and displays inline errors inside sheet', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = _TestCommandController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => showNewTaskSheet(
                  ctx,
                  controller: controller,
                  initialProjectId: 'outside-of-project',
                ),
                child: const Text('Open Global Task'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Global Task'));
    await tester.pumpAndSettle();

    expect(find.text('Global'), findsOneWidget);
    expect(find.text('Gemini 4 Hydrogen (XHigh)'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Session title (optional)'), 'token');
    await tester.enterText(find.widgetWithText(TextField, 'Command / Prompt'), 'Check token usage');
    await tester.pump();

    // Verify failure shows inline inside the sheet
    controller.nextError = BridgeApiException('Device session expired or revoked (401). Please re-pair with your PC.', 401);
    await tester.ensureVisible(find.text('Launch in Antigravity'));
    await tester.tap(find.text('Launch in Antigravity'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Device session expired or revoked (401)'), findsOneWidget);
    expect(find.text('Launch new task'), findsOneWidget);

    // Retry succeeds and dispatches with projectId = outside-of-project
    await tester.ensureVisible(find.text('Launch in Antigravity'));
    await tester.tap(find.text('Launch in Antigravity'));
    await tester.pumpAndSettle();
    expect(find.text('Launch new task'), findsNothing);
    expect(controller.sentCommands.length, 1);
    expect(controller.sentCommands.first['mode'], 'new');
    expect(controller.sentCommands.first['projectId'], 'outside-of-project');
    expect(controller.sentCommands.first['title'], 'token');
    expect(controller.sentCommands.first['prompt'], 'Check token usage');
  });

  testWidgets('ScreenWatchScreen Secondary Monitor toggles landscape fullscreen, HUD controls, and restores orientation on exit', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final platformCalls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      platformCalls.add(call);
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    final valid1x1Png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
    );
    final controller = _TestLiveController(const []);
    addTearDown(controller.dispose);
    controller.mockFrameNotifier.value = ScreenFrame(
      jpegBytes: valid1x1Png,
      width: 1280,
      height: 720,
      target: 'antigravity',
      windowTitle: 'Antigravity IDE',
      fallback: false,
      ts: 456,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ScreenWatchScreen(
            controller: controller,
            isVisible: true,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const Key('secondary_monitor_chip')), findsOneWidget);
    expect(find.byKey(const Key('secondary_monitor_button')), findsOneWidget);

    // Enter Secondary Monitor mode from the viewport fullscreen button
    await tester.tap(find.byKey(const Key('secondary_monitor_button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.byType(SecondaryMonitorScreen), findsOneWidget);
    expect(
      platformCalls.any(
        (c) =>
            c.method == 'SystemChrome.setEnabledSystemUIMode' &&
            c.arguments == 'SystemUiMode.immersiveSticky',
      ),
      isTrue,
    );
    expect(
      platformCalls.any(
        (c) =>
            c.method == 'SystemChrome.setPreferredOrientations' &&
            listEquals(
              (c.arguments as List).cast<String>(),
              const ['DeviceOrientation.landscapeLeft', 'DeviceOrientation.landscapeRight'],
            ),
      ),
      isTrue,
    );

    // Toggle Fit -> Fill inside Secondary Monitor HUD
    expect(find.text('Fit'), findsOneWidget);
    await tester.tap(find.byKey(const Key('monitor_fit_toggle_button')));
    await tester.pump();
    expect(find.text('Fill'), findsOneWidget);
    final monitorImage = tester.widget<Image>(
      find.descendant(
        of: find.byType(SecondaryMonitorScreen),
        matching: find.byType(Image),
      ),
    );
    expect(monitorImage.fit, BoxFit.cover);

    // Switch target to Desktop and verify Sharp Monitor preset works
    await tester.tap(find.text('Desktop'));
    await tester.pump();
    expect(controller.screenTarget, 'desktop');

    await tester.tap(find.text('4 fps • 960w'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sharp Monitor (6 FPS • 1600w)'));
    await tester.pumpAndSettle();
    expect(controller.screenFps, 6);
    expect(controller.screenWidth, 1600);

    // Pause from inside Secondary Monitor and confirm sync on exit
    await tester.tap(find.text('Pause'));
    await tester.pump();
    expect(find.text('Resume'), findsOneWidget);

    // Auto-hide HUD after 4 seconds, then tap viewport to reveal it again
    await tester.pump(const Duration(seconds: 5));
    var hudOpacity = tester.widget<AnimatedOpacity>(
      find.descendant(
        of: find.byType(SecondaryMonitorScreen),
        matching: find.byType(AnimatedOpacity),
      ),
    );
    expect(hudOpacity.opacity, 0.0);

    await tester.tapAt(const Offset(200, 200));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 220));
    hudOpacity = tester.widget<AnimatedOpacity>(
      find.descendant(
        of: find.byType(SecondaryMonitorScreen),
        matching: find.byType(AnimatedOpacity),
      ),
    );
    expect(hudOpacity.opacity, 1.0);

    // Exit Secondary Monitor and verify orientation + system UI restoration
    platformCalls.clear();
    await tester.tap(find.byKey(const Key('exit_secondary_monitor_button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.byType(SecondaryMonitorScreen), findsNothing);
    expect(
      platformCalls.any(
        (c) =>
            c.method == 'SystemChrome.setPreferredOrientations' &&
            (c.arguments as List).isEmpty,
      ),
      isTrue,
    );
    expect(
      platformCalls.any(
        (c) =>
            c.method == 'SystemChrome.setEnabledSystemUIMode' &&
            c.arguments == 'SystemUiMode.edgeToEdge',
      ),
      isTrue,
    );
    // Pause state stayed synced back in ScreenWatchScreen
    expect(find.byTooltip('Resume live stream'), findsOneWidget);
  });

  testWidgets('ScreenWatchScreen Secondary Monitor chip opens monitor and supports Quick Prompt sheet', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = _TestLiveController(const []);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ScreenWatchScreen(
            controller: controller,
            isVisible: true,
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.ensureVisible(find.byKey(const Key('secondary_monitor_chip')));
    await tester.tap(find.byKey(const Key('secondary_monitor_chip')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.byType(SecondaryMonitorScreen), findsOneWidget);

    await tester.tap(find.byKey(const Key('monitor_quick_prompt_button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(CommandComposer),
      ),
      findsOneWidget,
    );
  });

  testWidgets('App disconnects immediately and returns to PairingScreen when PC revokes device over WebSocket', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prevOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = prevOverrides);
    await tester.runAsync(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async => server.close(force: true));

      Completer<WebSocket> socketReady = Completer<WebSocket>();
      var revoked = false;
      server.listen((req) async {
        if (req.uri.path == '/ws' && WebSocketTransformer.isUpgradeRequest(req)) {
          if (revoked) {
            req.response.statusCode = 401;
            await req.response.close();
            return;
          }
          final ws = await WebSocketTransformer.upgrade(req);
          if (!socketReady.isCompleted) {
            socketReady.complete(ws);
          }
          ws.add(jsonEncode({
            'type': 'welcome',
            'antigravity': {'connected': true},
            'settings': {'allowScreenWatch': true, 'allowWorkspaceExec': false},
          }));
          return;
        }
        req.response.headers.contentType = ContentType.json;
        if (req.uri.path == '/api/pair') {
          req.response.write(jsonEncode({
            'token': 'tok-live-1',
            'device': {'id': 'dev-live-1', 'name': 'kaccie', 'platform': 'android'},
            'host': {'deviceName': 'TestPC', 'port': server.port},
          }));
        } else if (req.uri.path == '/api/bootstrap') {
          if (revoked) {
            req.response.statusCode = 401;
            req.response.write(jsonEncode({'error': 'Unauthorized'}));
          } else {
            req.response.write(jsonEncode({
              'antigravity': {'connected': true},
              'settings': {'allowScreenWatch': true, 'allowWorkspaceExec': false},
              'models': [],
              'projects': [],
              'conversations': [],
            }));
          }
        } else if (req.uri.path == '/api/telemetry') {
          req.response.write(jsonEncode({'telemetry': {}}));
        } else if (req.uri.path == '/api/projects') {
          req.response.write(jsonEncode({'projects': []}));
        } else {
          req.response.statusCode = 404;
          req.response.write('{}');
        }
        await req.response.close();
      });

      final controller = RemoteController(discovery: _NoopLanDiscovery());
      addTearDown(controller.dispose);

      await tester.pumpWidget(AntigravityRemoteApp(controller: controller));
      await tester.pump();
      expect(find.byType(PairingScreen), findsOneWidget);

      await controller.pairWithHost(
        baseUrl: 'http://127.0.0.1:${server.port}',
        pin: '123456',
        deviceName: 'kaccie',
      );
      final activeSocket = await socketReady.future.timeout(const Duration(seconds: 3));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byType(HomeShell), findsOneWidget);
      expect(controller.hasActiveSession, isTrue);
      expect(controller.savedHosts.length, 1);

      // Push a child route on top of HomeShell to ensure revocation pops all pushed routes too
      final homeContext = tester.element(find.byType(HomeShell));
      Navigator.of(homeContext).push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Nested Detail Route')),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Nested Detail Route'), findsOneWidget);

      // Simulate PC revoking device: send device_revoked and close with 4001
      revoked = true;
      activeSocket.add(jsonEncode({
        'type': 'device_revoked',
        'deviceId': 'dev-live-1',
        'reason': 'Device access was revoked on your PC.',
      }));
      await activeSocket.close(4001, 'Device revoked');

      await Future<void>.delayed(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();

      expect(controller.hasActiveSession, isFalse);
      expect(controller.phase, ConnectionPhase.disconnected);
      expect(controller.savedHosts, isEmpty);
      expect(find.byType(HomeShell), findsNothing);
      expect(find.text('Nested Detail Route'), findsNothing);
      expect(find.byType(PairingScreen), findsOneWidget);
      expect(find.text('Device access was revoked on your PC.'), findsOneWidget);
    });
  });

  testWidgets('App disconnects immediately on WebSocket close 4001 without JSON frame and on HTTP 401', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prevOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = prevOverrides);
    await tester.runAsync(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async => server.close(force: true));

      Completer<WebSocket> socketReady = Completer<WebSocket>();
      var return401 = false;
      server.listen((req) async {
        if (req.uri.path == '/ws' && WebSocketTransformer.isUpgradeRequest(req)) {
          final ws = await WebSocketTransformer.upgrade(req);
          if (!socketReady.isCompleted) {
            socketReady.complete(ws);
          }
          return;
        }
        req.response.headers.contentType = ContentType.json;
        if (req.uri.path == '/api/pair') {
          req.response.write(jsonEncode({
            'token': 'tok-2',
            'device': {'id': 'dev-2', 'name': 'kaccie', 'platform': 'android'},
            'host': {'deviceName': 'TestPC', 'port': server.port},
          }));
        } else if (req.uri.path == '/api/bootstrap') {
          if (return401) {
            req.response.statusCode = 401;
            req.response.write(jsonEncode({'error': 'Unauthorized'}));
          } else {
            req.response.write(jsonEncode({
              'antigravity': {'connected': true},
              'settings': {'allowScreenWatch': true},
              'models': [],
              'projects': [],
              'conversations': [],
            }));
          }
        } else if (req.uri.path == '/api/telemetry') {
          req.response.write(jsonEncode({'telemetry': {}}));
        } else if (req.uri.path == '/api/projects') {
          req.response.write(jsonEncode({'projects': []}));
        } else if (req.uri.path == '/api/conversations') {
          req.response.statusCode = 401;
          req.response.write(jsonEncode({'error': 'Unauthorized'}));
        } else {
          req.response.statusCode = 404;
          req.response.write('{}');
        }
        await req.response.close();
      });

      final controller = RemoteController(discovery: _NoopLanDiscovery());
      addTearDown(controller.dispose);

      await tester.pumpWidget(AntigravityRemoteApp(controller: controller));
      await tester.pump();

      // Case A: close code 4001 alone
      await controller.pairWithHost(
        baseUrl: 'http://127.0.0.1:${server.port}',
        pin: '123456',
      );
      final activeSocket = await socketReady.future.timeout(const Duration(seconds: 3));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(HomeShell), findsOneWidget);

      await activeSocket.close(4001, 'Device revoked');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await tester.pump();
      expect(controller.hasActiveSession, isFalse);
      expect(controller.phase, ConnectionPhase.disconnected);
      expect(find.byType(PairingScreen), findsOneWidget);

      // Case B: HTTP 401 on authenticated API call (e.g. refreshConversations)
      socketReady = Completer<WebSocket>();
      await controller.pairWithHost(
        baseUrl: 'http://127.0.0.1:${server.port}',
        pin: '123456',
      );
      await socketReady.future.timeout(const Duration(seconds: 3));
      await tester.pump();
      expect(find.byType(HomeShell), findsOneWidget);

      await controller.refreshConversations();
      await tester.pump();
      expect(controller.hasActiveSession, isFalse);
      expect(controller.phase, ConnectionPhase.disconnected);
      expect(controller.savedHosts, isEmpty);
      expect(find.byType(PairingScreen), findsOneWidget);

      // Case C: HTTP 401 on connectToSavedHost (revoked while offline)
      return401 = true;
      await controller.connectToSavedHost(
        HostProfile(
          id: 'dev-stale',
          name: 'TestPC',
          baseUrl: 'http://127.0.0.1:${server.port}',
          token: 'stale-token',
          lastConnectedAt: DateTime.now(),
        ),
      );
      await tester.pump();
      expect(controller.hasActiveSession, isFalse);
      expect(controller.phase, ConnectionPhase.disconnected);
      expect(find.byType(PairingScreen), findsOneWidget);
      expect(find.textContaining('revoked'), findsOneWidget);
    });
  });
}
