import 'dart:math';

import 'api/api_client.dart';
import '../models/transfert_stock.dart';

class TransfertStockService {
  final ApiClient _api;

  TransfertStockService({ApiClient? api}) : _api = api ?? ApiClient();

  Future<List<TransfertStock>> obtenirTransferts() async {
    final response = await _api.get('/transferts/');
    if (response['success'] != true || response['transferts'] is! List) {
      throw const TransfertStockException(
        'Le serveur a renvoyé une liste de transferts invalide.',
      );
    }
    return (response['transferts'] as List)
        .whereType<Map>()
        .map((e) => TransfertStock.fromMap(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<TransfertStock> obtenirDetail(String id) async {
    final response = await _api.get('/transferts/$id/');
    return _extraireTransfert(response);
  }

  Future<TransfertStock> creerTransfert({
    required int pointDeVenteDestinationId,
    required Map<String, int> quantitesParNumero,
    required String idempotencyId,
  }) async {
    final response = await _api.post(
      '/transferts/',
      donnees: {
        'id': idempotencyId,
        'point_de_vente_destination_id': pointDeVenteDestinationId,
        'unites': quantitesParNumero.entries
            .where((e) => e.value > 0)
            .map((e) => {'numero': e.key, 'quantite': e.value})
            .toList(),
      },
    );
    return _extraireTransfert(response);
  }

  Future<({TransfertStock transfert, bool confirmationRequise})>
  envoyerReception({
    required String transfertId,
    required Map<String, int> quantitesParNumero,
  }) async {
    final response = await _api.post(
      '/transferts/$transfertId/reception/',
      donnees: {
        'unites': quantitesParNumero.entries
            .where((e) => e.value > 0)
            .map((e) => {'numero': e.key, 'quantite': e.value})
            .toList(),
      },
    );
    return (
      transfert: _extraireTransfert(response),
      confirmationRequise: response['confirmation_requise'] == true,
    );
  }

  Future<TransfertStock> confirmerEcart(String id) async {
    final response = await _api.post('/transferts/$id/confirmer-ecart/');
    return _extraireTransfert(response);
  }

  Future<TransfertStock> finaliser(String id) async {
    final response = await _api.post('/transferts/$id/finaliser/');
    return _extraireTransfert(response);
  }

  Future<TransfertStock> annuler(String id) async {
    final response = await _api.post('/transferts/$id/annuler/');
    return _extraireTransfert(response);
  }

  String creerUuid() {
    final random = Random.secure();
    final octets = List<int>.generate(16, (_) => random.nextInt(256));
    octets[6] = (octets[6] & 0x0f) | 0x40;
    octets[8] = (octets[8] & 0x3f) | 0x80;
    final hex = octets.map((e) => e.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
        '${hex.substring(20)}';
  }

  TransfertStock _extraireTransfert(Map<String, dynamic> response) {
    final value = response['transfert'];
    if (response['success'] != true || value is! Map) {
      throw TransfertStockException(
        response['message']?.toString() ??
            'La réponse du transfert est invalide.',
      );
    }
    return TransfertStock.fromMap(Map<String, dynamic>.from(value));
  }

  void fermer() => _api.fermer();
}

class TransfertStockException implements Exception {
  final String message;
  const TransfertStockException(this.message);
  @override
  String toString() => message;
}
