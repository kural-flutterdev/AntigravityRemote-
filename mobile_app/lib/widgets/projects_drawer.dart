import 'package:flutter/material.dart';
import '../models/remote_models.dart';
import '../services/remote_controller.dart';
import '../theme/app_theme.dart';
import 'new_task_sheet.dart';
import 'project_allocator_sheet.dart';

const int _defaultVisibleChatsPerProject = 6;

/// Formats a timestamp into a compact relative label like `now`, `7m`, `1h`, `6d`, `2mo`, `1y`.
String formatCompactRelativeTime(DateTime? timestamp, {DateTime? now}) {
  if (timestamp == null) return '';
  final ref = now ?? DateTime.now();
  final diff = ref.difference(timestamp);
  if (diff.isNegative || diff.inMinutes < 1) return 'now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m';
  if (diff.inHours < 24) return '${diff.inHours}h';
  if (diff.inDays < 30) return '${diff.inDays}d';
  final months = diff.inDays ~/ 30;
  if (months < 12) return '${months}mo';
  final years = diff.inDays ~/ 365;
  return '${years}y';
}

class _ProjectChatGroup {
  final String id;
  final String name;
  final String? path;
  final bool isGlobal;
  final List<AgentConversation> conversations;

  _ProjectChatGroup({
    required this.id,
    required this.name,
    this.path,
    this.isGlobal = false,
    List<AgentConversation>? conversations,
  }) : conversations = conversations ?? [];

  DateTime? get latestActivityAt {
    DateTime? latest;
    for (final c in conversations) {
      final ts = c.updateTime ?? c.createTime;
      if (ts != null && (latest == null || ts.isAfter(latest))) {
        latest = ts;
      }
    }
    return latest;
  }
}

class ProjectsDrawer extends StatefulWidget {
  final RemoteController controller;
  final VoidCallback onSelectConversation;
  final VoidCallback? onOpenProjectsTab;

  const ProjectsDrawer({
    super.key,
    required this.controller,
    required this.onSelectConversation,
    this.onOpenProjectsTab,
  });

  @override
  State<ProjectsDrawer> createState() => _ProjectsDrawerState();
}

class _ProjectsDrawerState extends State<ProjectsDrawer> {
  final Set<String> _expandedShowAll = <String>{};
  final Set<String> _collapsedProjects = <String>{};
  bool _showEmptyProjects = false;

  List<(_ProjectChatGroup, bool)> _buildGroups(RemoteController c) {
    final groupsById = <String, _ProjectChatGroup>{};
    final byLowerName = <String, _ProjectChatGroup>{};

    for (final p in c.projects) {
      final group = _ProjectChatGroup(
        id: p.id,
        name: p.name,
        path: p.path,
      );
      groupsById[p.id] = group;
      byLowerName.putIfAbsent(p.name.toLowerCase(), () => group);
    }

    for (final conv in c.conversations) {
      if (conv.archived) continue;
      final pid = conv.projectId.trim();
      _ProjectChatGroup? target;

      if (pid.isEmpty || pid == 'outside-of-project') {
        target = groupsById.putIfAbsent(
          'outside-of-project',
          () => _ProjectChatGroup(
            id: 'outside-of-project',
            name: 'Global',
            isGlobal: true,
          ),
        );
      } else if (groupsById.containsKey(pid)) {
        target = groupsById[pid];
      } else if (conv.projectName != null &&
          conv.projectName!.trim().isNotEmpty &&
          byLowerName.containsKey(conv.projectName!.trim().toLowerCase())) {
        target = byLowerName[conv.projectName!.trim().toLowerCase()];
      } else {
        final fallbackName = (conv.projectName != null && conv.projectName!.trim().isNotEmpty)
            ? conv.projectName!.trim()
            : (RegExp(r'^[0-9a-f-]{20,}$', caseSensitive: false).hasMatch(pid)
                ? 'Workspace'
                : pid);
        target = groupsById.putIfAbsent(
          pid,
          () => _ProjectChatGroup(id: pid, name: fallbackName),
        );
      }

      target?.conversations.add(conv);
    }

    final epoch = DateTime.fromMillisecondsSinceEpoch(0);
    final active = <_ProjectChatGroup>[];
    final empty = <_ProjectChatGroup>[];

    for (final g in groupsById.values) {
      if (g.conversations.isEmpty) {
        empty.add(g);
        continue;
      }
      g.conversations.sort((a, b) {
        final bt = b.updateTime ?? b.createTime ?? epoch;
        final at = a.updateTime ?? a.createTime ?? epoch;
        return bt.compareTo(at);
      });
      active.add(g);
    }

    active.sort((a, b) {
      final bt = b.latestActivityAt ?? epoch;
      final at = a.latestActivityAt ?? epoch;
      final cmp = bt.compareTo(at);
      if (cmp != 0) return cmp;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });

    empty.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    return [
      for (final g in active) (g, false),
      for (final g in empty) (g, true),
    ];
  }

  Future<void> _openProjectAllocator() async {
    final c = widget.controller;
    final chosen = await ProjectAllocatorSheet.show(
      context,
      controller: c,
      currentProjectId: c.selectedProjectId,
      includeGlobalOption: true,
      title: 'Allocate Project Workspace',
    );
    if (chosen != null) {
      c.setSelectedProject(chosen);
    }
  }

  Future<void> _startNewChatInProject(String projectId) async {
    final nav = Navigator.of(context);
    final launched = await showNewTaskSheet(
      context,
      controller: widget.controller,
      initialProjectId: projectId,
    );
    if (launched && mounted) {
      nav.pop();
      widget.onSelectConversation();
    }
  }

  Future<void> _showConversationActions(AgentConversation conv) async {
    final cs = context.cs;
    final g = context.google;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                conv.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                conv.isRunning ? 'Running' : 'Idle',
                style: TextStyle(
                  fontSize: 12,
                  color: conv.isRunning ? g.blue : cs.onSurfaceVariant,
                ),
              ),
            ),
            const Divider(height: 1),
            ListTile(
              leading: Icon(conv.pinned ? Icons.push_pin_outlined : Icons.push_pin_rounded),
              title: Text(conv.pinned ? 'Unpin' : 'Pin'),
              onTap: () async {
                Navigator.pop(ctx);
                await widget.controller.updateConversationFlags(conv.id, pinned: !conv.pinned);
              },
            ),
            ListTile(
              leading: Icon(conv.starred ? Icons.star_border_rounded : Icons.star_rounded),
              title: Text(conv.starred ? 'Unstar' : 'Star'),
              onTap: () async {
                Navigator.pop(ctx);
                await widget.controller.updateConversationFlags(conv.id, starred: !conv.starred);
              },
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Rename'),
              onTap: () async {
                Navigator.pop(ctx);
                await showRenameConversationDialog(
                  context,
                  controller: widget.controller,
                  conversation: conv,
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.archive_outlined),
              title: const Text('Archive'),
              onTap: () async {
                Navigator.pop(ctx);
                await widget.controller.updateConversationFlags(conv.id, archived: true);
              },
            ),
            ListTile(
              leading: Icon(Icons.delete_outline_rounded, color: g.red),
              title: Text('Delete', style: TextStyle(color: g.red)),
              onTap: () async {
                Navigator.pop(ctx);
                await widget.controller.deleteConversation(conv.id);
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final cs = context.cs;

    return Drawer(
      width: 312,
      backgroundColor: cs.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      child: SafeArea(
        child: ListenableBuilder(
          listenable: c,
          builder: (context, _) {
            final allGroups = _buildGroups(c);
            final activeGroups = [
              for (final entry in allGroups)
                if (!entry.$2) entry.$1,
            ];
            final emptyGroups = [
              for (final entry in allGroups)
                if (entry.$2) entry.$1,
            ];

            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 8, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Projects',
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w600,
                            color: cs.onSurface,
                            letterSpacing: -0.1,
                          ),
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Refresh projects & chats',
                        icon: Icon(Icons.refresh_rounded, size: 19, color: cs.onSurfaceVariant),
                        onPressed: () async {
                          await Future.wait([
                            c.refreshConversations(),
                            c.refreshProjects(),
                          ]);
                        },
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Add or allocate project',
                        icon: Icon(
                          Icons.create_new_folder_outlined,
                          size: 20,
                          color: cs.onSurfaceVariant,
                        ),
                        onPressed: _openProjectAllocator,
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: cs.outlineVariant.withValues(alpha: 0.35)),
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: () async {
                      await Future.wait([
                        c.refreshConversations(),
                        c.refreshProjects(),
                      ]);
                    },
                    child: activeGroups.isEmpty && emptyGroups.isEmpty
                        ? ListView(
                            children: [
                              const SizedBox(height: 100),
                              Center(
                                child: Text(
                                  'No project chats yet.',
                                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13.5),
                                ),
                              ),
                              const SizedBox(height: 12),
                              Center(
                                child: FilledButton.tonalIcon(
                                  onPressed: () => _startNewChatInProject(c.selectedProjectId),
                                  icon: const Icon(Icons.add_rounded, size: 18),
                                  label: const Text('Start a chat'),
                                ),
                              ),
                            ],
                          )
                        : ListView(
                            padding: const EdgeInsets.only(top: 6, bottom: 20),
                            children: [
                              for (final group in activeGroups) _buildProjectSection(group),
                              if (emptyGroups.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                InkWell(
                                  onTap: () => setState(() => _showEmptyProjects = !_showEmptyProjects),
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(16, 10, 12, 8),
                                    child: Row(
                                      children: [
                                        Icon(
                                          _showEmptyProjects
                                              ? Icons.expand_less_rounded
                                              : Icons.expand_more_rounded,
                                          size: 18,
                                          color: cs.onSurfaceVariant,
                                        ),
                                        const SizedBox(width: 8),
                                        Text(
                                          'Other projects (${emptyGroups.length})',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w500,
                                            color: cs.onSurfaceVariant,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                if (_showEmptyProjects)
                                  for (final group in emptyGroups) _buildProjectSection(group),
                              ],
                            ],
                          ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildProjectSection(_ProjectChatGroup group) {
    final c = widget.controller;
    final cs = context.cs;
    final g = context.google;
    final isCollapsed = _collapsedProjects.contains(group.id);
    final isExpanded = _expandedShowAll.contains(group.id);
    final total = group.conversations.length;
    final hasOverflow = total > _defaultVisibleChatsPerProject;
    final visibleCount = (!isExpanded && hasOverflow) ? _defaultVisibleChatsPerProject : total;
    final visibleConvs = group.conversations.take(visibleCount).toList();
    final isAllocated = c.selectedProjectId == group.id;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 6, 2),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () {
              if (total == 0) {
                _startNewChatInProject(group.id);
                return;
              }
              setState(() {
                if (isCollapsed) {
                  _collapsedProjects.remove(group.id);
                } else {
                  _collapsedProjects.add(group.id);
                }
              });
            },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 2, 6),
              child: Row(
                children: [
                  Icon(
                    group.isGlobal
                        ? Icons.public_rounded
                        : (isCollapsed ? Icons.folder_outlined : Icons.folder_open_outlined),
                    size: 17,
                    color: isAllocated ? cs.primary : cs.onSurfaceVariant,
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      group.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: isAllocated ? FontWeight.w600 : FontWeight.w500,
                        color: isAllocated ? cs.primary : cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                  PopupMenuButton<String>(
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                    icon: Icon(Icons.more_vert_rounded, size: 17, color: cs.onSurfaceVariant),
                    tooltip: 'Project options',
                    onSelected: (action) {
                      if (action == 'allocate') {
                        c.setSelectedProject(group.id);
                      } else if (action == 'new_chat') {
                        _startNewChatInProject(group.id);
                      } else if (action == 'open_projects') {
                        c.setSelectedProject(group.id);
                        Navigator.of(context).pop();
                        widget.onOpenProjectsTab?.call();
                      } else if (action == 'toggle') {
                        setState(() {
                          if (isCollapsed) {
                            _collapsedProjects.remove(group.id);
                          } else {
                            _collapsedProjects.add(group.id);
                          }
                        });
                      }
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: 'new_chat',
                        child: Text('New chat in project'),
                      ),
                      const PopupMenuItem(
                        value: 'allocate',
                        child: Text('Set as active workspace'),
                      ),
                      if (!group.isGlobal && widget.onOpenProjectsTab != null)
                        const PopupMenuItem(
                          value: 'open_projects',
                          child: Text('Inspect in Projects tab'),
                        ),
                      if (total > 0)
                        PopupMenuItem(
                          value: 'toggle',
                          child: Text(isCollapsed ? 'Expand chats' : 'Collapse chats'),
                        ),
                    ],
                  ),
                  IconButton(
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 30, minHeight: 28),
                    visualDensity: VisualDensity.compact,
                    tooltip: 'New chat in ${group.name}',
                    icon: Icon(Icons.add_rounded, size: 19, color: cs.onSurfaceVariant),
                    onPressed: () => _startNewChatInProject(group.id),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (!isCollapsed) ...[
          for (final conv in visibleConvs)
            _DrawerConversationTile(
              conversation: conv,
              selected: conv.id == c.selectedConversationId,
              runningColor: g.blue,
              onTap: () {
                c.selectConversation(conv.id);
                Navigator.of(context).pop();
                widget.onSelectConversation();
              },
              onLongPress: () => _showConversationActions(conv),
            ),
          if (hasOverflow)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () {
                  setState(() {
                    if (isExpanded) {
                      _expandedShowAll.remove(group.id);
                    } else {
                      _expandedShowAll.add(group.id);
                    }
                  });
                },
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(26, 7, 12, 9),
                  child: Row(
                    children: [
                      Text(
                        isExpanded
                            ? 'Show Less'
                            : 'Show ${total - _defaultVisibleChatsPerProject} More',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ],
    );
  }
}

class _DrawerConversationTile extends StatelessWidget {
  final AgentConversation conversation;
  final bool selected;
  final Color runningColor;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  const _DrawerConversationTile({
    required this.conversation,
    required this.selected,
    required this.runningColor,
    required this.onTap,
    required this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final relTime = formatCompactRelativeTime(conversation.updateTime ?? conversation.createTime);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
      child: Material(
        color: selected
            ? cs.primaryContainer.withValues(alpha: 0.45)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(26, 8.5, 10, 8.5),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    conversation.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                      color: selected ? cs.onSurface : cs.onSurface.withValues(alpha: 0.9),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                if (conversation.isRunning)
                  Container(
                    width: 16,
                    height: 16,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: runningColor.withValues(alpha: 0.22),
                      shape: BoxShape.circle,
                    ),
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: runningColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                  )
                else if (relTime.isNotEmpty)
                  Text(
                    relTime,
                    style: TextStyle(
                      fontSize: 12,
                      color: cs.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
