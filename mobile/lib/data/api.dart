// Client de l'API EchoGuinée (même API que l'application web : /api/v1).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

class ApiException implements Exception {
  ApiException(this.status, this.message);
  final int status; // 0 = réseau injoignable
  final String message;

  /// Refus définitif du serveur (inutile de réessayer tel quel).
  bool get definitive => status >= 400 && status < 500 && status != 401 && status != 408 && status != 429;

  @override
  String toString() => message;
}

class Api {
  Api(this.base, {this.token, http.Client? client}) : _client = client ?? http.Client();

  final String base; // ex. http://192.168.1.10:3000
  final String? token;
  final http.Client _client;
  static const _timeout = Duration(seconds: 25);

  Uri _u(String path) => Uri.parse('${base.replaceAll(RegExp(r'/+$'), '')}/api/v1$path');

  Map<String, String> get _auth => token == null ? {} : {'Authorization': 'Bearer $token'};

  /// Appel réseau brut : erreurs réseau → status 0, réponses ≥ 400 → ApiException avec le message du serveur.
  Future<http.Response> _raw(Future<http.Response> Function() call) async {
    http.Response res;
    try {
      res = await call().timeout(_timeout);
    } on TimeoutException {
      throw ApiException(0, 'Le serveur ne répond pas.');
    } on SocketException {
      throw ApiException(0, 'Pas de connexion au serveur.');
    } on http.ClientException {
      throw ApiException(0, 'Pas de connexion au serveur.');
    } on HandshakeException {
      throw ApiException(0, 'Connexion sécurisée impossible avec ce serveur.');
    }
    if (res.statusCode >= 400) {
      final body = _json(res);
      final detail = body is Map && body['detail'] != null ? _detail(body['detail']) : 'Erreur ${res.statusCode}';
      throw ApiException(res.statusCode, detail);
    }
    return res;
  }

  static dynamic _json(http.Response res) {
    final text = utf8.decode(res.bodyBytes);
    try {
      return text.isEmpty ? null : jsonDecode(text);
    } on FormatException {
      return null;
    }
  }

  Future<dynamic> _handle(Future<http.Response> Function() call) async => _json(await _raw(call));

  static String _detail(dynamic d) {
    if (d is String) return d;
    if (d is List && d.isNotEmpty && d.first is Map && d.first['msg'] != null) return d.first['msg'].toString();
    return d.toString();
  }

  Future<dynamic> get(String path) => _handle(() => _client.get(_u(path), headers: _auth));

  Future<dynamic> send(String method, String path, Object? body) => _handle(() {
        final req = http.Request(method, _u(path))
          ..headers.addAll({..._auth, 'Content-Type': 'application/json'})
          ..body = jsonEncode(body ?? {});
        return _client.send(req).then(http.Response.fromStream);
      });

  /// Fichier binaire (image d'élicitation, audio du quiz). [path] peut commencer par /api/v1.
  Future<({List<int> bytes, String contentType})> bytes(String path) async {
    final rel = path.startsWith('/api/v1') ? path.substring(7) : path;
    final res = await _raw(() => _client.get(_u(rel), headers: _auth));
    return (bytes: res.bodyBytes, contentType: res.headers['content-type'] ?? '');
  }

  /// Envoi multipart d'un enregistrement (métadonnées JSON + WAV).
  Future<Map<String, dynamic>> uploadRecording(Map<String, dynamic> meta, String wavPath, {List<int>? verifiedBytes}) async {
    final body = await _handle(() async {
      final req = http.MultipartRequest('POST', _u('/recordings'))
        ..headers.addAll(_auth)
        ..fields['metadata'] = jsonEncode(meta)
        ..files.add(verifiedBytes == null
            ? await http.MultipartFile.fromPath('audio', wavPath, filename: '${meta['id']}.wav')
            : http.MultipartFile.fromBytes('audio', verifiedBytes, filename: '${meta['id']}.wav'));
      return _client.send(req).then(http.Response.fromStream);
    });
    return (body as Map).cast<String, dynamic>();
  }
}

const statusLabel = {
  'pending_annotation': 'À annoter',
  'annotated': 'À valider',
  'validated': 'Validé',
  'rejected': 'Rejeté',
  'withdrawn': 'Retiré',
};
