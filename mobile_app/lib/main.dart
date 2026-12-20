import 'package:flutter/material.dart';
import 'screens/home_shell.dart';
import 'screens/pairing_screen.dart';
import 'services/remote_controller.dart';
import 'theme/app_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AntigravityRemoteApp());
}

class AntigravityRemoteApp extends StatefulWidget {
  final RemoteController? controller;

  const AntigravityRemoteApp({super.key, this.controller});

  @override
  State<AntigravityRemoteApp> createState() => _AntigravityRemoteAppState();
}

class _AntigravityRemoteAppState extends State<AntigravityRemoteApp> {
  late final RemoteController _controller;
  late final bool _ownsController;
  late ThemeMode _themeMode;
  late bool _hasActiveSession;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? RemoteController();
    _themeMode = _controller.themeMode;
    _hasActiveSession = _controller.hasActiveSession;
    _controller.addListener(_onControllerChanged);
    _controller.init();
  }

  void _onControllerChanged() {
    final nextTheme = _controller.themeMode;
    final nextHasSession = _controller.hasActiveSession;
    if (nextTheme != _themeMode || nextHasSession != _hasActiveSession) {
      setState(() {
        _themeMode = nextTheme;
        _hasActiveSession = nextHasSession;
      });
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Antigravity Remote',
      debugShowCheckedModeBanner: false,
      themeMode: _themeMode,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      home: _hasActiveSession
          ? HomeShell(controller: _controller)
          : PairingScreen(controller: _controller),
    );
  }
}
