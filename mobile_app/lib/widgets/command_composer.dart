import 'package:flutter/material.dart';
import '../services/remote_controller.dart';
import '../theme/app_theme.dart';
import 'project_allocator_sheet.dart';

class CommandComposer extends StatefulWidget {
  final RemoteController controller;
  final bool forceNewMode;
  final VoidCallback? onCommandSent;

  const CommandComposer({
    super.key,
    required this.controller,
    this.forceNewMode = false,
    this.onCommandSent,
  });

  @override
  State<CommandComposer> createState() => _CommandComposerState();
}

class _CommandComposerState extends State<CommandComposer> {
  final _textController = TextEditingController();
  late String _mode; // 'continue', 'new', 'shell'
  String? _lastTrackedConvId;
  bool _showPresets = false;

  static const _quickChips = [
    ('/plan ', 'Plan', Icons.architecture),
    ('/boost ', 'Boost', Icons.bolt),
    ('/goal ', 'Goal', Icons.flag_outlined),
    ('/swarm ', 'Swarm', Icons.hub_outlined),
    ('Summarize current progress and next steps.', 'Status', Icons.summarize_outlined),
    ('Run the test suite and report any failures.', 'Run Tests', Icons.science_outlined),
  ];

  @override
  void initState() {
    super.initState();
    _lastTrackedConvId = widget.controller.selectedConversationId;
    _mode = widget.forceNewMode || _lastTrackedConvId == null
        ? 'new'
        : 'continue';
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void didUpdateWidget(covariant CommandComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
    }
    _syncModeWithSelectedConversation();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    _syncModeWithSelectedConversation();
  }

  void _syncModeWithSelectedConversation() {
    final currentConvId = widget.controller.selectedConversationId;
    if (currentConvId == _lastTrackedConvId) return;
    _lastTrackedConvId = currentConvId;
    if (widget.forceNewMode) return;

    final nextMode = currentConvId == null ? 'new' : 'continue';
    if (_mode != nextMode) {
      setState(() => _mode = nextMode);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _textController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final text = _textController.text.trim();
    if (text.isEmpty || widget.controller.sendingCommand) return;

    final activeConvId = widget.controller.selectedConversationId;
    final effectiveMode = (_mode == 'continue' && activeConvId == null)
        ? 'new'
        : _mode;

    try {
      final res = await widget.controller.sendCommand(
        prompt: text,
        mode: effectiveMode,
        conversationId: effectiveMode == 'continue' ? activeConvId : null,
      );
      if (!mounted) return;
      _textController.clear();
      setState(() {
        _showPresets = false;
        if (effectiveMode == 'new' && widget.controller.selectedConversationId != null) {
          _mode = 'continue';
          _lastTrackedConvId = widget.controller.selectedConversationId;
        }
      });
      widget.onCommandSent?.call();

      if (effectiveMode == 'shell') {
        final stdout = res['stdout']?.toString() ?? '';
        final stderr = res['stderr']?.toString() ?? '';
        _showShellOutputDialog(text, stdout, stderr);
      } else if (res['result'] is Map && res['result']['queued'] == true) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Agent is busy — queued to execute automatically when idle.'),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      final cs = context.cs;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: cs.errorContainer,
          content: Text('Command failed: $e', style: TextStyle(color: cs.onErrorContainer)),
        ),
      );
    }
  }

  void _showShellOutputDialog(String cmd, String stdout, String stderr) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('\$ $cmd', maxLines: 2, overflow: TextOverflow.ellipsis),
        content: SingleChildScrollView(
          child: SelectableText(
            [
              if (stdout.isNotEmpty) stdout,
              if (stderr.isNotEmpty) '[stderr]\n$stderr',
              if (stdout.isEmpty && stderr.isEmpty) '(no output)',
            ].join('\n'),
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  void _pickModel() {
    final models = widget.controller.models;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final cs = ctx.cs;
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              Text(
                'Choose model',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w500,
                  color: cs.onSurface,
                ),
              ),
              const SizedBox(height: 12),
              for (final m in models)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(18),
                    onTap: () {
                      widget.controller.setSelectedModel(m.id);
                      Navigator.pop(ctx);
                    },
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: m.id == widget.controller.selectedModelId
                            ? cs.secondaryContainer
                            : cs.surfaceContainer,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            m.id == widget.controller.selectedModelId
                                ? Icons.radio_button_checked_rounded
                                : Icons.radio_button_off_rounded,
                            color: m.id == widget.controller.selectedModelId
                                ? cs.primary
                                : cs.onSurfaceVariant,
                            size: 20,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  m.label,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: cs.onSurface,
                                  ),
                                ),
                                Text(
                                  m.id,
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 11,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                            decoration: BoxDecoration(
                              color: cs.surface,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              m.tier.toUpperCase(),
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _pickProject() async {
    final chosen = await ProjectAllocatorSheet.show(
      context,
      controller: widget.controller,
      currentProjectId: widget.controller.selectedProjectId,
      includeGlobalOption: _mode != 'shell',
      title: _mode == 'shell' ? 'Select Shell Directory' : 'Allocate Project Workspace',
    );
    if (chosen != null) {
      widget.controller.setSelectedProject(chosen);
    }
  }

  String _modelShortLabel() {
    final id = widget.controller.selectedModelId;
    for (final m in widget.controller.models) {
      if (m.id == id) return m.label.split('(').first.trim();
    }
    return id;
  }

  String _projectShortLabel() {
    final id = widget.controller.selectedProjectId;
    if (id == 'outside-of-project') return 'Global';
    for (final p in widget.controller.projects) {
      if (p.id == id) return p.name;
    }
    return 'Project';
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final g = context.google;
    final activeConv = widget.controller.selectedConversation;
    final hasActiveConv = widget.controller.selectedConversationId != null;
    final allowShell = widget.controller.allowWorkspaceExec;
    final projectName = _projectShortLabel();
    final projectColor = projectName == 'Global'
        ? cs.primary
        : projectAccentColor(projectName, brightness: Theme.of(context).brightness);

    final activeTitle = activeConv?.title ?? 'current chat';

    // Exact Gemini-style floating rounded pill composer sheet
    return Padding(
      padding: EdgeInsets.fromLTRB(
        10,
        4,
        10,
        8 + MediaQuery.of(context).viewPadding.bottom * 0.25,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_showPresets) ...[
            SizedBox(
              height: 36,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _quickChips.length,
                separatorBuilder: (_, _) => const SizedBox(width: 6),
                itemBuilder: (_, idx) {
                  final (insertText, label, icon) = _quickChips[idx];
                  return ActionChip(
                    avatar: Icon(icon, size: 15, color: cs.primary),
                    label: Text(label, style: const TextStyle(fontSize: 12)),
                    shape: const StadiumBorder(),
                    backgroundColor: cs.surfaceContainer,
                    side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.5)),
                    onPressed: () {
                      if (insertText.startsWith('/')) {
                        _textController.text = '$insertText${_textController.text}';
                        _textController.selection = TextSelection.fromPosition(
                          TextPosition(offset: _textController.text.length),
                        );
                        setState(() => _showPresets = false);
                      } else {
                        _textController.text = insertText;
                        _submit();
                      }
                    },
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
          ],
          Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
            decoration: BoxDecoration(
              color: cs.surfaceContainer,
              borderRadius: BorderRadius.circular(28),
              border: Border.all(
                color: cs.outlineVariant.withValues(alpha: 0.4),
                width: 0.8,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Mode + Model + Workspace chips
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      if (hasActiveConv) ...[
                        _ModePill(
                          label: 'Active Chat',
                          icon: Icons.chat_bubble_outline_rounded,
                          selected: _mode == 'continue',
                          activeBg: g.greenContainer,
                          activeFg: g.green,
                          onTap: () => setState(() => _mode = 'continue'),
                        ),
                        const SizedBox(width: 6),
                      ],
                      _ModePill(
                        label: 'New Chat',
                        icon: Icons.add_circle_outline_rounded,
                        selected: _mode == 'new',
                        activeBg: cs.secondaryContainer,
                        activeFg: cs.onSecondaryContainer,
                        onTap: () => setState(() => _mode = 'new'),
                      ),
                      if (allowShell) ...[
                        const SizedBox(width: 6),
                        _ModePill(
                          label: 'Shell',
                          icon: Icons.terminal_rounded,
                          selected: _mode == 'shell',
                          activeBg: g.yellowContainer,
                          activeFg: g.yellow,
                          onTap: () => setState(() => _mode = 'shell'),
                        ),
                      ],
                      const SizedBox(width: 8),
                      if (_mode != 'shell')
                        _MetaButton(
                          icon: Icons.auto_awesome_rounded,
                          color: cs.primary,
                          label: _modelShortLabel(),
                          onTap: _pickModel,
                        ),
                      if (_mode == 'new' || _mode == 'shell') ...[
                        const SizedBox(width: 6),
                        _MetaButton(
                          icon: Icons.folder_outlined,
                          color: projectColor,
                          label: projectName,
                          onTap: _pickProject,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 6),

                // Input row (Gemini borderless center field + circular send)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    IconButton(
                      onPressed: () => setState(() => _showPresets = !_showPresets),
                      icon: Icon(
                        _showPresets ? Icons.close_rounded : Icons.add_circle_outline_rounded,
                        color: _showPresets ? cs.primary : cs.onSurfaceVariant,
                      ),
                      tooltip: 'Quick slash prompts',
                    ),
                    Expanded(
                      child: TextField(
                        controller: _textController,
                        minLines: 1,
                        maxLines: 4,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _submit(),
                        style: TextStyle(fontSize: 15, color: cs.onSurface),
                        decoration: InputDecoration(
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                          hintText: _mode == 'shell'
                              ? 'Run command in $projectName...'
                              : (_mode == 'new'
                                  ? 'Start new chat in $projectName...'
                                  : 'Reply in "$activeTitle"...'),
                          hintStyle: TextStyle(color: cs.onSurfaceVariant, fontSize: 14.5),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton.filled(
                      onPressed: widget.controller.sendingCommand ? null : _submit,
                      style: IconButton.styleFrom(
                        minimumSize: const Size(42, 42),
                        backgroundColor: cs.primary,
                        foregroundColor: cs.onPrimary,
                      ),
                      icon: widget.controller.sendingCommand
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: cs.onPrimary,
                              ),
                            )
                          : const Icon(Icons.arrow_upward_rounded, size: 20),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ModePill extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final Color activeBg;
  final Color activeFg;
  final VoidCallback onTap;

  const _ModePill({
    required this.label,
    required this.icon,
    required this.selected,
    required this.activeBg,
    required this.activeFg,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return Material(
      color: selected ? activeBg : cs.surfaceContainerHigh,
      shape: const StadiumBorder(),
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13.5, color: selected ? activeFg : cs.onSurfaceVariant),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: selected ? activeFg : cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MetaButton extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final VoidCallback onTap;

  const _MetaButton({
    required this.icon,
    required this.color,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return Material(
      color: cs.surface,
      shape: StadiumBorder(
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5.5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: color),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: cs.onSurface,
                ),
              ),
              const SizedBox(width: 2),
              Icon(Icons.keyboard_arrow_down_rounded, size: 15, color: cs.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}
