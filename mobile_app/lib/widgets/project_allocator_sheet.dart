import 'package:flutter/material.dart';
import '../models/remote_models.dart';
import '../services/remote_controller.dart';
import '../theme/app_theme.dart';

class ProjectAllocatorSheet extends StatefulWidget {
  final RemoteController controller;
  final String currentProjectId;
  final bool includeGlobalOption;
  final String title;

  const ProjectAllocatorSheet({
    super.key,
    required this.controller,
    required this.currentProjectId,
    this.includeGlobalOption = true,
    this.title = 'Allocate Project Workspace',
  });

  static Future<String?> show(
    BuildContext context, {
    required RemoteController controller,
    required String currentProjectId,
    bool includeGlobalOption = true,
    String title = 'Allocate Project Workspace',
  }) {
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => ProjectAllocatorSheet(
        controller: controller,
        currentProjectId: currentProjectId,
        includeGlobalOption: includeGlobalOption,
        title: title,
      ),
    );
  }

  @override
  State<ProjectAllocatorSheet> createState() => _ProjectAllocatorSheetState();
}

class _ProjectAllocatorSheetState extends State<ProjectAllocatorSheet> {
  String _query = '';
  String _driveFilter = 'all'; // all, custom, or uppercase drive letter (C, D, ...)
  bool _addingFolder = false;
  final _customPathCtrl = TextEditingController();
  String? _addError;

  @override
  void initState() {
    super.initState();
    widget.controller.refreshProjects();
  }

  @override
  void dispose() {
    _customPathCtrl.dispose();
    super.dispose();
  }

  String _driveLetter(String path) {
    final trimmed = path.trim();
    if (trimmed.length >= 2 && trimmed[1] == ':') {
      return trimmed[0].toUpperCase();
    }
    return '';
  }

  List<ProjectWorkspace> _filteredProjects() {
    return widget.controller.projects.where((p) {
      if (_driveFilter == 'custom') {
        if (p.source != 'custom') return false;
      } else if (_driveFilter != 'all') {
        if (_driveLetter(p.path) != _driveFilter) return false;
      }
      if (_query.isNotEmpty) {
        final q = _query.toLowerCase();
        return p.name.toLowerCase().contains(q) ||
            p.path.toLowerCase().contains(q) ||
            p.id.toLowerCase().contains(q);
      }
      return true;
    }).toList();
  }

  Future<void> _submitCustomFolder([String? preset]) async {
    final path = (preset ?? _customPathCtrl.text).trim();
    if (path.isEmpty) return;
    setState(() {
      _addingFolder = true;
      _addError = null;
    });
    try {
      await widget.controller.addWorkspacePath(path);
      if (!mounted) return;
      final added = widget.controller.projects
              .where((p) => p.path.toLowerCase() == path.toLowerCase())
              .firstOrNull ??
          widget.controller.projects.lastOrNull;
      if (added != null) {
        Navigator.of(context).pop(added.id);
      } else {
        setState(() => _addingFolder = false);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _addingFolder = false;
          _addError = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final g = context.google;
    final brightness = Theme.of(context).brightness;
    final items = _filteredProjects();
    final driveCounts = <String, int>{};
    for (final p in widget.controller.projects) {
      final letter = _driveLetter(p.path);
      if (letter.isNotEmpty) {
        driveCounts[letter] = (driveCounts[letter] ?? 0) + 1;
      }
    }
    final sortedDrives = driveCounts.keys.toList()..sort();

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.78,
      minChildSize: 0.5,
      maxChildSize: 0.94,
      builder: (ctx, scrollCtrl) {
        return Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            0,
            16,
            16 + MediaQuery.of(ctx).viewInsets.bottom,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    backgroundColor: cs.primaryContainer,
                    child: Icon(Icons.workspaces_outlined, color: cs.onPrimaryContainer, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w500,
                            color: cs.onSurface,
                          ),
                        ),
                        Text(
                          '${widget.controller.projects.length} registered workspaces on PC',
                          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Google pill search bar
              TextField(
                onChanged: (v) => setState(() => _query = v),
                decoration: InputDecoration(
                  hintText: 'Search project name or path...',
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  filled: true,
                  fillColor: cs.surfaceContainerHigh,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(28),
                    borderSide: BorderSide.none,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(28),
                    borderSide: BorderSide.none,
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(28),
                    borderSide: BorderSide(color: cs.primary, width: 1.5),
                  ),
                ),
              ),
              const SizedBox(height: 10),

              SizedBox(
                height: 36,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    FilterChip(
                      label: Text('All (${widget.controller.projects.length})', style: const TextStyle(fontSize: 12)),
                      selected: _driveFilter == 'all',
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) => setState(() => _driveFilter = 'all'),
                    ),
                    for (final letter in sortedDrives) ...[
                      const SizedBox(width: 8),
                      FilterChip(
                        label: Text('$letter: Drive (${driveCounts[letter]})', style: const TextStyle(fontSize: 12)),
                        selected: _driveFilter == letter,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) => setState(() => _driveFilter = letter),
                      ),
                    ],
                    const SizedBox(width: 8),
                    FilterChip(
                      label: const Text('Custom', style: TextStyle(fontSize: 12)),
                      selected: _driveFilter == 'custom',
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) => setState(() => _driveFilter = 'custom'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              Expanded(
                child: ListView(
                  controller: scrollCtrl,
                  children: [
                    if (widget.includeGlobalOption && _query.isEmpty && _driveFilter == 'all')
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _ProjectCardTile(
                          name: 'Global Context',
                          subtitle: 'Run outside a pinned workspace folder',
                          monogram: 'GL',
                          badgeText: 'GLOBAL',
                          accent: cs.primary,
                          selected: widget.currentProjectId == 'outside-of-project',
                          exists: true,
                          onTap: () => Navigator.pop(ctx, 'outside-of-project'),
                        ),
                      ),
                    for (final p in items)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _ProjectCardTile(
                          name: p.name,
                          subtitle: p.path,
                          monogram: projectMonogram(p.name),
                          badgeText: _driveLetter(p.path).isNotEmpty
                              ? '${_driveLetter(p.path)}: DRIVE'
                              : p.source.toUpperCase(),
                          accent: projectAccentColor(p.name, brightness: brightness),
                          selected: widget.currentProjectId == p.id,
                          exists: p.exists,
                          secondaryTag: p.source == 'custom' ? 'CUSTOM' : null,
                          onTap: () => Navigator.pop(ctx, p.id),
                        ),
                      ),
                    if (items.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 28),
                        child: Center(
                          child: Text(
                            'No projects match that filter.',
                            style: TextStyle(color: cs.onSurfaceVariant),
                          ),
                        ),
                      ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainer,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.create_new_folder_outlined, size: 18, color: cs.primary),
                              const SizedBox(width: 8),
                              const Text(
                                'Allocate Custom Folder on PC',
                                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _customPathCtrl,
                                  decoration: const InputDecoration(
                                    hintText: r'C:\Projects\MyApp or ~/projects/my-app',
                                    isDense: true,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              FilledButton(
                                onPressed: _addingFolder ? null : () => _submitCustomFolder(),
                                child: _addingFolder
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(strokeWidth: 2),
                                      )
                                    : const Text('Allocate'),
                              ),
                            ],
                          ),
                          if (_addError != null) ...[
                            const SizedBox(height: 6),
                            Text(
                              _addError!,
                              style: TextStyle(fontSize: 12, color: g.red),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ProjectCardTile extends StatelessWidget {
  final String name;
  final String subtitle;
  final String monogram;
  final String badgeText;
  final String? secondaryTag;
  final Color accent;
  final bool selected;
  final bool exists;
  final VoidCallback onTap;

  const _ProjectCardTile({
    required this.name,
    required this.subtitle,
    required this.monogram,
    required this.badgeText,
    this.secondaryTag,
    required this.accent,
    required this.selected,
    required this.exists,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final g = context.google;
    return Card(
      color: selected
          ? cs.primaryContainer.withValues(alpha: 0.35)
          : cs.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: selected ? cs.primary : Colors.transparent,
          width: selected ? 1.4 : 0,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.all(13),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  monogram,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    color: accent,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 14.5,
                              color: cs.onSurface,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            badgeText,
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              color: accent,
                            ),
                          ),
                        ),
                        if (secondaryTag != null) ...[
                          const SizedBox(width: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: cs.secondaryContainer,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              secondaryTag!,
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                                color: cs.onSecondaryContainer,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      exists ? subtitle : '$subtitle (missing on disk)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11.5,
                        color: exists ? cs.onSurfaceVariant : g.red,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                selected ? Icons.check_circle_rounded : Icons.chevron_right_rounded,
                color: selected ? cs.primary : cs.onSurfaceVariant,
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
