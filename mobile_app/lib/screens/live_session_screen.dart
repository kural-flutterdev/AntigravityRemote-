import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import '../models/remote_models.dart';
import '../services/remote_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/command_composer.dart';
import '../widgets/timeline_card.dart';

class LiveSessionScreen extends StatefulWidget {
  final RemoteController controller;
  final VoidCallback onOpenScreenWatch;

  const LiveSessionScreen({
    super.key,
    required this.controller,
    required this.onOpenScreenWatch,
  });

  @override
  State<LiveSessionScreen> createState() => _LiveSessionScreenState();
}

class _LiveSessionScreenState extends State<LiveSessionScreen> {
  final _scrollCtrl = ScrollController();
  int _subTab = 0; // 0 = Feed, 1 = Artifacts
  int _lastStepCount = 0;
  String? _lastConvId;
  bool _autoStick = true;

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(() {
      if (!_scrollCtrl.hasClients) return;
      final max = _scrollCtrl.position.maxScrollExtent;
      _autoStick = (max - _scrollCtrl.offset) < 120;
    });
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _scrollToBottom({bool instant = false}) {
    if (!mounted || !_scrollCtrl.hasClients) return;
    final max = _scrollCtrl.position.maxScrollExtent;
    if (instant) {
      _scrollCtrl.jumpTo(max);
      return;
    }
    _scrollCtrl.animateTo(
      max,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  String _projectNameFor(String? projectId, [String? preResolved]) {
    if (preResolved != null && preResolved.isNotEmpty) return preResolved;
    if (projectId == null || projectId.isEmpty || projectId == 'outside-of-project') {
      return 'Global';
    }
    for (final p in widget.controller.projects) {
      if (p.id == projectId) return p.name;
    }
    if (RegExp(r'^[0-9a-f-]{20,}$', caseSensitive: false).hasMatch(projectId)) {
      return 'Workspace';
    }
    return projectId;
  }

  Future<void> _openArtifact(ArtifactItem item) async {
    final convId = widget.controller.selectedConversationId;
    if (convId == null) return;
    if (item.isImage) {
      final bytes = await widget.controller.fetchArtifactBytes(convId, item.relPath);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => Dialog(
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppBar(
                title: Text(item.name, style: const TextStyle(fontSize: 15)),
                automaticallyImplyLeading: false,
                actions: [
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              InteractiveViewer(
                child: Image.memory(Uint8List.fromList(bytes), fit: BoxFit.contain),
              ),
            ],
          ),
        ),
      );
      return;
    }

    final text = await widget.controller.fetchArtifactText(convId, item.relPath);
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text(item.name)),
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: SelectionArea(
              child: item.name.endsWith('.md')
                  ? MarkdownBody(data: text, selectable: false)
                  : Text(
                      text,
                      style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
                    ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return Column(
      children: [
        Expanded(
          child: ListenableBuilder(
            listenable: c,
            builder: (context, _) {
              final cs = context.cs;
              final g = context.google;
              final conv = c.selectedConversation;
              final steps = c.timeline;
              final isRunning = c.selectedRunState == 'RUN_STATE_RUNNING' || (conv?.isRunning ?? false);
              final convProjectName = _projectNameFor(conv?.projectId, conv?.projectName);
              final projColor = convProjectName == 'Global'
                  ? cs.primary
                  : projectAccentColor(convProjectName, brightness: Theme.of(context).brightness);

              final convChanged = c.selectedConversationId != _lastConvId;
              if (convChanged) {
                _lastConvId = c.selectedConversationId;
                _lastStepCount = 0;
                _autoStick = true;
              }
              if (steps.length != _lastStepCount) {
                final isInitialLoad = _lastStepCount == 0 && steps.isNotEmpty;
                _lastStepCount = steps.length;
                if (_autoStick && _subTab == 0) {
                  WidgetsBinding.instance.addPostFrameCallback(
                    (_) => _scrollToBottom(instant: isInitialLoad),
                  );
                }
              }

              return Column(
                children: [
        // Clean Google tonal session bar (2 compact rows so 360px screens never overflow)
        Container(
          margin: const EdgeInsets.fromLTRB(12, 4, 12, 6),
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
          decoration: BoxDecoration(
            color: cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isRunning ? g.green : cs.outlineVariant,
                    ),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      conv?.title ?? 'New command session',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                        color: cs.onSurface,
                      ),
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: Icon(Icons.cast_connected_rounded, size: 20, color: cs.primary),
                    tooltip: 'Watch live PC screen',
                    onPressed: widget.onOpenScreenWatch,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Flexible(
                    flex: 0,
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 110),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: projColor.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        convProjectName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: projColor,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      isRunning
                          ? 'Executing live...'
                          : (c.latestUsage != null
                              ? '${c.latestUsage!.inputTokens + c.latestUsage!.outputTokens} tokens'
                              : 'Ready'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: isRunning ? g.green : cs.onSurfaceVariant,
                        fontWeight: isRunning ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _HeaderTabPill(
                          label: 'Feed',
                          selected: _subTab == 0,
                          onTap: () => setState(() => _subTab = 0),
                        ),
                        _HeaderTabPill(
                          label: 'Files (${c.artifacts.length})',
                          selected: _subTab == 1,
                          onTap: () => setState(() => _subTab = 1),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),

        if (c.queuedMessages.isNotEmpty)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 6),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: g.yellowContainer,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Icon(Icons.schedule_rounded, size: 15, color: g.yellow),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Queued (${c.queuedMessages.length}): "${c.queuedMessages.first['text']}"',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: cs.onSurface, fontWeight: FontWeight.w500),
                  ),
                ),
              ],
            ),
          ),

        // Main stream or artifacts list
        Expanded(
          child: _subTab == 0
              ? (steps.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(28),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 64,
                              height: 64,
                              decoration: BoxDecoration(
                                color: cs.primaryContainer,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                Icons.auto_awesome_rounded,
                                size: 30,
                                color: cs.onPrimaryContainer,
                              ),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              c.selectedConversationId == null
                                  ? 'Hello from Antigravity'
                                  : 'Waiting for transcript steps',
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w500,
                                color: cs.onSurface,
                                letterSpacing: -0.2,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              c.selectedConversationId == null
                                  ? 'Type any command below to launch a new Antigravity task.'
                                  : 'Live agent updates will appear here automatically.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13.5,
                                color: cs.onSurfaceVariant,
                                height: 1.4,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  : Stack(
                      children: [
                        SelectionArea(
                          child: ListView.separated(
                            controller: _scrollCtrl,
                            padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
                            itemCount: steps.length,
                            separatorBuilder: (_, _) => const SizedBox(height: 10),
                            itemBuilder: (_, idx) => RepaintBoundary(
                              child: TimelineCard(
                                key: ValueKey(steps[idx].id),
                                step: steps[idx],
                              ),
                            ),
                          ),
                        ),
                        if (isRunning)
                          Positioned(
                            right: 14,
                            bottom: 10,
                            child: FloatingActionButton.small(
                              heroTag: 'scroll_bottom',
                              backgroundColor: cs.primaryContainer,
                              foregroundColor: cs.onPrimaryContainer,
                              elevation: 2,
                              onPressed: _scrollToBottom,
                              child: const Icon(Icons.arrow_downward_rounded),
                            ),
                          ),
                      ],
                    ))
              : (c.artifacts.isEmpty
                  ? Center(
                      child: Text(
                        'No artifacts created in this conversation yet.',
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.all(12),
                      itemCount: c.artifacts.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (_, idx) {
                        final a = c.artifacts[idx];
                        return Card(
                          child: ListTile(
                            leading: CircleAvatar(
                              backgroundColor: cs.primaryContainer,
                              child: Icon(
                                a.isImage ? Icons.image_outlined : Icons.description_outlined,
                                color: cs.onPrimaryContainer,
                                size: 20,
                              ),
                            ),
                            title: Text(a.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                            subtitle: Text(
                              '${a.relPath} • ${(a.size / 1024).toStringAsFixed(1)} KB',
                              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                            ),
                            trailing: Icon(Icons.chevron_right_rounded, color: cs.onSurfaceVariant),
                            onTap: () => _openArtifact(a),
                          ),
                        );
                      },
                    )),
        ),
                ],
              );
            },
          ),
        ),

        // Gemini-style floating composer
        CommandComposer(
          controller: c,
          onCommandSent: () {
            setState(() => _subTab = 0);
            _autoStick = true;
          },
        ),
      ],
    );
  }
}

class _HeaderTabPill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _HeaderTabPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? cs.secondaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: selected ? cs.onSecondaryContainer : cs.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
