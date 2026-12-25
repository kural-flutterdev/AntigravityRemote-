import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/remote_models.dart';
import '../services/remote_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/command_composer.dart';

class _ScreenQualityPreset {
  final String id;
  final String menuLabel;
  final int fps;
  final int width;
  final int quality;

  const _ScreenQualityPreset({
    required this.id,
    required this.menuLabel,
    required this.fps,
    required this.width,
    required this.quality,
  });
}

const List<_ScreenQualityPreset> _kQualityPresets = [
  _ScreenQualityPreset(
    id: 'eco',
    menuLabel: 'Eco (2 FPS • 720w)',
    fps: 2,
    width: 720,
    quality: 50,
  ),
  _ScreenQualityPreset(
    id: 'bal',
    menuLabel: 'Balanced (4 FPS • 960w)',
    fps: 4,
    width: 960,
    quality: 65,
  ),
  _ScreenQualityPreset(
    id: 'hd',
    menuLabel: 'Fluid HD (8 FPS • 1280w)',
    fps: 8,
    width: 1280,
    quality: 80,
  ),
  _ScreenQualityPreset(
    id: 'uhd',
    menuLabel: 'Sharp Monitor (6 FPS • 1600w)',
    fps: 6,
    width: 1600,
    quality: 85,
  ),
];

String _activeQualityPresetId(RemoteController c) {
  if (c.screenWidth >= 1500) return 'uhd';
  if (c.screenFps <= 2) return 'eco';
  if (c.screenFps >= 8 || c.screenWidth >= 1200) return 'hd';
  return 'bal';
}

void _applyQualityPreset(RemoteController c, String presetId) {
  for (final preset in _kQualityPresets) {
    if (preset.id == presetId) {
      c.updateScreenConfig(
        fps: preset.fps,
        width: preset.width,
        quality: preset.quality,
      );
      return;
    }
  }
}

/// Manages a single decoded [MemoryImage] per incoming frame so the embedded
/// preview and fullscreen Secondary Monitor share the same cache entries
/// without conflicting evictions.
class ScreenFrameImageCache {
  MemoryImage? _currentImage;
  MemoryImage? _previousImage;
  Uint8List? _currentBytes;

  void sync(ScreenFrame? frame) {
    if (frame == null) {
      clear();
      return;
    }
    if (identical(frame.jpegBytes, _currentBytes)) return;
    final stale = _previousImage;
    _previousImage = _currentImage;
    _currentBytes = frame.jpegBytes;
    _currentImage = MemoryImage(frame.jpegBytes);
    stale?.evict();
  }

  ImageProvider? resolve(ScreenFrame? frame) {
    if (frame == null) return null;
    if (!identical(frame.jpegBytes, _currentBytes) || _currentImage == null) {
      sync(frame);
    }
    return _currentImage;
  }

  void clear() {
    _previousImage?.evict();
    _currentImage?.evict();
    _previousImage = null;
    _currentImage = null;
    _currentBytes = null;
  }
}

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
  final _imageCache = ScreenFrameImageCache();

  @override
  void initState() {
    super.initState();
    widget.controller.screenFrameListenable.addListener(_onFrameChanged);
    _imageCache.sync(widget.controller.latestScreenFrame);
    if (widget.isVisible && !_userPaused) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.controller.setScreenWatch(true);
      });
    }
  }

  @override
  void didUpdateWidget(covariant ScreenWatchScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.screenFrameListenable.removeListener(_onFrameChanged);
      widget.controller.screenFrameListenable.addListener(_onFrameChanged);
      _imageCache.clear();
      _imageCache.sync(widget.controller.latestScreenFrame);
    }
    if (widget.isVisible != oldWidget.isVisible) {
      final shouldWatch = widget.isVisible && !_userPaused;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.controller.setScreenWatch(shouldWatch);
      });
    }
  }

  void _onFrameChanged() {
    _imageCache.sync(widget.controller.latestScreenFrame);
  }

  void _togglePaused() {
    setState(() => _userPaused = !_userPaused);
    widget.controller.setScreenWatch(!_userPaused && widget.isVisible);
  }

  Future<void> _openSecondaryMonitor() async {
    if (!widget.controller.allowScreenWatch) return;
    await Navigator.of(context).push<void>(
      PageRouteBuilder<void>(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 220),
        reverseTransitionDuration: const Duration(milliseconds: 200),
        pageBuilder: (_, _, _) => SecondaryMonitorScreen(
          controller: widget.controller,
          imageCache: _imageCache,
          isPaused: _userPaused,
          onTogglePause: _togglePaused,
        ),
        transitionsBuilder: (_, animation, _, child) => FadeTransition(
          opacity: animation,
          child: child,
        ),
      ),
    );
  }

  @override
  void dispose() {
    widget.controller.screenFrameListenable.removeListener(_onFrameChanged);
    _imageCache.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final cs = context.cs;
    final g = context.google;

    return Column(
      children: [
        // Stream toolbar (only rebuilds when stream settings/permission change)
        Expanded(
          child: ListenableBuilder(
            listenable: c,
            builder: (context, _) {
              final fpsPreset = _activeQualityPresetId(c);
              return Column(
                children: [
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
                            initialValue: fpsPreset,
                            onSelected: (preset) => _applyQualityPreset(c, preset),
                            itemBuilder: (_) => [
                              for (final preset in _kQualityPresets)
                                PopupMenuItem(
                                  value: preset.id,
                                  child: Text(preset.menuLabel),
                                ),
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
                          const SizedBox(width: 8),
                          ActionChip(
                            key: const Key('secondary_monitor_chip'),
                            avatar: Icon(
                              Icons.stay_current_landscape_rounded,
                              size: 16,
                              color: c.allowScreenWatch ? cs.primary : cs.onSurfaceVariant,
                            ),
                            label: const Text('Secondary Monitor', style: TextStyle(fontSize: 12)),
                            tooltip: 'Full screen landscape secondary monitor mode',
                            visualDensity: VisualDensity.compact,
                            onPressed: c.allowScreenWatch ? _openSecondaryMonitor : null,
                          ),
                          const SizedBox(width: 4),
                          IconButton.filledTonal(
                            icon: Icon(
                              _userPaused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                            ),
                            tooltip: _userPaused ? 'Resume live stream' : 'Pause live stream',
                            onPressed: _togglePaused,
                          ),
                        ],
                      ),
                    ),
                  ),

                  // Live frame viewport (isolated ValueListenableBuilder for 4-8 FPS frames)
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
                                Positioned.fill(
                                  child: _ScreenStreamViewport(
                                    controller: c,
                                    imageCache: _imageCache,
                                    isPaused: _userPaused,
                                    isVisible: widget.isVisible,
                                    onResumePressed: _togglePaused,
                                  ),
                                ),
                                Positioned(
                                  left: 10,
                                  top: 10,
                                  right: 10,
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Flexible(
                                        child: ValueListenableBuilder<ScreenFrame?>(
                                          valueListenable: c.screenFrameListenable,
                                          builder: (context, frame, _) {
                                            if (frame == null) return const SizedBox.shrink();
                                            return _StreamStatsPill(
                                              frame: frame,
                                              measuredFps: c.measuredFps,
                                              dotColor: _userPaused ? g.yellow : g.green,
                                              isPaused: _userPaused,
                                            );
                                          },
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Tooltip(
                                        message: 'Secondary Monitor (Landscape Full Screen)',
                                        child: Material(
                                          color: Colors.black.withValues(alpha: 0.68),
                                          borderRadius: BorderRadius.circular(999),
                                          child: InkWell(
                                            key: const Key('secondary_monitor_button'),
                                            borderRadius: BorderRadius.circular(999),
                                            onTap: _openSecondaryMonitor,
                                            child: const Padding(
                                              padding: EdgeInsets.all(7),
                                              child: Icon(
                                                Icons.fullscreen_rounded,
                                                size: 19,
                                                color: Colors.white,
                                              ),
                                            ),
                                          ),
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
              );
            },
          ),
        ),

        const SizedBox(height: 4),
        // Type commands while watching live PC screen
        CommandComposer(controller: c),
      ],
    );
  }
}

class SecondaryMonitorScreen extends StatefulWidget {
  final RemoteController controller;
  final bool isPaused;
  final VoidCallback onTogglePause;
  final ScreenFrameImageCache? imageCache;

  const SecondaryMonitorScreen({
    super.key,
    required this.controller,
    required this.isPaused,
    required this.onTogglePause,
    this.imageCache,
  });

  @override
  State<SecondaryMonitorScreen> createState() => _SecondaryMonitorScreenState();
}

class _SecondaryMonitorScreenState extends State<SecondaryMonitorScreen> {
  late final ScreenFrameImageCache _imageCache;
  late final bool _ownsImageCache;
  late bool _isPaused;
  late bool _hadActiveSession;
  final TransformationController _transformController = TransformationController();
  bool _hudVisible = true;
  bool _isZoomed = false;
  BoxFit _fitMode = BoxFit.contain;
  Timer? _hudTimer;
  Offset? _doubleTapPosition;

  @override
  void initState() {
    super.initState();
    _isPaused = widget.isPaused;
    _hadActiveSession = widget.controller.hasActiveSession;
    _ownsImageCache = widget.imageCache == null;
    _imageCache = widget.imageCache ?? ScreenFrameImageCache();
    _transformController.addListener(_onTransformChanged);
    widget.controller.addListener(_onControllerChanged);

    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    _scheduleHudHide();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    if (_hadActiveSession && !widget.controller.hasActiveSession) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).maybePop();
      });
      return;
    }
    _hadActiveSession = widget.controller.hasActiveSession;
    setState(() {});
  }

  void _onTransformChanged() {
    final zoomed = (_transformController.value.getMaxScaleOnAxis() - 1.0).abs() > 0.05;
    if (zoomed != _isZoomed && mounted) {
      setState(() => _isZoomed = zoomed);
    }
  }

  void _scheduleHudHide() {
    _hudTimer?.cancel();
    if (!widget.controller.allowScreenWatch) return;
    _hudTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && _hudVisible) {
        setState(() => _hudVisible = false);
      }
    });
  }

  void _toggleHud() {
    setState(() => _hudVisible = !_hudVisible);
    if (_hudVisible) {
      _scheduleHudHide();
    } else {
      _hudTimer?.cancel();
    }
  }

  void _resetZoom() {
    _transformController.value = Matrix4.identity();
    _scheduleHudHide();
  }

  void _handleDoubleTap() {
    if (_isZoomed) {
      _resetZoom();
      return;
    }
    final pos = _doubleTapPosition;
    if (pos == null) return;
    const scale = 2.2;
    final dx = -pos.dx * (scale - 1.0);
    final dy = -pos.dy * (scale - 1.0);
    _transformController.value = Matrix4.diagonal3Values(scale, scale, 1.0)
      ..setTranslationRaw(dx, dy, 0.0);
    if (_hudVisible) _scheduleHudHide();
  }

  void _handleTogglePause() {
    widget.onTogglePause();
    setState(() => _isPaused = !_isPaused);
    _scheduleHudHide();
  }

  Future<void> _openQuickPrompt() async {
    _hudTimer?.cancel();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CommandComposer(
                controller: widget.controller,
                onCommandSent: () => Navigator.of(ctx).pop(),
              ),
            ],
          ),
        ),
      ),
    );
    if (mounted && _hudVisible) {
      _scheduleHudHide();
    }
  }

  @override
  void dispose() {
    _hudTimer?.cancel();
    widget.controller.removeListener(_onControllerChanged);
    _transformController.removeListener(_onTransformChanged);
    _transformController.dispose();
    if (_ownsImageCache) {
      _imageCache.clear();
    }
    SystemChrome.setPreferredOrientations(const []);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final g = context.google;
    final showHud = _hudVisible || !c.allowScreenWatch;
    final activePreset = _activeQualityPresetId(c);

    return Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: false,
      body: Stack(
        children: [
          Positioned.fill(
            child: !c.allowScreenWatch
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'Screen Watch is disabled in your PC Bridge settings.\nEnable "Allow Live Screen Watch on Phone" on the PC dashboard.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white70),
                      ),
                    ),
                  )
                : GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: _toggleHud,
                    onDoubleTapDown: (details) => _doubleTapPosition = details.localPosition,
                    onDoubleTap: _handleDoubleTap,
                    child: _ScreenStreamViewport(
                      controller: c,
                      imageCache: _imageCache,
                      isPaused: _isPaused,
                      isVisible: true,
                      fit: _fitMode,
                      transformationController: _transformController,
                      onResumePressed: _handleTogglePause,
                    ),
                  ),
          ),

          // Auto-hiding Secondary Monitor OSD controls
          Positioned.fill(
            child: IgnorePointer(
              ignoring: !showHud,
              child: AnimatedOpacity(
                opacity: showHud ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 180),
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        // Top Monitor OSD bar (Exit + live telemetry + Pause)
                        Row(
                          children: [
                            _MonitorHudPill(
                              key: const Key('exit_secondary_monitor_button'),
                              icon: Icons.fullscreen_exit_rounded,
                              label: 'Exit',
                              onTap: () => Navigator.of(context).pop(),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: ValueListenableBuilder<ScreenFrame?>(
                                  valueListenable: c.screenFrameListenable,
                                  builder: (_, frame, _) {
                                    if (frame == null) return const SizedBox.shrink();
                                    return _StreamStatsPill(
                                      frame: frame,
                                      measuredFps: c.measuredFps,
                                      dotColor: _isPaused ? g.yellow : g.green,
                                      isPaused: _isPaused,
                                    );
                                  },
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            _MonitorHudPill(
                              icon: _isPaused
                                  ? Icons.play_arrow_rounded
                                  : Icons.pause_rounded,
                              label: _isPaused ? 'Resume' : 'Pause',
                              onTap: _handleTogglePause,
                            ),
                          ],
                        ),

                        // Bottom Monitor OSD row (target, quality, fit, zoom + quick prompt)
                        if (c.allowScreenWatch)
                          Row(
                            children: [
                              Expanded(
                                child: SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    children: [
                                      _MonitorHudPill(
                                        icon: Icons.web_asset_rounded,
                                        label: 'Window',
                                        selected: c.screenTarget == 'antigravity',
                                        onTap: () {
                                          c.updateScreenConfig(target: 'antigravity');
                                          _scheduleHudHide();
                                        },
                                      ),
                                      const SizedBox(width: 6),
                                      _MonitorHudPill(
                                        icon: Icons.desktop_windows_outlined,
                                        label: 'Desktop',
                                        selected: c.screenTarget == 'desktop',
                                        onTap: () {
                                          c.updateScreenConfig(target: 'desktop');
                                          _scheduleHudHide();
                                        },
                                      ),
                                      const SizedBox(width: 6),
                                      PopupMenuButton<String>(
                                        initialValue: activePreset,
                                        onOpened: () => _hudTimer?.cancel(),
                                        onCanceled: _scheduleHudHide,
                                        onSelected: (preset) {
                                          _applyQualityPreset(c, preset);
                                          _scheduleHudHide();
                                        },
                                        itemBuilder: (_) => [
                                          for (final preset in _kQualityPresets)
                                            PopupMenuItem(
                                              value: preset.id,
                                              child: Text(preset.menuLabel),
                                            ),
                                        ],
                                        child: _MonitorHudPill(
                                          icon: Icons.speed_rounded,
                                          label: '${c.screenFps} fps • ${c.screenWidth}w',
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      _MonitorHudPill(
                                        key: const Key('monitor_fit_toggle_button'),
                                        icon: _fitMode == BoxFit.contain
                                            ? Icons.fit_screen_rounded
                                            : Icons.aspect_ratio_rounded,
                                        label: _fitMode == BoxFit.contain ? 'Fit' : 'Fill',
                                        selected: _fitMode == BoxFit.cover,
                                        onTap: () {
                                          setState(() {
                                            _fitMode = _fitMode == BoxFit.contain
                                                ? BoxFit.cover
                                                : BoxFit.contain;
                                          });
                                          _scheduleHudHide();
                                        },
                                      ),
                                      if (_isZoomed) ...[
                                        const SizedBox(width: 6),
                                        _MonitorHudPill(
                                          icon: Icons.zoom_out_map_rounded,
                                          label: 'Reset zoom',
                                          onTap: _resetZoom,
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              _MonitorHudPill(
                                key: const Key('monitor_quick_prompt_button'),
                                icon: Icons.chat_bubble_outline_rounded,
                                label: 'Prompt',
                                onTap: _openQuickPrompt,
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ScreenStreamViewport extends StatelessWidget {
  final RemoteController controller;
  final ScreenFrameImageCache imageCache;
  final bool isPaused;
  final bool isVisible;
  final BoxFit fit;
  final TransformationController? transformationController;
  final VoidCallback? onResumePressed;

  const _ScreenStreamViewport({
    required this.controller,
    required this.imageCache,
    required this.isPaused,
    required this.isVisible,
    this.fit = BoxFit.contain,
    this.transformationController,
    this.onResumePressed,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ScreenFrame?>(
      valueListenable: controller.screenFrameListenable,
      builder: (context, frame, _) {
        final provider = imageCache.resolve(frame);
        if (frame != null && provider != null) {
          return LayoutBuilder(
            builder: (context, constraints) {
              return RepaintBoundary(
                child: InteractiveViewer(
                  transformationController: transformationController,
                  minScale: 0.8,
                  maxScale: 4.0,
                  child: SizedBox(
                    width: constraints.maxWidth,
                    height: constraints.maxHeight,
                    child: Image(
                      image: provider,
                      gaplessPlayback: true,
                      fit: fit,
                      errorBuilder: (_, _, _) => const Center(
                        child: Text(
                          'Dropped corrupted frame — waiting for next...',
                          style: TextStyle(color: Colors.white70, fontSize: 12),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          );
        }

        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isPaused) ...[
                const Icon(Icons.pause_circle_outline_rounded, size: 36, color: Colors.white70),
                const SizedBox(height: 10),
                const Text(
                  'Live stream paused',
                  style: TextStyle(color: Colors.white70, fontSize: 13),
                ),
                if (onResumePressed != null) ...[
                  const SizedBox(height: 10),
                  FilledButton.tonalIcon(
                    onPressed: onResumePressed,
                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                    label: const Text('Resume stream'),
                  ),
                ],
              ] else ...[
                if (isVisible)
                  const CircularProgressIndicator()
                else
                  const Icon(Icons.cast_outlined, size: 32, color: Colors.white54),
                const SizedBox(height: 12),
                Text(
                  isVisible
                      ? 'Connecting live Antigravity display stream...'
                      : 'Open Screen tab to stream display',
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _StreamStatsPill extends StatelessWidget {
  final ScreenFrame frame;
  final double measuredFps;
  final Color dotColor;
  final bool isPaused;

  const _StreamStatsPill({
    required this.frame,
    required this.measuredFps,
    required this.dotColor,
    this.isPaused = false,
  });

  @override
  Widget build(BuildContext context) {
    final prefix = isPaused ? 'PAUSED • ' : '';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.68),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.fiber_manual_record, size: 9, color: dotColor),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              '$prefix${frame.windowTitle} • ${frame.width}x${frame.height} • ${measuredFps.toStringAsFixed(1)} fps • ${(frame.jpegBytes.length / 1024).toStringAsFixed(0)} KB',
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
    );
  }
}

class _MonitorHudPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  const _MonitorHudPill({
    super.key,
    required this.icon,
    required this.label,
    this.selected = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final bg = selected
        ? cs.primaryContainer.withValues(alpha: 0.92)
        : Colors.black.withValues(alpha: 0.72);
    final fg = selected ? cs.onPrimaryContainer : Colors.white;
    final border = selected
        ? cs.primary.withValues(alpha: 0.6)
        : Colors.white.withValues(alpha: 0.22);

    final child = Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border, width: 0.9),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: fg),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
        ],
      ),
    );

    if (onTap == null) return child;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: child,
      ),
    );
  }
}
