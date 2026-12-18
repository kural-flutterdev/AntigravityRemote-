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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Not an Antigravity Remote pairing QR code.'),
        ),
      );
      return;
    }
    _handled = true;
    Navigator.of(context).pop(parsed);
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Scan Host Pairing QR'),
        actions: [
          if (_scanner != null)
            IconButton(
              icon: Icon(_torchOn ? Icons.flash_on_rounded : Icons.flash_off_rounded),
              onPressed: () {
                _scanner!.toggleTorch();
                setState(() => _torchOn = !_torchOn);
              },
            ),
        ],
      ),
      body: _cameraSupported
          ? Stack(
              children: [
                MobileScanner(
                  controller: _scanner,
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
                  child: Container(
                    width: 244,
                    height: 244,
                    decoration: BoxDecoration(
                      border: Border.all(color: cs.primary, width: 3),
                      borderRadius: BorderRadius.circular(28),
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
          : Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Camera QR scanning is available on Android/iOS. Paste pairing JSON payload below:',
                    style: TextStyle(fontWeight: FontWeight.w600),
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
                  FilledButton(
                    onPressed: () => _tryFinish(_pasteController.text),
                    child: const Text('Pair with Payload'),
                  ),
                ],
              ),
            ),
    );
  }
}
