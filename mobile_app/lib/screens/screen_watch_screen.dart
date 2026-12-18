import 'package:flutter/material.dart';
import '../services/remote_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/command_composer.dart';

class ScreenWatchScreen extends StatefulWidget {
  final RemoteController controller;
  final bool isVisible;

  const ScreenWatchScreen({
    super.key,
    required this.controller,
    required this.isVisible,
  });

  @override
  State<ScreenWatchScreen> createState() => _ScreenWatchScreenState();
}

class _ScreenWatchScreenState extends State<ScreenWatchScreen> {
  bool _userPaused = false;

  @override
  void initState() {
    super.initState();
    if (widget.isVisible && !_userPaused) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        widget.controller.setScreenWatch(true);
      });
    }
  }

  @override
  void didUpdateWidget(covariant ScreenWatchScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isVisible != oldWidget.isVisible) {
      widget.controller.setScreenWatch(widget.isVisible && !_userPaused);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final cs = context.cs;
    final g = context.google;
    final frame = c.latestScreenFrame;

    return Column(
      children: [
        // Stream toolbar
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                FilterChip(
                  label: const Text('Antigravity Window', style: TextStyle(fontSize: 12)),
                  selected: c.screenTarget == 'antigravity',
                  onSelected: (_) => c.updateScreenConfig(target: 'antigravity'),
                  visualDensity: VisualDensity.compact,
                ),
                const SizedBox(width: 8),
                FilterChip(
                  label: const Text('Full Desktop', style: TextStyle(fontSize: 12)),
                  selected: c.screenTarget == 'desktop',
                  onSelected: (_) => c.updateScreenConfig(target: 'desktop'),
                  visualDensity: VisualDensity.compact,
                ),
                const SizedBox(width: 8),
                PopupMenuButton<String>(
                  initialValue: '${c.screenFps}',
                  onSelected: (preset) {
                    if (preset == 'eco') {
                      c.updateScreenConfig(fps: 2, width: 720, quality: 50);
                    } else if (preset == 'bal') {
                      c.updateScreenConfig(fps: 4, width: 960, quality: 65);
                    } else if (preset == 'hd') {
                      c.updateScreenConfig(fps: 8, width: 1280, quality: 80);
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'eco', child: Text('Eco (2 FPS • 720p)')),
                    PopupMenuItem(value: 'bal', child: Text('Balanced (4 FPS • 960p)')),
                    PopupMenuItem(value: 'hd', child: Text('Fluid HD (8 FPS • 1280p)')),
                  ],
                  child: Chip(
                    avatar: Icon(Icons.speed_rounded, size: 16, color: cs.primary),
                    label: Text(
                      '${c.screenFps} fps • ${c.screenWidth}w',
                      style: const TextStyle(fontSize: 12),
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
                const SizedBox(width: 4),
                IconButton.filledTonal(
                  icon: Icon(
                    _userPaused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                  ),
                  tooltip: _userPaused ? 'Resume live stream' : 'Pause live stream',
                  onPressed: () {
                    setState(() => _userPaused = !_userPaused);
                    c.setScreenWatch(!_userPaused && widget.isVisible);
                  },
                ),
              ],
            ),
          ),
        ),

        // Live frame viewport
        Expanded(
          child: !c.allowScreenWatch
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'Screen Watch is disabled in your PC Bridge settings.\nEnable "Allow Live Screen Watch on Phone" on the PC dashboard.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
                  ),
                )
              : Container(
                  width: double.infinity,
                  margin: const EdgeInsets.symmetric(horizontal: 12),
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: Colors.black,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Stack(
                    children: [
                      if (frame != null)
                        Positioned.fill(
                          child: InteractiveViewer(
                            minScale: 0.8,
                            maxScale: 4.0,
                            child: Center(
                              child: Image.memory(
                                frame.jpegBytes,
                                gaplessPlayback: true,
                                fit: BoxFit.contain,
                              ),
                            ),
                          ),
                        )
                      else
                        Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (widget.isVisible)
                                const CircularProgressIndicator()
                              else
                                const Icon(Icons.cast_outlined, size: 32, color: Colors.white54),
                              const SizedBox(height: 12),
                              Text(
                                widget.isVisible
                                    ? 'Connecting live Antigravity display stream...'
                                    : 'Open Screen tab to stream display',
                                style: const TextStyle(color: Colors.white70, fontSize: 13),
                              ),
                            ],
                          ),
                        ),
                      if (frame != null)
                        Positioned(
                          left: 10,
                          top: 10,
                          right: 10,
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.68),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.fiber_manual_record, size: 9, color: g.green),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      '${frame.windowTitle} • ${frame.width}x${frame.height} • ${c.measuredFps.toStringAsFixed(1)} fps • ${(frame.jpegBytes.length / 1024).toStringAsFixed(0)} KB',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 10.5,
                                        fontFamily: 'monospace',
                                        color: Colors.white,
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
                ),
        ),

        const SizedBox(height: 4),
        // Type commands while watching live PC screen
        CommandComposer(controller: c),
      ],
    );
  }
}
