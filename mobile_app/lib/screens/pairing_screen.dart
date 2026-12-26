import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../models/remote_models.dart';
import '../services/remote_controller.dart';
import '../theme/app_theme.dart';
import 'qr_scanner_screen.dart';

class PairingScreen extends StatefulWidget {
  final RemoteController controller;

  const PairingScreen({super.key, required this.controller});

  @override
  State<PairingScreen> createState() => _PairingScreenState();
}

class _PairingScreenState extends State<PairingScreen> {
  final _hostController = TextEditingController();
  final _pinController = TextEditingController();
  final _deviceNameController = TextEditingController(
    text: kIsWeb ? 'Browser Remote' : 'My Phone',
  );
  bool _pairing = false;
  bool _checkingUsb = false;

  @override
  void initState() {
    super.initState();
    if (kIsWeb && Uri.base.host.isNotEmpty) {
      final scheme = Uri.base.scheme == 'https' ? 'https' : 'http';
      final port = Uri.base.hasPort
          ? Uri.base.port
          : (scheme == 'https' ? 443 : 80);
      _hostController.text = '$scheme://${Uri.base.host}:$port';
    }
  }

  @override
  void dispose() {
    _hostController.dispose();
    _pinController.dispose();
    _deviceNameController.dispose();
    super.dispose();
  }

  String get _deviceName => _deviceNameController.text.trim().isEmpty
      ? (kIsWeb ? 'Browser Remote' : 'Mobile Remote')
      : _deviceNameController.text.trim();

  Future<void> _pairManual() async {
    final host = _hostController.text.trim();
    final pin = _pinController.text.trim();
    if (host.isEmpty || pin.isEmpty) {
      _showMessage('Enter both PC host IP/URL and the 6-digit Pairing PIN.');
      return;
    }
    setState(() => _pairing = true);
    try {
      await widget.controller.pairWithHost(
        baseUrl: host,
        pin: pin,
        deviceName: _deviceName,
      );
    } catch (e) {
      if (mounted) _showMessage(e.toString());
    } finally {
      if (mounted) setState(() => _pairing = false);
    }
  }

  Future<void> _scanQr() async {
    final payload = await Navigator.of(context).push<QrPairingPayload>(
      MaterialPageRoute(builder: (_) => const QrScannerScreen()),
    );
    if (payload == null || !mounted) return;
    setState(() => _pairing = true);
    try {
      await widget.controller.pairWithQrPayload(payload, _deviceName);
    } catch (e) {
      if (mounted) _showMessage(e.toString());
    } finally {
      if (mounted) setState(() => _pairing = false);
    }
  }

  Future<String?> _promptForPin({
    required String title,
    required String endpointLabel,
    required IconData icon,
  }) {
    return showDialog<String>(
      context: context,
      builder: (_) => _PinPairDialog(
        title: title,
        endpointLabel: endpointLabel,
        icon: icon,
      ),
    );
  }

  Future<void> _connectUsbAdb() async {
    const usbBaseUrl = 'http://127.0.0.1:8787';
    _hostController.text = '127.0.0.1:8787';
    setState(() => _checkingUsb = true);
    var reachable = false;
    String hostName = 'USB ADB PC';
    try {
      final health = await widget.controller.api.checkHealth(usbBaseUrl);
      if (health['ok'] == true &&
          (health['service'] == null ||
              health['service'] == 'antigravity-remote')) {
        reachable = true;
        final name = health['deviceName']?.toString().trim();
        if (name != null && name.isNotEmpty) hostName = name;
      }
    } catch (_) {
      reachable = false;
    } finally {
      if (mounted) setState(() => _checkingUsb = false);
    }

    if (!mounted) return;
    if (!reachable) {
      _showMessage(
        'USB tunnel not detected at 127.0.0.1:8787. Enable USB Debugging and run Easy Connect (or adb reverse tcp:8787 tcp:8787) on your PC.',
        isError: false,
      );
      return;
    }

    final pin = await _promptForPin(
      title: 'Pair with $hostName',
      endpointLabel: '127.0.0.1:8787 (USB ADB)',
      icon: Icons.usb_rounded,
    );
    if (pin == null || pin.isEmpty || !mounted) return;
    setState(() => _pairing = true);
    try {
      await widget.controller.pairWithHost(
        baseUrl: usbBaseUrl,
        pin: pin,
        deviceName: _deviceName,
      );
    } catch (e) {
      if (mounted) _showMessage(e.toString());
    } finally {
      if (mounted) setState(() => _pairing = false);
    }
  }

  Future<void> _pairDiscovered(DiscoveredHost host) async {
    final pin = await _promptForPin(
      title: 'Pair with ${host.name}',
      endpointLabel: '${host.primaryHost}:${host.port}',
      icon: Icons.desktop_windows_outlined,
    );
    if (pin == null || pin.isEmpty || !mounted) return;
    setState(() => _pairing = true);
    try {
      final url = await widget.controller.api.pickReachableBaseUrl(host.hosts, host.port);
      await widget.controller.pairWithHost(
        baseUrl: url,
        pin: pin,
        deviceName: _deviceName,
      );
    } catch (e) {
      if (mounted) _showMessage(e.toString());
    } finally {
      if (mounted) setState(() => _pairing = false);
    }
  }

  void _showMessage(String msg, {bool isError = true}) {
    final cs = context.cs;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          backgroundColor: isError ? cs.errorContainer : cs.inverseSurface,
          content: Text(
            msg,
            style: TextStyle(
              color: isError ? cs.onErrorContainer : cs.onInverseSurface,
            ),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final cs = context.cs;
        final g = context.google;
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final discovered = c.discoveredHosts;
        final saved = c.savedHosts;

        return Scaffold(
      appBar: AppBar(
        toolbarHeight: 64,
        titleSpacing: 16,
        title: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                color: cs.surfaceContainer,
                borderRadius: BorderRadius.circular(11),
              ),
              child: Image.asset('assets/antigravity_logo.png'),
            ),
            const SizedBox(width: 12),
            Text(
              'Antigravity Remote',
              style: TextStyle(
                fontWeight: FontWeight.w500,
                fontSize: 19,
                letterSpacing: -0.2,
                color: cs.onSurface,
              ),
            ),
          ],
        ),
        actions: [
          if (!kIsWeb)
            IconButton(
              icon: const Icon(Icons.radar_rounded),
              tooltip: 'Scan LAN for PCs',
              onPressed: c.refreshLanDiscovery,
            ),
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: IconButton(
              icon: Icon(isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
              tooltip: isDark ? 'Light theme' : 'Dark theme',
              onPressed: () => c.toggleDarkMode(isDark),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          if (c.revocationNotice != null) ...[
            Container(
              margin: const EdgeInsets.only(bottom: 14),
              padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
              decoration: BoxDecoration(
                color: cs.errorContainer,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Row(
                children: [
                  Icon(Icons.link_off_rounded, color: cs.onErrorContainer),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      c.revocationNotice!,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: cs.onErrorContainer,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.close_rounded, color: cs.onErrorContainer, size: 19),
                    tooltip: 'Dismiss',
                    onPressed: c.clearRevocationNotice,
                  ),
                ],
              ),
            ),
          ],
          // Google Material You hero card
          Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: cs.surfaceContainer,
              borderRadius: BorderRadius.circular(28),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  decoration: BoxDecoration(
                    color: cs.surface,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const GoogleFourDotMark(size: 6, spacing: 4),
                      const SizedBox(width: 8),
                      Text(
                        kIsWeb ? 'Browser Remote' : 'Antigravity Bridge',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Connect to Antigravity PC',
                  style: TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.w500,
                    letterSpacing: -0.4,
                    color: cs.onSurface,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  kIsWeb
                      ? 'Your PC URL is pre-filled below. Enter the 6-digit Pairing PIN shown in Antigravity Remote Bridge to connect.'
                      : 'Watch live agent execution, inspect desktop frames, manage project workspaces, and dispatch commands directly from your phone.',
                  style: TextStyle(
                    fontSize: 13.5,
                    color: cs.onSurfaceVariant,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: (_pairing || _checkingUsb) ? null : _scanQr,
                        icon: _pairing
                            ? const SizedBox(
                                width: 17,
                                height: 17,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : Icon(
                                kIsWeb ? Icons.paste_rounded : Icons.qr_code_scanner_rounded,
                                size: 19,
                              ),
                        label: Text(
                          _pairing
                              ? 'Connecting...'
                              : (kIsWeb ? 'Paste QR JSON' : 'Scan Host QR'),
                        ),
                      ),
                    ),
                    if (!kIsWeb) ...[
                      const SizedBox(width: 10),
                      FilledButton.tonalIcon(
                        onPressed: (_pairing || _checkingUsb) ? null : _connectUsbAdb,
                        icon: _checkingUsb
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.usb_rounded, size: 19),
                        label: Text(_checkingUsb ? 'Checking...' : 'USB ADB'),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),

          if (!kIsWeb) ...[
            const SizedBox(height: 24),
            const _SectionLabel('Discovered on Wi-Fi'),
            const SizedBox(height: 10),
            if (discovered.isNotEmpty)
              for (final d in discovered)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Card(
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                      leading: CircleAvatar(
                        backgroundColor: d.sidecarConnected ? g.greenContainer : g.yellowContainer,
                        child: Icon(
                          Icons.desktop_windows_outlined,
                          color: d.sidecarConnected ? g.green : g.yellow,
                        ),
                      ),
                      title: Text(
                        d.name,
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                      ),
                      subtitle: Text(
                        '${d.hosts.join(", ")}:${d.port} • ${d.sidecarConnected ? "IDE Ready" : "Local Mode"}',
                        style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                      ),
                      trailing: FilledButton.tonal(
                        onPressed: _pairing ? null : () => _pairDiscovered(d),
                        child: const Text('Pair'),
                      ),
                    ),
                  ),
                )
            else
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: cs.outlineVariant.withValues(alpha: 0.45),
                    width: 0.8,
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.wifi_find_rounded, size: 20, color: cs.onSurfaceVariant),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'No PC found on Wi-Fi yet',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: cs.onSurface,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'Ensure Easy Connect or Antigravity is running on the same Wi-Fi, allow ports 8787/8788 in Windows Firewall, or tap Scan Host QR.',
                            style: TextStyle(
                              fontSize: 12,
                              color: cs.onSurfaceVariant,
                              height: 1.4,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onPressed: c.refreshLanDiscovery,
                            icon: const Icon(Icons.refresh_rounded, size: 16),
                            label: const Text('Scan again'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],

          if (saved.isNotEmpty) ...[
            const SizedBox(height: 24),
            const _SectionLabel('Paired workstations'),
            const SizedBox(height: 10),
            for (final h in saved)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Card(
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    leading: CircleAvatar(
                      backgroundColor: cs.primaryContainer,
                      child: Icon(Icons.verified_user_outlined, color: cs.onPrimaryContainer),
                    ),
                    title: Text(
                      h.name,
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                    ),
                    subtitle: Text(
                      h.baseUrl,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11.5,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: Icon(Icons.delete_outline, color: g.red),
                          tooltip: 'Remove saved host',
                          onPressed: () => c.removeSavedHost(h.id),
                        ),
                        FilledButton(
                          onPressed: _pairing ? null : () => c.connectToSavedHost(h),
                          child: const Text('Open'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],

          const SizedBox(height: 24),
          const _SectionLabel('Manual host pairing'),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: cs.surfaceContainerLow,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: cs.outlineVariant.withValues(alpha: 0.45),
                width: 0.8,
              ),
            ),
            child: Column(
              children: [
                TextField(
                  controller: _deviceNameController,
                  decoration: const InputDecoration(
                    labelText: 'This Device Name',
                    prefixIcon: Icon(Icons.smartphone_outlined),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _hostController,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: 'PC Host IP / URL (e.g. 127.0.0.1:8787)',
                    prefixIcon: Icon(Icons.lan_outlined),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _pinController,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) {
                    if (!_pairing) _pairManual();
                  },
                  maxLength: 6,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.w600,
                    letterSpacing: 3,
                  ),
                  decoration: const InputDecoration(
                    labelText: '6-digit Pairing PIN',
                    prefixIcon: Icon(Icons.pin_outlined),
                    counterText: '',
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _pairing ? null : _pairManual,
                    child: _pairing
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Pair & Connect'),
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

class _PinPairDialog extends StatefulWidget {
  final String title;
  final String endpointLabel;
  final IconData icon;

  const _PinPairDialog({
    required this.title,
    required this.endpointLabel,
    required this.icon,
  });

  @override
  State<_PinPairDialog> createState() => _PinPairDialogState();
}

class _PinPairDialogState extends State<_PinPairDialog> {
  final _pinCtrl = TextEditingController();

  @override
  void dispose() {
    _pinCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return AlertDialog(
      icon: Icon(widget.icon),
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Endpoint: ${widget.endpointLabel}',
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 12,
              color: cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _pinCtrl,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.done,
            maxLength: 6,
            autofocus: true,
            textAlign: TextAlign.center,
            onSubmitted: (val) => Navigator.pop(context, val.trim()),
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 22,
              fontWeight: FontWeight.w700,
              letterSpacing: 6,
            ),
            decoration: const InputDecoration(
              labelText: '6-digit Pairing PIN',
              counterText: '',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _pinCtrl.text.trim()),
          child: const Text('Connect'),
        ),
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  final String text;

  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: context.cs.onSurfaceVariant,
          letterSpacing: 0.1,
        ),
      ),
    );
  }
}
