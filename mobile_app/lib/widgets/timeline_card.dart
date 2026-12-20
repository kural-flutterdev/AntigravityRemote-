import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import '../models/remote_models.dart';
import '../theme/app_theme.dart';

class TimelineCard extends StatefulWidget {
  final TimelineStep step;

  const TimelineCard({super.key, required this.step});

  @override
  State<TimelineCard> createState() => _TimelineCardState();
}

class _TimelineCardState extends State<TimelineCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.step;
    final cs = context.cs;
    final g = context.google;
    switch (s.kind) {
      case 'user':
        return _buildUserBubble(context, s);
      case 'thought':
        return _buildThoughtCard(context, s);
      case 'tool':
        return _buildToolCard(context, s);
      case 'assistant':
        return _buildAssistantCard(context, s);
      case 'error':
        return _buildAlertCard(
          context,
          s.text ?? 'Error',
          g.redContainer,
          g.red,
          Icons.error_outline_rounded,
        );
      default:
        return _buildAlertCard(
          context,
          s.text ?? '',
          cs.surfaceContainer,
          cs.onSurfaceVariant,
          Icons.info_outline_rounded,
        );
    }
  }

  ({String message, List<({String name, String meta, bool isImage})> attachments}) _parseUserBubble(String raw) {
    const marker = '[Attached from phone]';
    final idx = raw.indexOf(marker);
    if (idx == -1) {
      return (message: raw, attachments: const []);
    }
    final before = raw.substring(0, idx).trim();
    final block = raw.substring(idx + marker.length);
    final items = <({String name, String meta, bool isImage})>[];
    for (final line in block.split('\n')) {
      final trimmed = line.trim();
      if (!trimmed.startsWith('- ')) continue;
      final rest = trimmed.substring(2);
      final parenMatch = RegExp(r'^(.+?)\s+\(([^)]+)\):\s+.+$').firstMatch(rest);
      if (parenMatch != null) {
        final name = parenMatch.group(1)!.trim();
        final meta = parenMatch.group(2)!.trim();
        final isImage = meta.startsWith('image/') || PendingAttachment.isImageFilename(name);
        items.add((name: name, meta: meta, isImage: isImage));
      } else {
        items.add((name: rest, meta: '', isImage: PendingAttachment.isImageFilename(rest)));
      }
    }
    return (message: before, attachments: items);
  }

  Widget _buildUserBubble(BuildContext context, TimelineStep s) {
    final cs = context.cs;
    final parsed = _parseUserBubble(s.text ?? '');
    return Align(
      alignment: Alignment.centerRight,
      child: Container(
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.84),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: cs.primaryContainer,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(22),
            topRight: Radius.circular(22),
            bottomLeft: Radius.circular(22),
            bottomRight: Radius.circular(6),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (parsed.message.isNotEmpty)
              Text(
                parsed.message,
                style: TextStyle(
                  fontSize: 14.5,
                  height: 1.42,
                  color: cs.onPrimaryContainer,
                ),
              ),
            if (parsed.attachments.isNotEmpty) ...[
              if (parsed.message.isNotEmpty) const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final att in parsed.attachments)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                      decoration: BoxDecoration(
                        color: cs.surface.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            att.isImage ? Icons.image_outlined : Icons.attach_file_rounded,
                            size: 14,
                            color: cs.primary,
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              att.meta.isNotEmpty ? '${att.name} • ${att.meta}' : att.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: cs.onSurface,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildThoughtCard(BuildContext context, TimelineStep s) {
    final cs = context.cs;
    final g = context.google;
    final text = s.text ?? '';
    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(18),
      ),
      child: InkWell(
        onTap: () => setState(() => _expanded = !_expanded),
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      color: g.yellowContainer,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(Icons.psychology_outlined, size: 15, color: g.yellow),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      'Show thinking${s.model != null ? " • ${s.model}" : ""}',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                      ),
                    ),
                  ),
                  Icon(
                    _expanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                    size: 20,
                    color: cs.onSurfaceVariant,
                  ),
                ],
              ),
              if (!_expanded && text.trim().isNotEmpty) ...[
                const SizedBox(height: 5),
                Text(
                  text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant, height: 1.35),
                ),
              ] else if (_expanded) ...[
                const SizedBox(height: 8),
                Text(
                  text,
                  style: TextStyle(fontSize: 12.5, height: 1.48, color: cs.onSurfaceVariant),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildToolCard(BuildContext context, TimelineStep s) {
    final cs = context.cs;
    final g = context.google;
    final isRunning = s.status == 'RUNNING';
    final statusColor = isRunning ? g.blue : g.green;
    final statusBg = isRunning ? g.blueContainer : g.greenContainer;
    final argsSummary = _summarizeArgs(s.args);

    return Card(
      child: InkWell(
        onTap: () => setState(() => _expanded = !_expanded),
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: statusBg,
                      shape: BoxShape.circle,
                    ),
                    child: isRunning
                        ? SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: statusColor,
                            ),
                          )
                        : Icon(Icons.check_rounded, size: 16, color: statusColor),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      s.name ?? 'tool',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: statusBg,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      s.status,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: statusColor,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    _expanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                    size: 20,
                    color: cs.onSurfaceVariant,
                  ),
                ],
              ),
              if (argsSummary.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  argsSummary,
                  maxLines: _expanded ? 8 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11.5,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
              if (_expanded) ...[
                if (s.args != null && s.args!.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    'Arguments',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 4),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: g.codeBg,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      const JsonEncoder.withIndent('  ').convert(s.args),
                      style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                    ),
                  ),
                ],
                if (s.output != null && s.output!.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    'Output',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 4),
                  Container(
                    width: double.infinity,
                    constraints: const BoxConstraints(maxHeight: 240),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: g.codeBg,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: SingleChildScrollView(
                      child: Text(
                        s.output!,
                        style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                      ),
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAssistantCard(BuildContext context, TimelineStep s) {
    final cs = context.cs;
    final g = context.google;
    final text = s.text ?? '';
    return Card(
      color: cs.surfaceContainerLowest,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: cs.primaryContainer,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.auto_awesome_rounded, size: 16, color: cs.onPrimaryContainer),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    s.model ?? 'Antigravity',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurface,
                    ),
                  ),
                ),
                if (s.usage != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainer,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '${s.usage!.inputTokens + s.usage!.outputTokens} tok',
                      style: TextStyle(fontSize: 10.5, color: cs.onSurfaceVariant),
                    ),
                  ),
                IconButton(
                  icon: Icon(Icons.content_copy_rounded, size: 17, color: cs.onSurfaceVariant),
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Copy response',
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: text));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Copied response to clipboard')),
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: 10),
            MarkdownBody(
              data: text,
              selectable: false,
              styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
                p: TextStyle(fontSize: 14.5, height: 1.5, color: cs.onSurface),
                code: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 12.5,
                  color: cs.onSurface,
                  backgroundColor: g.codeBg,
                ),
                codeblockDecoration: BoxDecoration(
                  color: g.codeBg,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.4)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAlertCard(
    BuildContext context,
    String text,
    Color bg,
    Color fg,
    IconData icon,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: fg),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              maxLines: 6,
              style: TextStyle(fontSize: 12.5, color: context.cs.onSurface),
            ),
          ),
        ],
      ),
    );
  }

  String _summarizeArgs(Map<String, dynamic>? args) {
    if (args == null || args.isEmpty) return '';
    for (final key in ['CommandLine', 'Path', 'focus', 'query', 'Description', 'toolSummary']) {
      if (args[key] != null) return '$key: ${args[key]}';
    }
    return args.entries.take(2).map((e) => '${e.key}: ${e.value}').join(' | ');
  }
}
