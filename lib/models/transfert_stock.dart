class UniteTransfert {
  final int id;
  final int sousProduitId;
  final String numero;
  final String identifiant;
  final String produit;
  final String couleur;
  final String pointure;
  final int quantiteEnvoyee;
  final int quantiteRecue;

  const UniteTransfert({
    required this.id,
    required this.sousProduitId,
    required this.numero,
    required this.identifiant,
    required this.produit,
    required this.couleur,
    required this.pointure,
    required this.quantiteEnvoyee,
    required this.quantiteRecue,
  });

  factory UniteTransfert.fromMap(Map<String, dynamic> map) {
    return UniteTransfert(
      id: _toInt(map['id']),
      sousProduitId: _toInt(map['sous_produit_id']),
      numero: map['numero_sous_produit']?.toString() ?? '',
      identifiant: map['identifiant']?.toString() ?? '',
      produit: map['produit']?.toString() ?? '',
      couleur: map['couleur']?.toString() ?? '',
      pointure: map['pointure']?.toString() ?? '',
      quantiteEnvoyee: _toInt(map['quantite_envoyee']),
      quantiteRecue: _toInt(map['quantite_recue']),
    );
  }
}

class TransfertStock {
  final String id;
  final int pointDeVenteDepartId;
  final String pointDeVenteDepart;
  final int pointDeVenteDestinationId;
  final String pointDeVenteDestination;
  final String initiePar;
  final String? initieParTelephone;
  final String? receptionnePar;
  final String? receptionneParTelephone;
  final String statut;
  final DateTime dateCreation;
  final DateTime? dateDemandeConfirmation;
  final DateTime? dateConfirmationEcart;
  final DateTime? dateReception;
  final List<UniteTransfert> unites;
  final bool peutConfirmerEcart;
  final bool peutReceptionner;
  final bool peutAnnuler;

  const TransfertStock({
    required this.id,
    required this.pointDeVenteDepartId,
    required this.pointDeVenteDepart,
    required this.pointDeVenteDestinationId,
    required this.pointDeVenteDestination,
    required this.initiePar,
    required this.initieParTelephone,
    required this.receptionnePar,
    required this.receptionneParTelephone,
    required this.statut,
    required this.dateCreation,
    required this.dateDemandeConfirmation,
    required this.dateConfirmationEcart,
    required this.dateReception,
    required this.unites,
    required this.peutConfirmerEcart,
    required this.peutReceptionner,
    required this.peutAnnuler,
  });

  factory TransfertStock.fromMap(Map<String, dynamic> map) {
    final unitesJson = map['unites'];
    return TransfertStock(
      id: map['id']?.toString() ?? '',
      pointDeVenteDepartId: _toInt(map['point_de_vente_depart_id']),
      pointDeVenteDepart: map['point_de_vente_depart']?.toString() ?? '',
      pointDeVenteDestinationId: _toInt(map['point_de_vente_destination_id']),
      pointDeVenteDestination:
          map['point_de_vente_destination']?.toString() ?? '',
      initiePar: map['initie_par']?.toString() ?? '',
      initieParTelephone: map['initie_par_telephone']?.toString(),
      receptionnePar: map['receptionne_par']?.toString(),
      receptionneParTelephone: map['receptionne_par_telephone']?.toString(),
      statut: map['statut']?.toString() ?? 'en_cours',
      dateCreation: _toDate(map['date_creation']) ?? DateTime.now(),
      dateDemandeConfirmation: _toDate(map['date_demande_confirmation']),
      dateConfirmationEcart: _toDate(map['date_confirmation_ecart']),
      dateReception: _toDate(map['date_reception']),
      unites: unitesJson is List
          ? unitesJson
                .whereType<Map>()
                .map(
                  (e) => UniteTransfert.fromMap(Map<String, dynamic>.from(e)),
                )
                .toList()
          : const [],
      peutConfirmerEcart: map['peut_confirmer_ecart'] == true,
      peutReceptionner: map['peut_receptionner'] == true,
      peutAnnuler: map['peut_annuler'] == true,
    );
  }

  int get totalEnvoye =>
      unites.fold(0, (total, unite) => total + unite.quantiteEnvoyee);
  int get totalRecu =>
      unites.fold(0, (total, unite) => total + unite.quantiteRecue);
  bool get avecEcart =>
      unites.any((unite) => unite.quantiteEnvoyee != unite.quantiteRecue);
}

int _toInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

DateTime? _toDate(dynamic value) {
  if (value == null) return null;
  return DateTime.tryParse(value.toString());
}
