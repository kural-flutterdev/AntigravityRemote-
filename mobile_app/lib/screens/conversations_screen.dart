import 'package:flutter/material.dart';
import '../models/remote_models.dart';
import '../services/remote_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/new_task_sheet.dart';

class ConversationsScreen extends StatefulWidget {
  final RemoteController controller;
  final VoidCallback onOpenLiveSession;

  const ConversationsScreen({
    super.key,
    required this.controller,
    required this.onOpenLiveSession,
  });

  @override
  State<ConversationsScreen> createState() => _ConversationsScreenState();
}

class _ConversationsScreenState extends State<ConversationsScreen> {
  String _search = '';
  String _filter = 'all'; // all, running, pinned, starred

  List<AgentConversation> _filtered() {
    return widget.controller.conversations.where((c) {
      if (_filter == 'running' && !c.isRunning) return false;
      if (_filter == 'pinned' && !c.pinned) return false;
      if (_filter == 'starred' && !c.starred) return false;
      if (_search.isNotEmpty) {
        final q = _search.toLowerCase();
        final pName = _projectNameFor(c.projectId, c.projectName).toLowerCase();
        return c.title.toLowerCase().contains(q) ||
            c.summary.toLowerCase().contains(q) ||
            pName.contains(q) ||
            c.id.toLowerCase().contains(q);
      }
      return true;
    }).toList();
  }

  String _projectNameFor(String projectId, [String? preResolved]) =>
      resolveProjectName(widget.controller, projectId, preResolved);

  Future<void> _showNewTaskSheet() async {
    await showNewTaskSheet(
      context,
      controller: widget.controller,
      onLaunched: widget.onOpenLiveSession,
    );
  }

  Future<void> _renameConversation(AgentConversation c) => showRenameConversationDialog(
        context,
        controller: widget.controller,
        conversation: c,
      );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final cs = context.cs;
        final g = context.google;
        final items = _filtered();
        final runningCount =
            widget.controller.conversations.where((c) => c.isRunning).length;

        return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  onChanged: (v) => setState(() => _search = v),
                  decoration: InputDecoration(
                    hintText: 'Search chats or projects',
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
              ),
              const SizedBox(width: 8),
              FilledButton.tonalIcon(
                onPressed: _showNewTaskSheet,
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: const Text('New'),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 40,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            children: [
              _GoogleFilterChip(
                label: 'All (${widget.controller.conversations.length})',
                selected: _filter == 'all',
                onTap: () => setState(() => _filter = 'all'),
              ),
              const SizedBox(width: 8),
              _GoogleFilterChip(
                label: 'Running ($runningCount)',
                selected: _filter == 'running',
                onTap: () => setState(() => _filter = 'running'),
              ),
              const SizedBox(width: 8),
              _GoogleFilterChip(
                label: 'Pinned',
                selected: _filter == 'pinned',
                onTap: () => setState(() => _filter = 'pinned'),
              ),
              const SizedBox(width: 8),
              _GoogleFilterChip(
                label: 'Starred',
                selected: _filter == 'starred',
                onTap: () => setState(() => _filter = 'starred'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Expanded(
          child: RefreshIndicator(
            onRefresh: widget.controller.refreshConversations,
            child: items.isEmpty
                ? ListView(
                    children: [
                      const SizedBox(height: 120),
                      Center(
                        child: Text(
                          'No matching Antigravity sessions.',
                          style: TextStyle(color: cs.onSurfaceVariant),
                        ),
                      ),
                    ],
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(14, 6, 14, 16),
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, idx) {
                      final c = items[idx];
                      final selected = c.id == widget.controller.selectedConversationId;
                      final pName = _projectNameFor(c.projectId, c.projectName);
                      final pAccent = pName == 'Global'
                          ? cs.primary
                          : projectAccentColor(pName, brightness: Theme.of(context).brightness);

                      return Card(
                        color: selected
                            ? cs.primaryContainer.withValues(alpha: 0.35)
                            : cs.surfaceContainerLow,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                          side: BorderSide(
                            color: selected
                                ? cs.primary
                                : cs.outlineVariant.withValues(alpha: 0.4),
                            width: selected ? 1.4 : 0.8,
                          ),
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(20),
                          onTap: () {
                            widget.controller.selectConversation(c.id);
                            widget.onOpenLiveSession();
                          },
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                CircleAvatar(
                                  radius: 21,
                                  backgroundColor: c.isRunning
                                      ? g.greenContainer
                                      : pAccent.withValues(alpha: 0.14),
                                  child: c.isRunning
                                      ? SizedBox(
                                          width: 18,
                                          height: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2.2,
                                            color: g.green,
                                          ),
                                        )
                                      : Icon(
                                          c.pinned
                                              ? Icons.push_pin_rounded
                                              : Icons.chat_bubble_outline_rounded,
                                          color: pAccent,
                                          size: 19,
                                        ),
                                ),
                                const SizedBox(width: 13),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              c.title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontWeight: FontWeight.w600,
                                                fontSize: 14.5,
                                                color: cs.onSurface,
                                              ),
                                            ),
                                          ),
                                          if (c.starred)
                                            Padding(
                                              padding: const EdgeInsets.only(left: 4),
                                              child: Icon(Icons.star_rounded, size: 17, color: g.yellow),
                                            ),
                                        ],
                                      ),
                                      if (c.summary.isNotEmpty) ...[
                                        const SizedBox(height: 3),
                                        Text(
                                          c.summary,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            color: cs.onSurfaceVariant,
                                            height: 1.35,
                                          ),
                                        ),
                                      ],
                                      const SizedBox(height: 8),
                                      Row(
                                        children: [
                                          Flexible(
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                                              decoration: BoxDecoration(
                                                color: pAccent.withValues(alpha: 0.12),
                                                borderRadius: BorderRadius.circular(999),
                                              ),
                                              child: Text(
                                                pName,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w600,
                                                  color: pAccent,
                                                ),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          if (c.isRunning)
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: g.greenContainer,
                                                borderRadius: BorderRadius.circular(999),
                                              ),
                                              child: Text(
                                                'RUNNING',
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w700,
                                                  color: g.green,
                                                ),
                                              ),
                                            )
                                          else
                                            Text(
                                              'Idle',
                                              style: TextStyle(
                                                fontSize: 11,
                                                color: cs.onSurfaceVariant,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                PopupMenuButton<String>(
                                  iconColor: cs.onSurfaceVariant,
                                  onSelected: (action) async {
                                    if (action == 'pin') {
                                      await widget.controller.updateConversationFlags(
                                        c.id,
                                        pinned: !c.pinned,
                                      );
                                    } else if (action == 'star') {
                                      await widget.controller.updateConversationFlags(
                                        c.id,
                                        starred: !c.starred,
                                      );
                                    } else if (action == 'rename') {
                                      await _renameConversation(c);
                                    } else if (action == 'archive') {
                                      await widget.controller.updateConversationFlags(
                                        c.id,
                                        archived: true,
                                      );
                                    } else if (action == 'delete') {
                                      await widget.controller.deleteConversation(c.id);
                                    }
                                  },
                                  itemBuilder: (_) => [
                                    PopupMenuItem(
                                      value: 'pin',
                                      child: Text(c.pinned ? 'Unpin' : 'Pin'),
                                    ),
                                    PopupMenuItem(
                                      value: 'star',
                                      child: Text(c.starred ? 'Unstar' : 'Star'),
                                    ),
                                    const PopupMenuItem(value: 'rename', child: Text('Rename')),
                                    const PopupMenuItem(value: 'archive', child: Text('Archive')),
                                    PopupMenuItem(
                                      value: 'delete',
                                      child: Text('Delete', style: TextStyle(color: g.red)),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
      },
    );
  }
}

class _GoogleFilterChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _GoogleFilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return FilterChip(
      label: Text(label, style: const TextStyle(fontSize: 12)),
      selected: selected,
      showCheckmark: true,
      onSelected: (_) => onTap(),
      visualDensity: VisualDensity.compact,
    );
  }
}
