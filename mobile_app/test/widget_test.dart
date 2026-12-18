import 'dart:convert';
import 'dart:typed_data';

import 'package:antigravity_remote/main.dart';
import 'package:antigravity_remote/models/remote_models.dart';
import 'package:antigravity_remote/screens/home_shell.dart';
import 'package:antigravity_remote/screens/workspace_screen.dart';
import 'package:antigravity_remote/services/bridge_api_client.dart';
import 'package:antigravity_remote/services/lan_discovery_service.dart';
import 'package:antigravity_remote/services/remote_controller.dart';
import 'package:antigravity_remote/theme/app_theme.dart';
import 'package:antigravity_remote/widgets/command_composer.dart';
import 'package:antigravity_remote/widgets/project_allocator_sheet.dart';
import 'package:antigravity_remote/widgets/timeline_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
  test('QrPairingPayload.tryParse parses valid payload and rejects unrelated QR', () {
    final valid = jsonEncode({
      'service': 'antigravity-remote',
      'name': 'Workstation',
      'hosts': ['192.168.1.25'],
      'port': 8787,
      'pin': '654321',
      'pairingSecret': 'sec123',
    });
    final parsed = QrPairingPayload.tryParse(valid);
    expect(parsed, isNotNull);
    expect(parsed!.name, 'Workstation');
    expect(parsed.hosts, ['192.168.1.25']);
    expect(parsed.port, 8787);
    expect(parsed.pin, '654321');
    expect(QrPairingPayload.tryParse('https://example.com'), isNull);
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

  testWidgets('PairingScreen renders QR, USB ADB, and manual host controls', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = RemoteController(discovery: _NoopLanDiscovery());

    await tester.pumpWidget(AntigravityRemoteApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.text('Antigravity Remote'), findsOneWidget);
    expect(find.text('Scan Host QR'), findsOneWidget);
    expect(find.text('USB ADB'), findsOneWidget);
    expect(find.text('Pair & Connect'), findsOneWidget);

    controller.dispose();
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
