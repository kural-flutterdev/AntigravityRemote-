import 'package:flutter/material.dart';
import '../models/remote_models.dart';
import '../services/remote_controller.dart';
import '../theme/app_theme.dart';
import 'project_allocator_sheet.dart';

/// Resolves a human-readable workspace label from [projectId] or [preResolved].
String resolveProjectName(
  RemoteController controller,
  String projectId, [
  String? preResolved,
]) {
  if (preResolved != null && preResolved.isNotEmpty) return preResolved;
  if (projectId.isEmpty || projectId == 'outside-of-project') return 'Global';
  for (final p in controller.projects) {
    if (p.id == projectId) return p.name;
  }
  if (RegExp(r'^[0-9a-f-]{20,}$', caseSensitive: false).hasMatch(projectId)) {
    return 'Workspace';
  }
  return projectId;
}

/// Shows the bottom sheet for starting a new Antigravity conversation in a project.
Future<bool> showNewTaskSheet(
  BuildContext context, {
  required RemoteController controller,
  String? initialProjectId,
  VoidCallback? onLaunched,
}) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => _NewTaskSheetBody(
      controller: controller,
      initialProjectId: initialProjectId ?? controller.selectedProjectId,
      onLaunched: onLaunched,
    ),
  );
  return result == true;
}

class _NewTaskSheetBody extends StatefulWidget {
  final RemoteController controller;
  final String initialProjectId;
  final VoidCallback? onLaunched;

  const _NewTaskSheetBody({
    required this.controller,
    required this.initialProjectId,
    this.onLaunched,
  });

  @override
  State<_NewTaskSheetBody> createState() => _NewTaskSheetBodyState();
}

class _NewTaskSheetBodyState extends State<_NewTaskSheetBody> {
  final _titleCtrl = TextEditingController();
  final _promptCtrl = TextEditingController();
  late String _selectedModel;
  late String _selectedProject;
  bool _launching = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _selectedModel = widget.controller.selectedModelId;
    _selectedProject = widget.initialProjectId;
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _promptCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final prompt = _promptCtrl.text.trim();
    if (prompt.isEmpty) {
      setState(() => _errorText = 'Please enter a command or prompt first.');
      return;
    }
    if (_launching) return;
    setState(() {
      _launching = true;
      _errorText = null;
    });
    widget.controller.setSelectedModel(_selectedModel);
    widget.controller.setSelectedProject(_selectedProject);
    try {
      await widget.controller.sendCommand(
        prompt: prompt,
        mode: 'new',
        title: _titleCtrl.text.trim(),
        projectId: _selectedProject,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
      widget.onLaunched?.call();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _launching = false;
        _errorText = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final projName = resolveProjectName(widget.controller, _selectedProject);
    final projAccent = projName == 'Global'
        ? cs.primary
        : projectAccentColor(projName, brightness: Theme.of(context).brightness);

    return Padding(
      padding: EdgeInsets.fromLTRB(
        18,
        0,
        18,
        18 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Launch new task',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w500,
                color: cs.onSurface,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Allocated workspace',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: () async {
                final chosen = await ProjectAllocatorSheet.show(
                  context,
                  controller: widget.controller,
                  currentProjectId: _selectedProject,
                );
                if (chosen != null && mounted) {
                  setState(() => _selectedProject = chosen);
                }
              },
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: cs.surfaceContainer,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: projAccent.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        projectMonogram(projName),
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                          color: projAccent,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            projName,
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 14.5,
                            ),
                          ),
                          Text(
                            _selectedProject == 'outside-of-project'
                                ? 'No specific workspace pinned'
                                : (widget.controller.projects
                                        .where((p) => p.id == _selectedProject)
                                        .firstOrNull
                                        ?.path ??
                                    _selectedProject),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11.5,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.swap_horiz_rounded, color: cs.primary),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Model',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            SizedBox(
              height: 38,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: widget.controller.models.length,
                separatorBuilder: (_, _) => const SizedBox(width: 6),
                itemBuilder: (_, idx) {
                  final m = widget.controller.models[idx];
                  final sel = m.id == _selectedModel;
                  return FilterChip(
                    label: Text(
                      m.label,
                      style: const TextStyle(fontSize: 12),
                    ),
                    selected: sel,
                    showCheckmark: true,
                    onSelected: (_) => setState(() => _selectedModel = m.id),
                  );
                },
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _titleCtrl,
              decoration: const InputDecoration(
                labelText: 'Session title (optional)',
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _promptCtrl,
              minLines: 3,
              maxLines: 6,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Command / Prompt',
                hintText: 'Tell Antigravity what to build, inspect, or fix...',
              ),
            ),
            if (_errorText != null) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: cs.errorContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _errorText!,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: cs.onErrorContainer,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _launching ? null : _submit,
                icon: _launching
                    ? const SizedBox(
                        width: 17,
                        height: 17,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.auto_awesome_rounded, size: 18),
                label: Text(_launching ? 'Dispatching...' : 'Launch in Antigravity'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shows a dialog to rename [conv] and persists the title if confirmed.
Future<void> showRenameConversationDialog(
  BuildContext context, {
  required RemoteController controller,
  required AgentConversation conversation,
}) async {
  final nextTitle = await showDialog<String>(
    context: context,
    builder: (_) => _RenameConversationDialog(initialTitle: conversation.title),
  );
  if (nextTitle != null && nextTitle.isNotEmpty) {
    await controller.updateConversationFlags(conversation.id, title: nextTitle);
  }
}

class _RenameConversationDialog extends StatefulWidget {
  final String initialTitle;

  const _RenameConversationDialog({required this.initialTitle});

  @override
  State<_RenameConversationDialog> createState() => _RenameConversationDialogState();
}

class _RenameConversationDialogState extends State<_RenameConversationDialog> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialTitle);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Rename Conversation'),
      content: TextField(controller: _ctrl, autofocus: true),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _ctrl.text.trim()),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
