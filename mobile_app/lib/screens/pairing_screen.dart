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
  final _deviceNameController = TextEditingController(text: 'My Phone');
  bool _pairing = false;

  @override
  void dispose() {
    _hostController.dispose();
    _pinController.dispose();
    _deviceNameController.dispose();
    super.dispose();
  }

  Future<void> _pairManual() async {
    final host = _hostController.text.trim();
    final pin = _pinController.text.trim();
    if (host.isEmpty || pin.isEmpty) {
      _showError('Enter both PC host IP/URL and the 6-digit Pairing PIN.');
      return;
    }
    setState(() => _pairing = true);
    try {
      await widget.controller.pairWithHost(
        baseUrl: host,
        pin: pin,
        deviceName: _deviceNameController.text.trim().isEmpty
            ? 'Mobile Remote'
            : _deviceNameController.text.trim(),
      );
    } catch (e) {
      if (mounted) _showError(e.toString());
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
      await widget.controller.pairWithQrPayload(
        payload,
        _deviceNameController.text.trim().isEmpty
            ? 'Mobile Remote'
            : _deviceNameController.text.trim(),
      );
    } catch (e) {
      if (mounted) _showError(e.toString());
    } finally {
      if (mounted) setState(() => _pairing = false);
    }
  }

  Future<void> _pairDiscovered(DiscoveredHost host) async {
    final cs = context.cs;
    final pinCtrl = TextEditingController();
    final pin = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.desktop_windows_outlined),
        title: Text('Pair with ${host.name}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Endpoint: ${host.primaryHost}:${host.port}',
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 12,
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: pinCtrl,
              keyboardType: TextInputType.number,
              maxLength: 6,
              autofocus: true,
              textAlign: TextAlign.center,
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
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, pinCtrl.text.trim()),
            child: const Text('Connect'),
          ),
        ],
      ),
    );
    if (pin == null || pin.isEmpty || !mounted) return;
    setState(() => _pairing = true);
    try {
      final url = await widget.controller.api.pickReachableBaseUrl(host.hosts, host.port);
      await widget.controller.pairWithHost(
        baseUrl: url,
        pin: pin,
        deviceName: _deviceNameController.text.trim().isEmpty
            ? 'Mobile Remote'
            : _deviceNameController.text.trim(),
      );
    } catch (e) {
      if (mounted) _showError(e.toString());
    } finally {
      if (mounted) setState(() => _pairing = false);
    }
  }

  void _showError(String msg) {
    final cs = context.cs;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: cs.errorContainer,
        content: Text(msg, style: TextStyle(color: cs.onErrorContainer)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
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
                        'Antigravity Bridge',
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
                  'Watch live agent execution, inspect desktop frames, manage project workspaces, and dispatch commands directly from your phone.',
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
                        onPressed: _pairing ? null : _scanQr,
                        icon: _pairing
                            ? const SizedBox(
                                width: 17,
                                height: 17,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.qr_code_scanner_rounded, size: 19),
                        label: Text(_pairing ? 'Connecting...' : 'Scan Host QR'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    FilledButton.tonalIcon(
                      onPressed: _pairing
                          ? null
                          : () {
                              _hostController.text = '127.0.0.1:8787';
                            },
                      icon: const Icon(Icons.usb_rounded, size: 19),
                      label: const Text('USB ADB'),
                    ),
                  ],
                ),
              ],
            ),
          ),

          if (discovered.isNotEmpty) ...[
            const SizedBox(height: 24),
            const _SectionLabel('Discovered on Wi-Fi'),
            const SizedBox(height: 10),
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
                      '${d.hosts.join(", ")}:${d.port} • ${d.sidecarConnected ? "Sidecar ready" : "Standalone"}',
                      style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                    ),
                    trailing: FilledButton.tonal(
                      onPressed: _pairing ? null : () => _pairDiscovered(d),
                      child: const Text('Pair'),
                    ),
                  ),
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
