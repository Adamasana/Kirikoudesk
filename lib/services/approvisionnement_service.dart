import 'dart:math';

import 'api/api_client.dart';
import '../models/approvisionnement.dart';

class ApprovisionnementService {
  final ApiClient _api;

  ApprovisionnementService({ApiClient? api}) : _api = api ?? ApiClient();

  Future<List<ApprovisionnementStock>> obtenirApprovisionnements() async {
    final response = await _api.get('/approvisionnements/');
    final items = response['approvisionnements'];
    if (response['success'] != true || items is! List) {
      throw const ApprovisionnementException(
        'Le serveur a renvoyé une liste d’approvisionnements invalide.',
      );
    }
    return items
        .whereType<Map>()
        .map(
          (item) =>
              ApprovisionnementStock.fromMap(Map<String, dynamic>.from(item)),
        )
        .toList();
  }

  Future<ApprovisionnementStock> creer({
    required String requestId,
    required Map<String, int> quantitesParNumero,
  }) async {
    final response = await _api.post(
      '/approvisionnements/',
      donnees: {
        'request_id': requestId,
        'unites': quantitesParNumero.entries
            .where((entry) => entry.value > 0)
            .map((entry) => {'numero': entry.key, 'quantite': entry.value})
            .toList(),
      },
    );
    final approvisionnement = response['approvisionnement'];
    if (response['success'] != true || approvisionnement is! Map) {
      throw ApprovisionnementException(
        response['message']?.toString() ??
            'Le serveur n’a pas confirmé l’approvisionnement.',
      );
    }
    return ApprovisionnementStock.fromMap(
      Map<String, dynamic>.from(approvisionnement),
    );
  }

  String creerUuid() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
        '${hex.substring(20)}';
  }

  void fermer() => _api.fermer();
}

class ApprovisionnementException implements Exception {
  final String message;
  const ApprovisionnementException(this.message);

  @override
  String toString() => message;
}
