import 'package:flutter/material.dart';
import '../models/remote_models.dart';
import '../services/remote_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/project_allocator_sheet.dart';

class WorkspaceScreen extends StatefulWidget {
  final RemoteController controller;

  const WorkspaceScreen({super.key, required this.controller});

  @override
  State<WorkspaceScreen> createState() => _WorkspaceScreenState();
}

class _WorkspaceScreenState extends State<WorkspaceScreen> {
  String? _activeProjectId;
  GitWorkspaceStatus? _git;
  List<WorkspaceEntry> _entries = [];
  String _relPath = '';
  bool _loading = false;
  String? _error;
  int _sectionTab = 0; // 0 = Projects, 1 = Git, 2 = Files, 3 = Host PC
  String _projectSearch = '';
  String _projectFilter = 'all'; // all, existing, D

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
    _syncDefaultProject();
    widget.controller.refreshProjects();
    widget.controller.refreshTelemetry();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    if (_activeProjectId == null && widget.controller.projects.isNotEmpty) {
      _syncDefaultProject();
    }
  }

  void _syncDefaultProject() {
    final projects = widget.controller.projects;
    if (projects.isEmpty) return;
    final allocated = widget.controller.selectedProjectId;
    if (allocated != 'outside-of-project' && projects.any((p) => p.id == allocated)) {
      _activeProjectId = allocated;
    } else if (_activeProjectId == null || !projects.any((p) => p.id == _activeProjectId)) {
      _activeProjectId =
          (projects.where((p) => p.exists).firstOrNull ?? projects.first).id;
    }
    _loadProject();
  }

  ProjectWorkspace? get _activeProject {
    final pid = _activeProjectId;
    if (pid == null) return null;
    for (final p in widget.controller.projects) {
      if (p.id == pid) return p;
    }
    return widget.controller.projects.firstOrNull;
  }

  Future<void> _loadProject() async {
    final pid = _activeProjectId;
    if (pid == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        widget.controller.fetchGitStatus(pid),
        widget.controller.fetchDirectory(pid, path: _relPath),
      ]);
      if (!mounted) return;
      setState(() {
        _git = results[0] as GitWorkspaceStatus;
        _entries = results[1] as List<WorkspaceEntry>;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _selectProject(ProjectWorkspace proj, {bool jumpToGit = false}) async {
    widget.controller.setSelectedProject(proj.id);
    setState(() {
      _activeProjectId = proj.id;
      _relPath = '';
      if (jumpToGit && proj.exists) _sectionTab = 1;
    });
    if (proj.exists) {
      await _loadProject();
    } else {
      setState(() {
        _git = null;
        _entries = [];
        _error = 'Folder is currently missing on PC (${proj.path})';
      });
    }
  }

  Future<void> _openProjectAllocator() async {
    final chosen = await ProjectAllocatorSheet.show(
      context,
      controller: widget.controller,
      currentProjectId: _activeProjectId ?? widget.controller.selectedProjectId,
      includeGlobalOption: false,
      title: 'Project Allocation & Switcher',
    );
    if (chosen == null || !mounted) return;
    widget.controller.setSelectedProject(chosen);
    setState(() {
      _activeProjectId = chosen;
      _relPath = '';
    });
    await _loadProject();
  }

  Future<void> _openDiff(String file) async {
    final pid = _activeProjectId;
    if (pid == null) return;
    final diff = await widget.controller.fetchGitDiff(pid, file: file);
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (diffCtx) {
          final g = diffCtx.google;
          final cs = diffCtx.cs;
          return Scaffold(
            appBar: AppBar(title: Text(file.isEmpty ? 'Workspace Diff' : file)),
            body: diff.trim().isEmpty
                ? const Center(child: Text('No unstaged diff for this file.'))
                : SelectionArea(
                    child: ListView(
                      padding: const EdgeInsets.all(12),
                      children: diff.split('\n').map((line) {
                        Color color = cs.onSurface;
                        Color? bg;
                        if (line.startsWith('+') && !line.startsWith('+++')) {
                          color = g.green;
                          bg = g.greenContainer.withValues(alpha: 0.5);
                        } else if (line.startsWith('-') && !line.startsWith('---')) {
                          color = g.red;
                          bg = g.redContainer.withValues(alpha: 0.5);
                        } else if (line.startsWith('@@')) {
                          color = g.blue;
                          bg = g.blueContainer.withValues(alpha: 0.45);
                        }
                        return Container(
                          color: bg,
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          child: Text(
                            line,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11.5,
                              color: color,
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
          );
        },
      ),
    );
  }

  Future<void> _openFile(WorkspaceEntry entry) async {
    if (entry.isDirectory) {
      setState(() => _relPath = entry.relPath);
      await _loadProject();
      return;
    }
    final pid = _activeProjectId;
    if (pid == null) return;
    try {
      final content = await widget.controller.fetchFileContent(pid, entry.relPath);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (fileCtx) => Scaffold(
            appBar: AppBar(
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(entry.name, style: const TextStyle(fontSize: 16)),
                  Text(
                    entry.relPath,
                    style: TextStyle(fontSize: 11.5, color: fileCtx.cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(14),
              child: SelectionArea(
                child: Text(
                  content,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12, height: 1.45),
                ),
              ),
            ),
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final cs = context.cs;
        final g = context.google;
        final proj = _activeProject;
        final tel = c.telemetry;
        final accent = proj != null
            ? projectAccentColor(proj.name, brightness: Theme.of(context).brightness)
            : cs.primary;
        final isAllocatedDefault = proj != null && c.selectedProjectId == proj.id;

        return RefreshIndicator(
      onRefresh: () async {
        await Future.wait([c.refreshProjects(), c.refreshTelemetry(), _loadProject()]);
      },
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
        children: [
          // Google Material You Allocated Workspace Hero Card
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: cs.surfaceContainer,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 46,
                      height: 46,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(
                        proj != null ? projectMonogram(proj.name) : 'WS',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                          color: accent,
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  'Allocated workspace',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w500,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ),
                              if (isAllocatedDefault) ...[
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: g.greenContainer,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    'ACTIVE',
                                    style: TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w700,
                                      color: g.green,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            proj?.name ?? 'No Workspace Selected',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w600,
                              color: cs.onSurface,
                              letterSpacing: -0.2,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton.filledTonal(
                      onPressed: _openProjectAllocator,
                      icon: const Icon(Icons.create_new_folder_outlined, size: 20),
                      tooltip: 'Allocate custom folder',
                    ),
                  ],
                ),
                if (proj != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: cs.surface,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.folder_outlined, size: 15, color: cs.onSurfaceVariant),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            proj.path,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11.5,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),

          const SizedBox(height: 14),

          // M3 Segmented Switcher
          SegmentedButton<int>(
            segments: [
              ButtonSegment(
                value: 0,
                label: Text('Projects (${c.projects.length})', style: const TextStyle(fontSize: 11.5)),
              ),
              ButtonSegment(
                value: 1,
                label: Text('Git (${_git?.changedCount ?? 0})', style: const TextStyle(fontSize: 11.5)),
              ),
              ButtonSegment(
                value: 2,
                label: Text('Files (${_entries.length})', style: const TextStyle(fontSize: 11.5)),
              ),
              const ButtonSegment(
                value: 3,
                label: Text('Host', style: TextStyle(fontSize: 11.5)),
              ),
            ],
            selected: {_sectionTab},
            onSelectionChanged: (v) => setState(() => _sectionTab = v.first),
            showSelectedIcon: false,
          ),

          if (_loading) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(),
          ],
          if (_error != null && _sectionTab != 0) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: cs.errorContainer,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(_error!, style: TextStyle(color: cs.onErrorContainer)),
            ),
          ],

          const SizedBox(height: 14),
          if (_sectionTab == 0) _buildAllProjectsSection(c),
          if (_sectionTab == 1) _buildGitSection(),
          if (_sectionTab == 2) _buildFilesSection(),
          if (_sectionTab == 3) _buildTelemetrySection(c, tel),
        ],
      ),
    );
      },
    );
  }

  Widget _buildAllProjectsSection(RemoteController c) {
    final cs = context.cs;
    final all = c.projects;
    final existingCount = all.where((p) => p.exists).length;
    final dCount = all.where((p) => p.path.toUpperCase().startsWith('D:')).length;

    final filtered = all.where((p) {
      if (_projectFilter == 'existing' && !p.exists) return false;
      if (_projectFilter == 'D' && !p.path.toUpperCase().startsWith('D:')) return false;
      if (_projectSearch.isNotEmpty) {
        final q = _projectSearch.toLowerCase();
        return p.name.toLowerCase().contains(q) || p.path.toLowerCase().contains(q);
      }
      return true;
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Google pill search field
        TextField(
          onChanged: (v) => setState(() => _projectSearch = v),
          decoration: InputDecoration(
            hintText: 'Search all Antigravity desktop projects...',
            prefixIcon: const Icon(Icons.search_rounded, size: 20),
            filled: true,
            fillColor: cs.surfaceContainerHigh,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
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
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              FilterChip(
                label: Text('All (${all.length})', style: const TextStyle(fontSize: 12)),
                selected: _projectFilter == 'all',
                visualDensity: VisualDensity.compact,
                onSelected: (_) => setState(() => _projectFilter = 'all'),
              ),
              const SizedBox(width: 8),
              FilterChip(
                label: Text('On Disk ($existingCount)', style: const TextStyle(fontSize: 12)),
                selected: _projectFilter == 'existing',
                visualDensity: VisualDensity.compact,
                onSelected: (_) => setState(() => _projectFilter = 'existing'),
              ),
              if (dCount > 0) ...[
                const SizedBox(width: 8),
                FilterChip(
                  label: Text('D: Drive ($dCount)', style: const TextStyle(fontSize: 12)),
                  selected: _projectFilter == 'D',
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => setState(() => _projectFilter = 'D'),
                ),
              ],
              const SizedBox(width: 8),
              ActionChip(
                avatar: Icon(Icons.create_new_folder_outlined, size: 16, color: cs.primary),
                label: const Text('Add Folder', style: TextStyle(fontSize: 12)),
                visualDensity: VisualDensity.compact,
                onPressed: _openProjectAllocator,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (filtered.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Center(
                child: Text(
                  'No matching desktop projects.',
                  style: TextStyle(color: cs.onSurfaceVariant),
                ),
              ),
            ),
          )
        else
          for (final p in filtered)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _DesktopProjectCard(
                project: p,
                selected: p.id == _activeProjectId,
                onTap: () => _selectProject(p),
                onInspect: () => _selectProject(p, jumpToGit: true),
              ),
            ),
      ],
    );
  }

  Widget _buildGitSection() {
    final cs = context.cs;
    final gColor = context.google;
    final g = _git;
    if (g == null) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Text(
            'Select an existing workspace to inspect Git status.',
            style: TextStyle(color: cs.onSurfaceVariant),
          ),
        ),
      );
    }

    return Column(
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: gColor.greenContainer,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.account_tree_rounded, size: 15, color: gColor.green),
                          const SizedBox(width: 6),
                          Text(
                            g.isGitRepo ? (g.branch ?? 'HEAD') : 'No Git Repo',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 12.5,
                              color: gColor.green,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Spacer(),
                    if (g.isGitRepo && g.changedCount > 0)
                      FilledButton.tonalIcon(
                        onPressed: () => _openDiff(''),
                        icon: const Icon(Icons.difference_outlined, size: 16),
                        label: const Text('Full Diff'),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                if (g.changes.isEmpty)
                  Text(
                    'Working tree is clean.',
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13.5),
                  )
                else
                  for (final ch in g.changes.take(25))
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: _GitBadge(code: ch.code),
                      title: Text(
                        ch.path,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                      ),
                      trailing: Icon(Icons.chevron_right_rounded, size: 19, color: cs.onSurfaceVariant),
                      onTap: () => _openDiff(ch.path),
                    ),
              ],
            ),
          ),
        ),
        if (g.recentCommits.isNotEmpty) ...[
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Recent commits',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 10),
                  for (final commit in g.recentCommits)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 7),
                      child: Row(
                        children: [
                          Icon(Icons.commit_rounded, size: 16, color: cs.primary),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              commit,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildFilesSection() {
    final cs = context.cs;
    final segments = _relPath.isEmpty ? <String>[] : _relPath.split('/');
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  ActionChip(
                    avatar: const Icon(Icons.home_outlined, size: 15),
                    label: const Text('Root', style: TextStyle(fontSize: 12)),
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      setState(() => _relPath = '');
                      _loadProject();
                    },
                  ),
                  for (var i = 0; i < segments.length; i++) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Icon(Icons.chevron_right_rounded, size: 16, color: cs.onSurfaceVariant),
                    ),
                    ActionChip(
                      label: Text(segments[i], style: const TextStyle(fontSize: 12)),
                      visualDensity: VisualDensity.compact,
                      onPressed: () {
                        setState(() => _relPath = segments.take(i + 1).join('/'));
                        _loadProject();
                      },
                    ),
                  ],
                ],
              ),
            ),
            const Divider(height: 20),
            if (_entries.isEmpty)
              Text('Empty directory.', style: TextStyle(color: cs.onSurfaceVariant))
            else
              for (final e in _entries)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: _FileTypeIcon(entry: e),
                  title: Text(e.name, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
                  trailing: e.isDirectory
                      ? Icon(Icons.chevron_right_rounded, size: 18, color: cs.onSurfaceVariant)
                      : Text(
                          '${(e.size / 1024).toStringAsFixed(1)} KB',
                          style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: cs.onSurfaceVariant),
                        ),
                  onTap: () => _openFile(e),
                ),
          ],
        ),
      ),
    );
  }

  Widget _buildTelemetrySection(RemoteController c, SystemTelemetry? tel) {
    final cs = context.cs;
    final g = context.google;
    return Column(
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      backgroundColor: cs.primaryContainer,
                      child: Icon(Icons.desktop_windows_outlined, color: cs.onPrimaryContainer, size: 20),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        tel?.hostname ?? c.activeHost?.name ?? 'Host PC',
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: c.sidecarConnected ? g.greenContainer : g.yellowContainer,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        c.sidecarConnected ? 'IDE Connected' : 'Local Mode',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: c.sidecarConnected ? g.green : g.yellow,
                        ),
                      ),
                    ),
                  ],
                ),
                if (tel != null) ...[
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: _MetricBox(
                          label: 'CPU cores',
                          value: '${tel.cpuCores}',
                          icon: Icons.memory_rounded,
                          color: g.blue,
                          bg: g.blueContainer,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _MetricBox(
                          label: 'ADB devices',
                          value: '${tel.adbDevices.length}',
                          icon: Icons.phonelink_setup_rounded,
                          color: g.green,
                          bg: g.greenContainer,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Host RAM usage', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
                      Text(
                        '${tel.memoryUsedMb} / ${tel.memoryTotalMb} MB (${tel.memoryPercent}%)',
                        style: TextStyle(fontFamily: 'monospace', fontSize: 11.5, color: cs.onSurfaceVariant),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      minHeight: 8,
                      value: (tel.memoryPercent.clamp(0, 100)) / 100,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _DesktopProjectCard extends StatelessWidget {
  final ProjectWorkspace project;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onInspect;

  const _DesktopProjectCard({
    required this.project,
    required this.selected,
    required this.onTap,
    required this.onInspect,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final g = context.google;
    final accent = project.exists
        ? projectAccentColor(project.name, brightness: Theme.of(context).brightness)
        : cs.onSurfaceVariant;
    final drive = project.path.length >= 2 && project.path[1] == ':'
        ? '${project.path[0].toUpperCase()}:'
        : 'PC';

    return Card(
      color: selected
          ? cs.primaryContainer.withValues(alpha: 0.35)
          : cs.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: selected
              ? cs.primary
              : cs.outlineVariant.withValues(alpha: 0.38),
          width: selected ? 1.4 : 0.8,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 11, 8, 11),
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
                  projectMonogram(project.name),
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: accent),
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
                            project.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                              color: project.exists ? cs.onSurface : cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            drive,
                            style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: accent),
                          ),
                        ),
                        if (!project.exists) ...[
                          const SizedBox(width: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                            decoration: BoxDecoration(
                              color: g.redContainer,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              'MOVED',
                              style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: g.red),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      project.path,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (project.exists)
                IconButton(
                  icon: Icon(Icons.account_tree_outlined, size: 19, color: cs.primary),
                  tooltip: 'Inspect Git & Files',
                  onPressed: onInspect,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GitBadge extends StatelessWidget {
  final String code;

  const _GitBadge({required this.code});

  @override
  Widget build(BuildContext context) {
    final g = context.google;
    final trimmed = code.trim();
    Color color = g.yellow;
    Color bg = g.yellowContainer;
    if (trimmed.startsWith('A') || trimmed == '??') {
      color = g.green;
      bg = g.greenContainer;
    } else if (trimmed.startsWith('D')) {
      color = g.red;
      bg = g.redContainer;
    }
    return Container(
      width: 28,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(7),
      ),
      child: Text(
        trimmed.isEmpty ? 'M' : trimmed,
        style: TextStyle(fontFamily: 'monospace', fontSize: 10.5, fontWeight: FontWeight.w700, color: color),
      ),
    );
  }
}

class _FileTypeIcon extends StatelessWidget {
  final WorkspaceEntry entry;

  const _FileTypeIcon({required this.entry});

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final g = context.google;
    if (entry.isDirectory) {
      return Icon(Icons.folder_rounded, size: 20, color: g.yellow);
    }
    final name = entry.name.toLowerCase();
    Color color = cs.onSurfaceVariant;
    if (name.endsWith('.dart')) color = g.blue;
    if (name.endsWith('.mjs') || name.endsWith('.js') || name.endsWith('.ts')) color = g.yellow;
    if (name.endsWith('.py')) color = g.green;
    if (name.endsWith('.json') || name.endsWith('.yaml')) color = cs.primary;
    return Icon(Icons.insert_drive_file_outlined, size: 19, color: color);
  }
}

class _MetricBox extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final Color color;
  final Color bg;

  const _MetricBox({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
    required this.bg,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
            child: Icon(icon, size: 18, color: color),
          ),
          const SizedBox(width: 11),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: cs.onSurfaceVariant),
              ),
              Text(
                value,
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: cs.onSurface),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
