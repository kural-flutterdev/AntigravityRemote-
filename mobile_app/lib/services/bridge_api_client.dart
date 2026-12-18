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
    if (candidates.isEmpty) {
      return 'http://127.0.0.1:$port';
    }
    final completer = Completer<String>();
    var remaining = candidates.length;
    for (final base in candidates) {
      checkHealth(base).then((health) {
        if (!completer.isCompleted && health['ok'] == true) {
          completer.complete(base);
        }
      }).catchError((_) {}).whenComplete(() {
        remaining -= 1;
        if (remaining == 0 && !completer.isCompleted) {
          completer.complete(candidates.first);
        }
      });
    }
    return completer.future.timeout(
      const Duration(seconds: 4),
      onTimeout: () => candidates.first,
    );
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
