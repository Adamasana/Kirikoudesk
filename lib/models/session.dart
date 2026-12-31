import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

class Session {
  static Session? _sessionEnMemoire;
  static bool _sessionInvalidee = false;
  static bool _derniereSauvegardeLocaleReussie = true;

  static Session? get sessionEnMemoire => _sessionEnMemoire;

  static bool get derniereSauvegardeLocaleReussie =>
      _derniereSauvegardeLocaleReussie;

  static void effacerSessionEnMemoire() {
    _sessionEnMemoire = null;
    _sessionInvalidee = true;
    _derniereSauvegardeLocaleReussie = false;
  }

  /// ID du User Django.
  final int userId;

  /// ID local de la table utilisateur SQLite.
  final int utilisateurId;

  final String token;

  final String numero;

  final String username;
  final String email;

  final String prenom;
  final String nom;

  final String telephone;
  final String adresse;
  final String statut;
  final String post;

  final double points;

  final int? boutiqueId;
  final String boutiqueNom;
  final String boutiqueIdentifiant;

  final int? pointVenteId;
  final String ville;
  final String quartier;
  final String pointVenteTelephone;

  const Session({
    required this.userId,
    required this.utilisateurId,
    required this.token,
    required this.numero,
    required this.username,
    required this.email,
    required this.prenom,
    required this.nom,
    required this.telephone,
    required this.adresse,
    required this.statut,
    required this.post,
    required this.points,
    required this.boutiqueId,
    required this.boutiqueNom,
    required this.boutiqueIdentifiant,
    required this.pointVenteId,
    required this.ville,
    required this.quartier,
    this.pointVenteTelephone = '',
  });

  /// Construit une session à partir de la réponse Django.
  ///
  /// utilisateurIdLocal est l'ID de la ligne utilisateur
  /// créée dans SQLite après le login.
  factory Session.fromLoginResponse(
    String token,
    Map<String, dynamic> user, {
    required int utilisateurIdLocal,
  }) {
    final boutique = user['boutique'] is Map
        ? Map<String, dynamic>.from(user['boutique'] as Map)
        : <String, dynamic>{};

    final pointVente = boutique['point_de_vente'] is Map
        ? Map<String, dynamic>.from(boutique['point_de_vente'] as Map)
        : <String, dynamic>{};

    return Session(
      userId: _toInt(user['id']),
      utilisateurId: utilisateurIdLocal,
      token: token,
      numero: user['numero']?.toString() ?? '',
      username: user['username']?.toString() ?? '',
      email: user['email']?.toString() ?? '',
      prenom: user['first_name']?.toString() ?? '',
      nom: user['last_name']?.toString() ?? '',
      telephone: user['telephone']?.toString() ?? '',
      adresse: user['adresse']?.toString() ?? '',
      statut: user['statut']?.toString() ?? '',
      post: user['post']?.toString() ?? '',
      points: _toDouble(user['points']),
      boutiqueId: _toNullableInt(boutique['id']),
      boutiqueNom: boutique['nom']?.toString() ?? '',
      boutiqueIdentifiant: boutique['identifiant']?.toString() ?? '',
      pointVenteId: _toNullableInt(pointVente['id']),
      ville: pointVente['ville']?.toString() ?? '',
      quartier: pointVente['quartier']?.toString() ?? '',
      pointVenteTelephone: pointVente['telephone']?.toString() ?? '',
    );
  }

  static Future<Session?> fromPreferences() async {
    if (_sessionInvalidee) return null;
    final sessionEnMemoire = _sessionEnMemoire;
    if (sessionEnMemoire != null) return sessionEnMemoire;

    final preferences = await SharedPreferences.getInstance().timeout(
      const Duration(seconds: 10),
      onTimeout: () => throw TimeoutException(
        'La lecture des préférences de session a dépassé le délai prévu.',
      ),
    );
    String prefString(String key) {
      final value = preferences.get(key);
      return value is String ? value : '';
    }

    int? prefInt(String key) {
      final value = preferences.get(key);
      if (value is int) return value;
      if (value is num) return value.toInt();
      return int.tryParse(value?.toString() ?? '');
    }

    double prefDouble(String key) {
      final value = preferences.get(key);
      if (value is num) return value.toDouble();
      return double.tryParse(value?.toString() ?? '') ?? 0;
    }

    final token = prefString('auth_token');
    if (token.isEmpty) {
      return null;
    }

    final session = Session(
      userId: prefInt('auth_django_user_id') ?? prefInt('auth_user_id') ?? 0,
      utilisateurId: prefInt('auth_utilisateur_id') ?? 0,
      token: token,
      numero: prefString('auth_numero'),
      username: prefString('auth_username'),
      email: prefString('auth_email'),
      prenom: prefString('auth_first_name'),
      nom: prefString('auth_last_name'),
      telephone: prefString('auth_telephone'),
      adresse: prefString('auth_adresse'),
      statut: prefString('auth_statut'),
      post: prefString('auth_post'),
      points: prefDouble('auth_points'),
      boutiqueId: prefInt('auth_boutique_id'),
      boutiqueNom: prefString('auth_boutique_nom'),
      boutiqueIdentifiant: prefString('auth_boutique_identifiant'),
      pointVenteId: prefInt('auth_point_vente_id'),
      ville: prefString('auth_ville'),
      quartier: prefString('auth_quartier'),
      pointVenteTelephone: prefString('auth_point_vente_telephone'),
    );
    _sessionEnMemoire = session;
    _sessionInvalidee = false;
    _derniereSauvegardeLocaleReussie = true;
    return session;
  }

  Future<void> sauvegarder() async {
    // Le jeton est utilisable dès que Django a accepté la connexion. Si le
    // stockage Windows échoue, l'application garde cette session en mémoire
    // jusqu'à sa fermeture au lieu de refuser l'accès immédiatement.
    _sessionEnMemoire = this;
    _sessionInvalidee = false;
    _derniereSauvegardeLocaleReussie = false;

    final preferences = await SharedPreferences.getInstance().timeout(
      const Duration(seconds: 10),
      onTimeout: () => throw TimeoutException(
        'Le stockage local de la session ne répond pas.',
      ),
    );

    await preferences.setString('auth_token', token);

    /// ID Django.
    await preferences.setInt('auth_django_user_id', userId);

    /// ID local SQLite.
    await preferences.setInt('auth_utilisateur_id', utilisateurId);

    await preferences.setString('auth_numero', numero);

    await preferences.setString('auth_username', username);

    await preferences.setString('auth_email', email);

    await preferences.setString('auth_first_name', prenom);

    await preferences.setString('auth_last_name', nom);

    await preferences.setString('auth_telephone', telephone);

    await preferences.setString('auth_adresse', adresse);

    await preferences.setString('auth_statut', statut);

    await preferences.setString('auth_post', post);

    await preferences.setDouble('auth_points', points);

    if (boutiqueId != null) {
      await preferences.setInt('auth_boutique_id', boutiqueId!);
    } else {
      await preferences.remove('auth_boutique_id');
    }

    await preferences.setString('auth_boutique_nom', boutiqueNom);

    await preferences.setString(
      'auth_boutique_identifiant',
      boutiqueIdentifiant,
    );

    if (pointVenteId != null) {
      await preferences.setInt('auth_point_vente_id', pointVenteId!);
    } else {
      await preferences.remove('auth_point_vente_id');
    }

    await preferences.setString('auth_ville', ville);

    await preferences.setString('auth_quartier', quartier);

    await preferences.setString(
      'auth_point_vente_telephone',
      pointVenteTelephone,
    );

    _derniereSauvegardeLocaleReussie = true;
  }

  static int _toInt(dynamic valeur) {
    if (valeur is int) {
      return valeur;
    }

    return int.tryParse(valeur?.toString() ?? '') ?? 0;
  }

  static int? _toNullableInt(dynamic valeur) {
    if (valeur == null) {
      return null;
    }

    if (valeur is int) {
      return valeur;
    }

    return int.tryParse(valeur.toString());
  }

  static double _toDouble(dynamic valeur) {
    if (valeur is num) {
      return valeur.toDouble();
    }

    return double.tryParse(valeur?.toString() ?? '') ?? 0;
  }
}
