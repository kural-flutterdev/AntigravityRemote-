import 'package:flutter/material.dart';
import '../services/remote_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/project_allocator_sheet.dart';
import '../widgets/projects_drawer.dart';
import 'conversations_screen.dart';
import 'live_session_screen.dart';
import 'screen_watch_screen.dart';
import 'workspace_screen.dart';

class HomeShell extends StatefulWidget {
  final RemoteController controller;

  const HomeShell({super.key, required this.controller});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;

  String _allocatedProjectName(RemoteController c) {
    final pid = c.selectedProjectId;
    if (pid == 'outside-of-project') return 'Global';
    for (final p in c.projects) {
      if (p.id == pid) return p.name;
    }
    return 'Project';
  }

  Future<void> _openGlobalAllocator(RemoteController c) async {
    final chosen = await ProjectAllocatorSheet.show(
      context,
      controller: c,
      currentProjectId: c.selectedProjectId,
      includeGlobalOption: true,
      title: 'Allocate Default Project',
    );
    if (chosen != null) {
      c.setSelectedProject(chosen);
    }
  }

  Future<void> _confirmDisconnect(RemoteController c, String? hostName) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.desktop_windows_outlined),
        title: const Text('Switch Workstation?'),
        content: Text('Disconnect from ${hostName ?? "current PC"}?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Stay'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Disconnect'),
          ),
        ],
      ),
    );
    if (confirm == true) {
      await c.disconnect();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final cs = context.cs;
    final g = context.google;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      drawer: ProjectsDrawer(
        controller: c,
        onSelectConversation: () => setState(() => _tab = 0),
        onOpenProjectsTab: () => setState(() => _tab = 3),
      ),
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(64),
        child: ListenableBuilder(
          listenable: c,
          builder: (context, _) {
            final host = c.activeHost;
            final runningCount = c.conversations.where((x) => x.isRunning).length;
            final allocatedName = _allocatedProjectName(c);
            final allocatedColor = allocatedName == 'Global'
                ? cs.primary
                : projectAccentColor(allocatedName, brightness: Theme.of(context).brightness);

            Color statusColor;
            String statusText;
            switch (c.phase) {
              case ConnectionPhase.connected:
                statusColor = g.green;
                statusText = c.sidecarConnected ? 'Connected' : 'Local mode';
              case ConnectionPhase.connecting:
              case ConnectionPhase.reconnecting:
                statusColor = g.yellow;
                statusText = 'Reconnecting';
              case ConnectionPhase.disconnected:
                statusColor = g.red;
                statusText = 'Offline';
            }

            final hostInitial = (host?.name.trim().isNotEmpty ?? false)
                ? host!.name.trim()[0].toUpperCase()
                : 'P';

            return AppBar(
        toolbarHeight: 64,
        titleSpacing: 2,
        leading: Builder(
          builder: (ctx) => IconButton(
            icon: const Icon(Icons.menu_rounded),
            tooltip: 'Projects & chat history',
            onPressed: () => Scaffold.of(ctx).openDrawer(),
          ),
        ),
        title: Row(
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 36,
                  height: 36,
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Image.asset('assets/antigravity_logo.png'),
                ),
                Positioned(
                  right: -2,
                  bottom: -2,
                  child: Container(
                    width: 11,
                    height: 11,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: statusColor,
                      border: Border.all(color: cs.surface, width: 2),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    host?.name ?? 'Antigravity',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w500,
                      letterSpacing: -0.2,
                      color: cs.onSurface,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '$statusText${runningCount > 0 ? " • $runningCount active" : ""}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            color: statusColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Material(
              color: cs.surfaceContainerHigh,
              shape: const StadiumBorder(),
              child: InkWell(
                onTap: () => _openGlobalAllocator(c),
                customBorder: const StadiumBorder(),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: allocatedColor,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 64),
                        child: Text(
                          allocatedName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: cs.onSurface,
                          ),
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 16,
                        color: cs.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: Icon(isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
            tooltip: isDark ? 'Switch to light theme' : 'Switch to dark theme',
            onPressed: () => c.toggleDarkMode(isDark),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 10, left: 2),
            child: Tooltip(
              message: 'Switch PC / Disconnect',
              child: InkWell(
                onTap: () => _confirmDisconnect(c, host?.name),
                customBorder: const CircleBorder(),
                child: CircleAvatar(
                  radius: 16,
                  backgroundColor: cs.primaryContainer,
                  foregroundColor: cs.onPrimaryContainer,
                  child: Text(
                    hostInitial,
                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
          },
        ),
      ),
      body: Column(
        children: [
          ListenableBuilder(
            listenable: c,
            builder: (context, _) {
              if (c.bannerNotice == null) return const SizedBox.shrink();
              return MaterialBanner(
                backgroundColor: g.greenContainer,
                leading: Icon(Icons.check_circle_rounded, color: g.green),
                content: Text(
                  c.bannerNotice!,
                  style: TextStyle(color: cs.onSurface),
                ),
                actions: [
                  TextButton(
                    onPressed: c.clearBannerNotice,
                    child: const Text('Dismiss'),
                  ),
                ],
              );
            },
          ),
          Expanded(
            child: IndexedStack(
              index: _tab,
              children: [
                LiveSessionScreen(
                  controller: c,
                  onOpenScreenWatch: () => setState(() => _tab = 2),
                ),
                ConversationsScreen(
                  controller: c,
                  onOpenLiveSession: () => setState(() => _tab = 0),
                ),
                ScreenWatchScreen(
                  controller: c,
                  isVisible: _tab == 2,
                ),
                WorkspaceScreen(controller: c),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          final runningCount = c.conversations.where((x) => x.isRunning).length;
          return NavigationBar(
            selectedIndex: _tab,
            onDestinationSelected: (idx) => setState(() => _tab = idx),
            destinations: [
              const NavigationDestination(
                icon: Icon(Icons.auto_awesome_outlined),
                selectedIcon: Icon(Icons.auto_awesome),
                label: 'Live',
              ),
              NavigationDestination(
                icon: Badge(
                  isLabelVisible: runningCount > 0,
                  label: Text('$runningCount'),
                  child: const Icon(Icons.chat_bubble_outline_rounded),
                ),
                selectedIcon: Badge(
                  isLabelVisible: runningCount > 0,
                  label: Text('$runningCount'),
                  child: const Icon(Icons.chat_bubble_rounded),
                ),
                label: 'Chats',
              ),
              const NavigationDestination(
                icon: Icon(Icons.cast_outlined),
                selectedIcon: Icon(Icons.cast_connected),
                label: 'Screen',
              ),
              const NavigationDestination(
                icon: Icon(Icons.folder_outlined),
                selectedIcon: Icon(Icons.folder_rounded),
                label: 'Projects',
              ),
            ],
          );
        },
      ),
    );
  }
}
