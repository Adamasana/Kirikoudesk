import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../../models/session.dart';
import '../session_expiree.dart';
import '../journal_erreurs.dart';
import 'dart:async';

class ApiClient {
  // ============================================================
  // URL DE L'API
  // ============================================================

  // DEVELOPPEMENT :
  // http://127.0.0.1:8000/api/desktop
  //
  // PRODUCTION :
  // https://kirikoubf.fondationaic.org/api/desktop
  //
  // En production, l'URL est fournie lors de la compilation
  // avec :
  //
  // flutter build windows --release
  // --dart-define=API_BASE_URL=https://kirikoubf.fondationaic.org/api/desktop
  //
  // Si API_BASE_URL n'est pas fourni, l'application utilise
  // automatiquement l'URL locale de développement.

  static const String baseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://kirikoubf.com/api/desktop',
  );

  final http.Client _client;

  ApiClient({http.Client? client}) : _client = client ?? http.Client();

  // ============================================================
  // CONSTRUIRE URL
  // ============================================================

  Uri _url(String chemin) {
    return Uri.parse('$baseUrl$chemin');
  }

  // ============================================================
  // OBTENIR TOKEN
  // ============================================================

  Future<String?> _obtenirToken() async {
    final sessionEnMemoire = Session.sessionEnMemoire;
    if (sessionEnMemoire != null && sessionEnMemoire.token.isNotEmpty) {
      return sessionEnMemoire.token;
    }
    try {
      final preferences = await SharedPreferences.getInstance().timeout(
        const Duration(seconds: 5),
      );
      final value = preferences.get('auth_token');
      final token = value is String ? value : null;
      if (token == null || token.isEmpty) return null;
      return token;
    } catch (_) {
      // Une préférence illisible ne doit pas empêcher l'écran de connexion
      // d'envoyer une nouvelle authentification sans ancien jeton.
      return null;
    }
  }

  // ============================================================
  // HEADERS
  // ============================================================

  Future<Map<String, String>> _headers(String? token) async {
    final tokenEffectif = token ?? await _obtenirToken();

    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    };

    if (tokenEffectif != null && tokenEffectif.isNotEmpty) {
      headers['Authorization'] = 'Token $tokenEffectif';
    }

    return headers;
  }

  // ============================================================
  // GET
  // ============================================================

  Future<Map<String, dynamic>> get(String chemin, {String? token}) async {
    try {
      final url = _url(chemin);
      final headers = await _headers(token);
      final reponse = await _client
          .get(url, headers: headers)
          .timeout(const Duration(seconds: 20));
      return await _traiterReponse(
        reponse,
        sessionAuthentifiee: headers.containsKey('Authorization'),
      );
    } catch (e, st) {
      unawaited(
        JournalErreurs.enregistrer(
          type: 'api',
          service: 'GET $chemin',
          erreur: e,
          stackTrace: st,
        ),
      );
      rethrow;
    }
  }

  // ============================================================
  // NOUVEAUX PRODUITS
  // ============================================================

  /// Récupère les produits dont l'ID est supérieur
  /// au dernier ID déjà synchronisé localement.
  ///
  /// API :
  /// GET /produits/nouveaux/?dernier_id=ID
  ///
  /// Retour attendu :
  /// {
  ///   "success": true,
  ///   "produits": [...],
  ///   "dernier_id": 25,
  ///   "nombre": 3
  /// }

  Future<Map<String, dynamic>> obtenirNouveauxProduits({
    required int dernierId,
    String? token,
  }) async {
    return get('/produits/nouveaux/?dernier_id=$dernierId', token: token);
  }

  // ============================================================
  // NOUVEAUX SOUS-PRODUITS ET STOCKS
  // ============================================================

  /// Récupère les sous-produits dont l'ID est supérieur
  /// au dernier ID déjà synchronisé localement.
  ///
  /// Récupère les stocks liés aux nouveaux sous-produits ainsi que les
  /// nouveaux stocks de sous-produits déjà connus localement.
  ///
  /// API :
  /// GET /sous-produits/nouveaux/?dernier_id=ID&dernier_stock_id=ID
  ///
  /// Retour attendu :
  /// {
  ///   "success": true,
  ///   "sous_produits": [...],
  ///   "stocks": [...],
  ///   "dernier_id": 50,
  ///   "nombre_sous_produits": 5,
  ///   "nombre_stocks": 8
  /// }

  Future<Map<String, dynamic>> obtenirNouveauxSousProduits({
    required int dernierId,
    required int dernierStockId,
    String? token,
  }) async {
    return get(
      '/sous-produits/nouveaux/?dernier_id=$dernierId&dernier_stock_id=$dernierStockId',
      token: token,
    );
  }

  // ============================================================
  // POST
  // ============================================================

  Future<Map<String, dynamic>> post(
    String chemin, {
    Map<String, dynamic>? donnees,
    String? token,
  }) async {
    try {
      final url = _url(chemin);
      final headers = await _headers(token);
      final body = donnees == null ? null : jsonEncode(donnees);
      final reponse = await _client
          .post(url, headers: headers, body: body)
          .timeout(const Duration(seconds: 20));
      return await _traiterReponse(
        reponse,
        sessionAuthentifiee: headers.containsKey('Authorization'),
      );
    } catch (e, st) {
      unawaited(
        JournalErreurs.enregistrer(
          type: 'api',
          service: 'POST $chemin',
          erreur: e,
          stackTrace: st,
        ),
      );
      rethrow;
    }
  }

  // ============================================================
  // TRAITER REPONSE
  // ============================================================

  Future<Map<String, dynamic>> _traiterReponse(
    http.Response reponse, {
    required bool sessionAuthentifiee,
  }) async {
    dynamic donnees;

    // ----------------------------------------------------------
    // DECODER LE JSON
    // ----------------------------------------------------------

    if (reponse.body.isNotEmpty) {
      try {
        donnees = jsonDecode(reponse.body);
      } catch (_) {
        final chemin = reponse.request?.url.path;
        if (reponse.statusCode == 404) {
          final endpoint = chemin == null ? '' : ' ($chemin)';
          throw ApiException(
            'Route API introuvable (404)$endpoint. Vérifie que le serveur connecté contient cette API et que API_BASE_URL pointe vers le bon environnement.',
            reponse.statusCode,
            data: null,
          );
        }
        throw ApiException(
          'Le serveur a renvoyé une réponse non JSON (${reponse.statusCode}). Vérifie l’adresse de l’API et le déploiement du serveur.',
          reponse.statusCode,
          data: null,
        );
      }
    }

    // ----------------------------------------------------------
    // REPONSE REUSSIE
    // ----------------------------------------------------------

    if (reponse.statusCode >= 200 && reponse.statusCode < 300) {
      if (donnees is Map<String, dynamic>) {
        return donnees;
      }

      return <String, dynamic>{'success': true, 'data': donnees};
    }

    if (reponse.statusCode == 401 && sessionAuthentifiee) {
      await SessionExpiree.signaler();
    }

    // ----------------------------------------------------------
    // REPONSE EN ERREUR
    // ----------------------------------------------------------

    String message = 'Erreur serveur (${reponse.statusCode}).';

    if (donnees is Map<String, dynamic>) {
      final erreur =
          donnees['detail'] ??
          donnees['error'] ??
          donnees['message'] ??
          donnees['errors'];

      if (erreur != null) {
        if (erreur is Map || erreur is List) {
          try {
            const encoder = JsonEncoder.withIndent('  ');

            message = encoder.convert(erreur);
          } catch (_) {
            message = erreur.toString();
          }
        } else {
          message = erreur.toString();
        }
      } else {
        try {
          const encoder = JsonEncoder.withIndent('  ');

          message = encoder.convert(donnees);
        } catch (_) {
          message = donnees.toString();
        }
      }
    } else if (reponse.body.isNotEmpty) {
      message = reponse.body;
    }

    // ----------------------------------------------------------
    // CONSERVER LA REPONSE COMPLETE DU SERVEUR
    // ----------------------------------------------------------

    throw ApiException(message, reponse.statusCode, data: donnees);
  }

  // ============================================================
  // VALIDER INVENTAIRE
  // ============================================================

  Future<Map<String, dynamic>> validerInventaire({
    required int pointVenteId,
    required List<Map<String, dynamic>> scans,
    required String typeInventaire,
    String? token,
  }) async {
    // Vérifier le type d'inventaire.
    if (typeInventaire != 'total' && typeInventaire != 'partiel') {
      throw ArgumentError('Le type d’inventaire doit être total ou partiel.');
    }

    return post(
      '/valider_inventaire/',
      token: token,
      donnees: {
        'point_vente_id': pointVenteId,
        'type_inventaire': typeInventaire,
        'scans': scans,
      },
    );
  }

  // ============================================================
  // FERMER
  // ============================================================

  void fermer() {
    _client.close();
  }
}

// ================================================================
// API EXCEPTION
// ================================================================

class ApiException implements Exception {
  final String message;
  final int statusCode;

  /// Réponse complète du serveur.
  ///
  /// Permet notamment au service de synchronisation
  /// de lire :
  ///
  ///     code
  ///     identifiant
  ///     stock_disponible
  ///     stock_restant
  ///
  /// en cas d'erreur serveur.

  final dynamic data;

  const ApiException(this.message, this.statusCode, {this.data});

  @override
  String toString() {
    return 'ApiException($statusCode): $message';
  }
}
