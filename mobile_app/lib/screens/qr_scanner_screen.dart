import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../models/remote_models.dart';
import '../theme/app_theme.dart';

class QrScannerScreen extends StatefulWidget {
  const QrScannerScreen({super.key});

  @override
  State<QrScannerScreen> createState() => _QrScannerScreenState();
}

class _QrScannerScreenState extends State<QrScannerScreen> {
  final _pasteController = TextEditingController();
  bool _handled = false;
  bool _torchOn = false;
  bool _manualPasteMode = false;
  MobileScannerController? _scanner;

  bool get _cameraSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  void initState() {
    super.initState();
    if (_cameraSupported) {
      _scanner = MobileScannerController(
        detectionSpeed: DetectionSpeed.noDuplicates,
        formats: const [BarcodeFormat.qrCode],
      );
    }
  }

  @override
  void dispose() {
    _pasteController.dispose();
    _scanner?.dispose();
    super.dispose();
  }

  void _tryFinish(String raw) {
    if (_handled) return;
    final parsed = QrPairingPayload.tryParse(raw);
    if (parsed == null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Not an Antigravity Remote pairing QR code.'),
          ),
        );
      return;
    }
    _handled = true;
    Navigator.of(context).pop(parsed);
  }

  Widget _buildPasteView(BuildContext context, {bool showCameraOption = false}) {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _cameraSupported
                ? 'Paste the pairing JSON payload copied from the Remote Bridge dashboard:'
                : 'Camera QR scanning is available on Android/iOS. Paste pairing JSON payload below:',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _pasteController,
            maxLines: 5,
            decoration: const InputDecoration(
              hintText: '{"service":"antigravity-remote",...}',
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              FilledButton(
                onPressed: () => _tryFinish(_pasteController.text),
                child: const Text('Pair with Payload'),
              ),
              if (showCameraOption) ...[
                const SizedBox(width: 10),
                TextButton.icon(
                  onPressed: () => setState(() => _manualPasteMode = false),
                  icon: const Icon(Icons.qr_code_scanner_rounded),
                  label: const Text('Use Camera'),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final useCamera = _cameraSupported && !_manualPasteMode && _scanner != null;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Scan Host Pairing QR'),
        actions: [
          if (_cameraSupported)
            IconButton(
              icon: Icon(
                _manualPasteMode ? Icons.qr_code_scanner_rounded : Icons.paste_rounded,
              ),
              tooltip: _manualPasteMode ? 'Use camera scanner' : 'Paste QR JSON payload',
              onPressed: () => setState(() => _manualPasteMode = !_manualPasteMode),
            ),
          if (useCamera)
            IconButton(
              icon: Icon(_torchOn ? Icons.flash_on_rounded : Icons.flash_off_rounded),
              onPressed: () {
                _scanner!.toggleTorch();
                setState(() => _torchOn = !_torchOn);
              },
            ),
        ],
      ),
      body: useCamera
          ? Stack(
              children: [
                MobileScanner(
                  controller: _scanner,
                  tapToFocus: true,
                  errorBuilder: (context, error) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.videocam_off_outlined,
                              size: 48,
                              color: cs.error,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              error.errorCode == MobileScannerErrorCode.permissionDenied
                                  ? 'Camera permission is required to scan the host QR code.'
                                  : 'Unable to start camera (${error.errorCode.name}).',
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 16),
                            Wrap(
                              spacing: 10,
                              runSpacing: 8,
                              alignment: WrapAlignment.center,
                              children: [
                                FilledButton.tonalIcon(
                                  onPressed: () => _scanner?.start(),
                                  icon: const Icon(Icons.refresh_rounded),
                                  label: const Text('Retry Camera'),
                                ),
                                FilledButton.icon(
                                  onPressed: () => setState(() => _manualPasteMode = true),
                                  icon: const Icon(Icons.paste_rounded),
                                  label: const Text('Paste JSON'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                  onDetect: (capture) {
                    for (final barcode in capture.barcodes) {
                      final raw = barcode.rawValue;
                      if (raw != null && raw.isNotEmpty) {
                        _tryFinish(raw);
                        break;
                      }
                    }
                  },
                ),
                Center(
                  child: IgnorePointer(
                    child: Container(
                      width: 244,
                      height: 244,
                      decoration: BoxDecoration(
                        border: Border.all(color: cs.primary, width: 3),
                        borderRadius: BorderRadius.circular(28),
                      ),
                    ),
                  ),
                ),
                Align(
                  alignment: Alignment.bottomCenter,
                  child: Container(
                    width: double.infinity,
                    color: Colors.black87,
                    padding: const EdgeInsets.all(18),
                    child: const Text(
                      'Point camera at the QR code in Antigravity Desktop > Remote Bridge',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white),
                    ),
                  ),
                ),
              ],
            )
          : _buildPasteView(context, showCameraOption: _cameraSupported),
    );
  }
}
