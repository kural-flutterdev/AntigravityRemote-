import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;

class BridgeApiException implements Exception {
  final String message;
  final int? statusCode;

  BridgeApiException(this.message, [this.statusCode]);

  @override
  String toString() => message;
}

class BridgeApiClient {
  final http.Client _client;

  BridgeApiClient({http.Client? client}) : _client = client ?? http.Client();

  static String normalizeBaseUrl(String rawHostOrUrl, {int defaultPort = 8787}) {
    var v = rawHostOrUrl.trim();
    if (v.isEmpty) return 'http://127.0.0.1:$defaultPort';
    if (!v.startsWith('http://') && !v.startsWith('https://')) {
      v = 'http://$v';
    }
    final uri = Uri.parse(v);
    final port = uri.hasPort ? uri.port : defaultPort;
    return '${uri.scheme}://${uri.host}:$port';
  }

  Future<String> pickReachableBaseUrl(List<String> hostIps, int port) async {
    final candidates = hostIps
        .map((ip) => normalizeBaseUrl(ip, defaultPort: port))
        .toSet()
        .toList();
    final loopback = 'http://127.0.0.1:$port';
    if (candidates.isEmpty) {
      return loopback;
    }

    Future<String?> probeFirst(List<String> urls) async {
      final completer = Completer<String?>();
      var remaining = urls.length;
      for (final base in urls) {
        checkHealth(base).then((health) {
          if (!completer.isCompleted &&
              health['ok'] == true &&
              (health['service'] == null ||
                  health['service'] == 'antigravity-remote')) {
            completer.complete(base);
          }
        }).catchError((_) {}).whenComplete(() {
          remaining -= 1;
          if (remaining == 0 && !completer.isCompleted) {
            completer.complete(null);
          }
        });
      }
      return completer.future.timeout(
        const Duration(seconds: 4),
        onTimeout: () => null,
      );
    }

    final reachableLan = await probeFirst(candidates);
    if (reachableLan != null) return reachableLan;

    // Fallback to USB ADB reverse tunnel if LAN candidates are unreachable
    if (!candidates.contains(loopback)) {
      try {
        final health = await checkHealth(loopback);
        if (health['ok'] == true &&
            (health['service'] == null ||
                health['service'] == 'antigravity-remote')) {
          return loopback;
        }
      } catch (_) {}
    }
    return candidates.first;
  }

  Future<Map<String, dynamic>> checkHealth(String baseUrl) async {
    final uri = Uri.parse('$baseUrl/api/health');
    final res = await _client.get(uri).timeout(const Duration(seconds: 3));
    return _decodeResponse(res);
  }

  Future<Map<String, dynamic>> pair(
    String baseUrl, {
    String? pin,
    String? pairingSecret,
    required String deviceName,
    required String platform,
  }) async {
    final uri = Uri.parse('$baseUrl/api/pair');
    try {
      final res = await _client
          .post(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              if (pin != null && pin.isNotEmpty) 'pin': pin,
              if (pairingSecret != null && pairingSecret.isNotEmpty)
                'pairingSecret': pairingSecret,
              'deviceName': deviceName,
              'platform': platform,
            }),
          )
          .timeout(const Duration(seconds: 6));
      return _decodeResponse(res);
    } on BridgeApiException {
      rethrow;
    } on TimeoutException {
      throw BridgeApiException(
        'Timed out connecting to $baseUrl. Ensure PC & phone share Wi-Fi (or USB ADB) and firewall allows port ${uri.port}.',
      );
    } catch (e) {
      throw BridgeApiException(
        'Could not reach $baseUrl ($e). Check Wi-Fi, Windows Firewall, or USB ADB.',
      );
    }
  }

  Future<Map<String, dynamic>> getJson(
    String baseUrl,
    String token,
    String path, {
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final uri = Uri.parse('$baseUrl$path');
    final res = await _client.get(uri, headers: {
      'Authorization': 'Bearer $token',
    }).timeout(timeout);
    return _decodeResponse(res);
  }

  Future<Uint8List> getBytes(String baseUrl, String token, String path) async {
    final uri = Uri.parse('$baseUrl$path');
    final res = await _client.get(uri, headers: {
      'Authorization': 'Bearer $token',
    }).timeout(const Duration(seconds: 12));
    if (res.statusCode >= 400) {
      throw BridgeApiException('HTTP ${res.statusCode}', res.statusCode);
    }
    return res.bodyBytes;
  }

  Future<Map<String, dynamic>> postJson(
    String baseUrl,
    String token,
    String path,
    Map<String, dynamic> body,
  ) async {
    final uri = Uri.parse('$baseUrl$path');
    final res = await _client
        .post(
          uri,
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json',
          },
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 25));
    return _decodeResponse(res);
  }

  Future<Map<String, dynamic>> patchJson(
    String baseUrl,
    String token,
    String path,
    Map<String, dynamic> body,
  ) async {
    final uri = Uri.parse('$baseUrl$path');
    final res = await _client
        .patch(
          uri,
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json',
          },
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 12));
    return _decodeResponse(res);
  }

  Future<Map<String, dynamic>> deleteJson(String baseUrl, String token, String path) async {
    final uri = Uri.parse('$baseUrl$path');
    final res = await _client.delete(uri, headers: {
      'Authorization': 'Bearer $token',
    }).timeout(const Duration(seconds: 12));
    return _decodeResponse(res);
  }

  Map<String, dynamic> _decodeResponse(http.Response res) {
    Map<String, dynamic> data = {};
    if (res.body.isNotEmpty) {
      try {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) {
          data = decoded;
        }
      } catch (_) {}
    }
    if (res.statusCode >= 400) {
      throw BridgeApiException(
        data['error']?.toString() ?? 'Request failed (${res.statusCode})',
        res.statusCode,
      );
    }
    return data;
  }

  void dispose() {
    _client.close();
  }
}
