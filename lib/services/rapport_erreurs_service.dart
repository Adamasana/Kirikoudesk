import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Petite boîte d'envoi locale : les rapports restent sur disque jusqu'à ce
/// que Django confirme leur réception.
class RapportErreursService {
  static const String _baseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://127.0.0.1:8000/api/desktop',
  );
  static bool _envoiEnCours = false;

  static Future<File> _fichier() async {
    final dir = await getApplicationSupportDirectory();
    return File(p.join(dir.path, 'kirikoubf-error-outbox.json'));
  }

  static Future<void> ajouter(Map<String, Object?> rapport) async {
    try {
      final file = await _fichier();
      final liste = await _lire(file);
      final key =
          '${rapport['type']}|${rapport['service']}|${rapport['message']}';
      if (liste.any((e) => e['_key'] == key)) return;
      liste.add({...rapport, '_key': key});
      await file.writeAsString(jsonEncode(liste), flush: true);
      await transmettre();
    } catch (_) {
      // La télémétrie ne doit jamais interrompre l'application.
    }
  }

  static Future<List<Map<String, dynamic>>> _lire(File file) async {
    if (!await file.exists()) return [];
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is List) {
        return decoded
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
    } catch (_) {}
    return [];
  }

  static Future<void> transmettre() async {
    if (_envoiEnCours) return;
    _envoiEnCours = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('auth_token');
      if (token == null || token.isEmpty) return;
      final file = await _fichier();
      final pending = await _lire(file);
      final restants = <Map<String, dynamic>>[];
      final batch = pending.take(20).toList();
      restants.addAll(pending.skip(batch.length));
      for (final item in batch) {
        try {
          final response = await http
              .post(
                Uri.parse('$_baseUrl/rapports-erreurs/'),
                headers: {
                  'Content-Type': 'application/json',
                  'Authorization': 'Token $token',
                },
                body: jsonEncode({
                  'type': item['type'],
                  'service': item['service'],
                  'message': item['message'],
                  'pile': item['pile'] ?? '',
                  'date_erreur': item['date_utc'],
                }),
              )
              .timeout(const Duration(seconds: 12));
          if (response.statusCode < 200 || response.statusCode >= 300) {
            restants.add(item);
          }
        } catch (_) {
          restants.add(item);
        }
      }
      await file.writeAsString(jsonEncode(restants), flush: true);
    } catch (_) {
      // Reprise au prochain démarrage ou à la prochaine erreur.
    } finally {
      _envoiEnCours = false;
    }
  }

  /// Retourne seulement quand Django confirme que Telegram a accepté le
  /// message dans le canal. En cas de délai ou d'échec, l'appelant conserve
  /// la commande locale.
  static Future<void> envoyerEtAttendreCanal({
    required String type,
    required String service,
    required String message,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('auth_token');
    if (token == null || token.isEmpty) {
      throw StateError('Session absente; rapport Telegram non envoyé.');
    }
    final headers = {
      'Content-Type': 'application/json',
      'Authorization': 'Token $token',
    };
    final response = await http
        .post(
          Uri.parse('$_baseUrl/rapports-erreurs/'),
          headers: headers,
          body: jsonEncode({
            'type': type,
            'service': service,
            'message': message,
            'pile': '',
            'date_erreur': DateTime.now().toUtc().toIso8601String(),
          }),
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException(
        'Django n’a pas accepté le rapport Telegram (${response.statusCode}).',
      );
    }
    final decoded = jsonDecode(response.body);
    final rapportId = decoded is Map ? decoded['rapport_id'] : null;
    if (rapportId is! num) {
      throw const FormatException(
        'Référence Telegram invalide retournée par Django.',
      );
    }

    for (var tentative = 0; tentative < 30; tentative++) {
      await Future<void>.delayed(const Duration(seconds: 1));
      final statusResponse = await http
          .get(
            Uri.parse('$_baseUrl/rapports-erreurs/${rapportId.toInt()}/'),
            headers: headers,
          )
          .timeout(const Duration(seconds: 10));
      if (statusResponse.statusCode < 200 || statusResponse.statusCode >= 300) {
        throw HttpException(
          'Impossible de vérifier la livraison Telegram (${statusResponse.statusCode}).',
        );
      }
      final statusData = jsonDecode(statusResponse.body);
      if (statusData is Map && statusData['envoye_canal'] == true) return;
    }
    throw TimeoutException(
      'Telegram n’a pas confirmé la réception du rapport dans le délai prévu.',
    );
  }
}
