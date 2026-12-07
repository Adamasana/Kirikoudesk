class LigneApprovisionnement {
  final int id;
  final String numero;
  final String identifiant;
  final String produit;
  final String couleur;
  final String pointure;
  final int quantite;
  final int valeurRevient;
  final int valeurVente;
  final int marge;

  const LigneApprovisionnement({
    required this.id,
    required this.numero,
    required this.identifiant,
    required this.produit,
    required this.couleur,
    required this.pointure,
    required this.quantite,
    required this.valeurRevient,
    required this.valeurVente,
    required this.marge,
  });

  factory LigneApprovisionnement.fromMap(Map<String, dynamic> map) =>
      LigneApprovisionnement(
        id: _toInt(map['id']),
        numero: map['numero']?.toString() ?? '',
        identifiant: map['identifiant']?.toString() ?? '',
        produit: map['produit']?.toString() ?? '',
        couleur: map['couleur']?.toString() ?? '',
        pointure: map['pointure']?.toString() ?? '',
        quantite: _toInt(map['quantite']),
        valeurRevient: _toInt(map['valeur_revient']),
        valeurVente: _toInt(map['valeur_vente']),
        marge: _toInt(map['marge']),
      );
}

class ApprovisionnementStock {
  final int id;
  final int pointDeVenteId;
  final String pointDeVente;
  final String? utilisateur;
  final int quantite;
  final int totalRevient;
  final int totalVente;
  final int marge;
  final String statut;
  final DateTime date;
  final List<LigneApprovisionnement> lignes;

  const ApprovisionnementStock({
    required this.id,
    required this.pointDeVenteId,
    required this.pointDeVente,
    required this.utilisateur,
    required this.quantite,
    required this.totalRevient,
    required this.totalVente,
    required this.marge,
    required this.statut,
    required this.date,
    required this.lignes,
  });

  factory ApprovisionnementStock.fromMap(Map<String, dynamic> map) {
    final lignes = map['lignes'];
    return ApprovisionnementStock(
      id: _toInt(map['id']),
      pointDeVenteId: _toInt(map['point_de_vente_id']),
      pointDeVente: map['point_de_vente']?.toString() ?? '',
      utilisateur: map['user']?.toString(),
      quantite: _toInt(map['quantite']),
      totalRevient: _toInt(map['total_revient']),
      totalVente: _toInt(map['total_vente']),
      marge: _toInt(map['marge']),
      statut: map['statut']?.toString() ?? 'caisse',
      date: DateTime.tryParse(map['date']?.toString() ?? '') ?? DateTime.now(),
      lignes: lignes is List
          ? lignes
                .whereType<Map>()
                .map(
                  (line) => LigneApprovisionnement.fromMap(
                    Map<String, dynamic>.from(line),
                  ),
                )
                .toList()
          : const [],
    );
  }
}

int _toInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}
