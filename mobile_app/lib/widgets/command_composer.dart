import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../models/remote_models.dart';
import '../services/remote_controller.dart';
import '../theme/app_theme.dart';
import 'project_allocator_sheet.dart';

class CommandComposer extends StatefulWidget {
  final RemoteController controller;
  final bool forceNewMode;
  final VoidCallback? onCommandSent;
  final Future<List<PendingAttachment>> Function()? onPickImages;
  final Future<PendingAttachment?> Function()? onTakePhoto;
  final Future<List<PendingAttachment>> Function()? onPickFiles;

  const CommandComposer({
    super.key,
    required this.controller,
    this.forceNewMode = false,
    this.onCommandSent,
    this.onPickImages,
    this.onTakePhoto,
    this.onPickFiles,
  });

  @override
  State<CommandComposer> createState() => _CommandComposerState();
}

class _CommandComposerState extends State<CommandComposer> {
  static const int _maxUploadBytes = 25 * 1024 * 1024;

  final _textController = TextEditingController();
  final _focusNode = FocusNode();
  final _imagePicker = ImagePicker();
  late String _mode; // 'continue', 'new', 'shell'
  String? _lastTrackedConvId;
  String _lastUiSignature = '';
  final List<PendingAttachment> _attachments = [];

  static const _quickChips = [
    ('/plan ', 'Plan', Icons.architecture),
    ('/boost ', 'Boost', Icons.bolt),
    ('/goal ', 'Goal', Icons.flag_outlined),
    ('/swarm ', 'Swarm', Icons.hub_outlined),
    ('Summarize current progress and next steps.', 'Status', Icons.summarize_outlined),
    ('Run the test suite and report any failures.', 'Run Tests', Icons.science_outlined),
  ];

  String _computeUiSignature() {
    final c = widget.controller;
    return [
      c.selectedConversationId ?? '',
      c.selectedConversation?.title ?? '',
      c.selectedModelId,
      c.selectedProjectId,
      c.allowWorkspaceExec ? '1' : '0',
      c.sendingCommand ? '1' : '0',
      c.models.length,
      c.projects.length,
      _projectShortLabel(),
      _modelShortLabel(),
    ].join('|');
  }

  @override
  void initState() {
    super.initState();
    _lastTrackedConvId = widget.controller.selectedConversationId;
    _mode = widget.forceNewMode || _lastTrackedConvId == null
        ? 'new'
        : 'continue';
    _lastUiSignature = _computeUiSignature();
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
    _lastUiSignature = _computeUiSignature();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final modeChanged = _syncModeWithSelectedConversation();
    final nextSig = _computeUiSignature();
    if (nextSig != _lastUiSignature) {
      _lastUiSignature = nextSig;
      if (!modeChanged) {
        setState(() {});
      }
    }
  }

  bool _syncModeWithSelectedConversation() {
    final currentConvId = widget.controller.selectedConversationId;
    if (currentConvId == _lastTrackedConvId) return false;
    _lastTrackedConvId = currentConvId;
    if (widget.forceNewMode) return false;

    final nextMode = currentConvId == null ? 'new' : 'continue';
    if (_mode != nextMode) {
      setState(() => _mode = nextMode);
      return true;
    }
    return false;
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _textController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _applySlashPreset(String prefix) {
    final existing = _textController.text.replaceFirst(
      RegExp(r'^/(plan|boost|goal|swarm)\s*', caseSensitive: false),
      '',
    );
    _textController.text = '$prefix$existing';
    _textController.selection = TextSelection.collapsed(
      offset: _textController.text.length,
    );
    _focusNode.requestFocus();
  }

  void _showErrorSnack(String message) {
    if (!mounted) return;
    final cs = context.cs;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: cs.errorContainer,
        content: Text(message, style: TextStyle(color: cs.onErrorContainer)),
      ),
    );
  }

  void _addPendingAttachments(List<PendingAttachment> picked) {
    if (!mounted || picked.isEmpty) return;
    final accepted = <PendingAttachment>[];
    final oversized = <String>[];
    for (final item in picked) {
      if (item.size > _maxUploadBytes) {
        oversized.add(item.name);
      } else {
        accepted.add(item);
      }
    }
    if (oversized.isNotEmpty) {
      _showErrorSnack('Skipped file(s) over 25 MB: ${oversized.join(', ')}');
    }
    if (accepted.isEmpty) return;
    setState(() {
      _attachments.addAll(accepted);
      if (_mode == 'shell') {
        _mode = widget.controller.selectedConversationId != null ? 'continue' : 'new';
      }
    });
  }

  Future<void> _handlePickImages() async {
    try {
      final List<PendingAttachment> picked;
      if (widget.onPickImages != null) {
        picked = await widget.onPickImages!();
      } else {
        final files = await _imagePicker.pickMultiImage(imageQuality: 92);
        picked = [];
        for (final xf in files) {
          final bytes = await xf.readAsBytes();
          final name = xf.name.isNotEmpty ? xf.name : 'image.jpg';
          picked.add(PendingAttachment(
            name: name,
            bytes: bytes,
            mimeType: PendingAttachment.inferMimeType(name, isImageHint: true),
            isImage: true,
          ));
        }
      }
      _addPendingAttachments(picked);
    } catch (e) {
      _showErrorSnack('Could not pick image: $e');
    }
  }

  Future<void> _handleTakePhoto() async {
    try {
      final PendingAttachment? picked;
      if (widget.onTakePhoto != null) {
        picked = await widget.onTakePhoto!();
      } else {
        final xf = await _imagePicker.pickImage(
          source: ImageSource.camera,
          imageQuality: 92,
        );
        if (xf == null) {
          picked = null;
        } else {
          final bytes = await xf.readAsBytes();
          final name = xf.name.isNotEmpty ? xf.name : 'photo.jpg';
          picked = PendingAttachment(
            name: name,
            bytes: bytes,
            mimeType: PendingAttachment.inferMimeType(name, isImageHint: true),
            isImage: true,
          );
        }
      }
      if (picked != null) {
        _addPendingAttachments([picked]);
      }
    } catch (e) {
      _showErrorSnack('Could not take photo: $e');
    }
  }

  Future<void> _handlePickFiles() async {
    try {
      final List<PendingAttachment> picked;
      final oversized = <String>[];
      if (widget.onPickFiles != null) {
        picked = await widget.onPickFiles!();
      } else {
        final files = await FilePicker.pickFiles();
        picked = [];
        for (final f in files) {
          final name = f.name.isNotEmpty ? f.name : 'file.bin';
          final knownLength = f.lengthSync() ?? await f.length();
          if (knownLength != null && knownLength > _maxUploadBytes) {
            oversized.add(name);
            continue;
          }
          final bytes = await f.readAsBytes();
          final isImg = PendingAttachment.isImageFilename(name);
          picked.add(PendingAttachment(
            name: name,
            bytes: bytes,
            mimeType: PendingAttachment.inferMimeType(name, isImageHint: isImg),
            isImage: isImg,
          ));
        }
      }
      if (oversized.isNotEmpty) {
        _showErrorSnack('Skipped file(s) over 25 MB: ${oversized.join(', ')}');
      }
      _addPendingAttachments(picked);
    } catch (e) {
      _showErrorSnack('Could not pick file: $e');
    }
  }

  Future<void> _openAddSheet() async {
    final showCamera = !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS);

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) {
        final cs = ctx.cs;
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Add to chat',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w500,
                    color: cs.onSurface,
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: _AttachmentActionTile(
                        icon: Icons.photo_library_outlined,
                        label: 'Image',
                        subtitle: 'From phone',
                        color: cs.primary,
                        bg: cs.primaryContainer,
                        onTap: () {
                          Navigator.pop(ctx);
                          _handlePickImages();
                        },
                      ),
                    ),
                    if (showCamera) ...[
                      const SizedBox(width: 10),
                      Expanded(
                        child: _AttachmentActionTile(
                          icon: Icons.photo_camera_outlined,
                          label: 'Camera',
                          subtitle: 'Take photo',
                          color: cs.tertiary,
                          bg: cs.tertiaryContainer,
                          onTap: () {
                            Navigator.pop(ctx);
                            _handleTakePhoto();
                          },
                        ),
                      ),
                    ],
                    const SizedBox(width: 10),
                    Expanded(
                      child: _AttachmentActionTile(
                        icon: Icons.attach_file_rounded,
                        label: 'File',
                        subtitle: 'Any document',
                        color: cs.secondary,
                        bg: cs.secondaryContainer,
                        onTap: () {
                          Navigator.pop(ctx);
                          _handlePickFiles();
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  'Quick prompts',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (insertText, label, icon) in _quickChips)
                      ActionChip(
                        avatar: Icon(icon, size: 15, color: cs.primary),
                        label: Text(label, style: const TextStyle(fontSize: 12)),
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: const StadiumBorder(),
                        backgroundColor: cs.surfaceContainer,
                        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.5)),
                        onPressed: () {
                          Navigator.pop(ctx);
                          if (insertText.startsWith('/')) {
                            _applySlashPreset(insertText);
                          } else {
                            _textController.text = insertText;
                            _submit();
                          }
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _submit() async {
    final text = _textController.text.trim();
    if ((text.isEmpty && _attachments.isEmpty) || widget.controller.sendingCommand) return;

    final activeConvId = widget.controller.selectedConversationId;
    final effectiveMode = (_mode == 'continue' && activeConvId == null)
        ? 'new'
        : _mode;

    if (effectiveMode == 'shell' && text.isEmpty) {
      _showErrorSnack('Enter a shell command to run.');
      return;
    }

    final attachmentsToSend = effectiveMode == 'shell'
        ? const <PendingAttachment>[]
        : List<PendingAttachment>.from(_attachments);

    try {
      final res = await widget.controller.sendCommand(
        prompt: text,
        mode: effectiveMode,
        conversationId: effectiveMode == 'continue' ? activeConvId : null,
        attachments: attachmentsToSend,
      );
      if (!mounted) return;
      _textController.clear();
      setState(() {
        if (effectiveMode != 'shell') {
          _attachments.clear();
        }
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
      _showErrorSnack('Command failed: $e');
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
                if (_attachments.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 64,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _attachments.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (_, idx) {
                        final att = _attachments[idx];
                        return _PendingAttachmentChip(
                          attachment: att,
                          onRemove: widget.controller.sendingCommand
                              ? null
                              : () => setState(() => _attachments.removeAt(idx)),
                        );
                      },
                    ),
                  ),
                ],
                const SizedBox(height: 6),

                // Input row (Gemini borderless center field + circular send)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    IconButton(
                      onPressed: widget.controller.sendingCommand ? null : _openAddSheet,
                      icon: Icon(
                        Icons.add_circle_outline_rounded,
                        color: _attachments.isNotEmpty ? cs.primary : cs.onSurfaceVariant,
                      ),
                      tooltip: 'Add image or file',
                    ),
                    Expanded(
                      child: TextField(
                        controller: _textController,
                        focusNode: _focusNode,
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
                              : (_attachments.isNotEmpty
                                  ? 'Ask about attached ${_attachments.length == 1 ? 'item' : 'items'}...'
                                  : (_mode == 'new'
                                      ? 'Start new chat in $projectName...'
                                      : 'Reply in "$activeTitle"...')),
                          hintStyle: TextStyle(color: cs.onSurfaceVariant, fontSize: 14.5),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    ValueListenableBuilder<TextEditingValue>(
                      valueListenable: _textController,
                      builder: (_, value, _) {
                        final canSend = !widget.controller.sendingCommand &&
                            (value.text.trim().isNotEmpty ||
                                (_mode != 'shell' && _attachments.isNotEmpty));
                        return IconButton.filled(
                          onPressed: canSend ? _submit : null,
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
                        );
                      },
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

class _AttachmentActionTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String subtitle;
  final Color color;
  final Color bg;
  final VoidCallback onTap;

  const _AttachmentActionTile({
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.color,
    required this.bg,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return Material(
      color: cs.surfaceContainer,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(icon, color: color, size: 22),
              ),
              const SizedBox(height: 8),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: cs.onSurface,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PendingAttachmentChip extends StatelessWidget {
  final PendingAttachment attachment;
  final VoidCallback? onRemove;

  const _PendingAttachmentChip({
    required this.attachment,
    required this.onRemove,
  });

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  IconData _fileIcon(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.pdf')) return Icons.picture_as_pdf_outlined;
    if (lower.endsWith('.dart') ||
        lower.endsWith('.js') ||
        lower.endsWith('.ts') ||
        lower.endsWith('.py') ||
        lower.endsWith('.json') ||
        lower.endsWith('.yaml') ||
        lower.endsWith('.yml')) {
      return Icons.code_rounded;
    }
    return Icons.insert_drive_file_outlined;
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    if (attachment.isImage) {
      return Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: 64,
            height: 64,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: cs.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.5)),
            ),
            child: Image.memory(
              attachment.bytes,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => Icon(
                Icons.broken_image_outlined,
                color: cs.onSurfaceVariant,
              ),
            ),
          ),
          if (onRemove != null)
            Positioned(
              top: 4,
              right: 4,
              child: GestureDetector(
                onTap: onRemove,
                child: Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.68),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.close_rounded,
                    size: 13,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
        ],
      );
    }

    return Container(
      constraints: const BoxConstraints(maxWidth: 190),
      padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.55)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: cs.secondaryContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              _fileIcon(attachment.name),
              size: 18,
              color: cs.onSecondaryContainer,
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  attachment.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
                  ),
                ),
                Text(
                  _formatBytes(attachment.size),
                  style: TextStyle(
                    fontSize: 10.5,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (onRemove != null) ...[
            const SizedBox(width: 4),
            InkWell(
              onTap: onRemove,
              customBorder: const CircleBorder(),
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(
                  Icons.close_rounded,
                  size: 15,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
