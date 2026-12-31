import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/session.dart';
import '../models/utilisateur.dart';
import 'equipe_repository.dart';
import '../repositories/utilisateur_repository.dart';
import '../services/api/api_client.dart';
import '../services/journal_erreurs.dart';
import '../services/rapport_erreurs_service.dart';
import 'commande_repository.dart';

void _debugLog(String message) {}

class AuthentificationRepository {
  final ApiClient _apiClient;

  final UtilisateurRepository _utilisateurRepository =
      const UtilisateurRepository();

  AuthentificationRepository({ApiClient? apiClient})
    : _apiClient = apiClient ?? ApiClient();

  // ============================================================
  // CONNEXION
  // ============================================================

  Future<Session> connecter({
    required String email,
    required String motDePasse,
  }) async {
    _debugLog('');
    _debugLog('============================================================');
    _debugLog('DÉBUT CONNEXION FLUTTER');
    _debugLog('============================================================');
    _debugLog('Email : ${email.trim()}');
    _debugLog('============================================================');

    // ----------------------------------------------------------
    // 1. APPEL API DJANGO
    // ----------------------------------------------------------

    _debugLog('');
    _debugLog('------------- APPEL API DJANGO -------------');
    _debugLog('POST /login/');
    _debugLog('---------------------------------------------');

    final reponse = await _apiClient.post(
      '/login/',
      donnees: {'email': email.trim(), 'password': motDePasse},
    );

    // ----------------------------------------------------------
    // 2. RÉPONSE DU SERVEUR
    // ----------------------------------------------------------

    _debugLog('');
    _debugLog('================ LOGIN FLUTTER ================');
    _debugLog('Réponse complète : $reponse');
    _debugLog('success : ${reponse['success']}');
    _debugLog('token  : ${reponse['token']}');
    _debugLog('user   : ${reponse['user']}');
    _debugLog('================================================');

    // ----------------------------------------------------------
    // 3. VÉRIFICATION SUCCESS
    // ----------------------------------------------------------

    if (reponse['success'] != true) {
      _debugLog('');
      _debugLog('ERREUR : LE SERVEUR A INDIQUÉ QUE LA CONNEXION A ÉCHOUÉ.');
      _debugLog('Message : ${reponse['message']}');

      throw AuthentificationException(
        reponse['message']?.toString() ?? 'La connexion a échoué.',
      );
    }

    _debugLog('');
    _debugLog('OK : CONNEXION DJANGO RÉUSSIE.');

    // ----------------------------------------------------------
    // 4. RÉCUPÉRATION DU TOKEN
    // ----------------------------------------------------------

    final token = reponse['token']?.toString();

    _debugLog('');
    _debugLog('------------- TOKEN -------------');
    _debugLog(
      'Token présent : '
      '${token != null && token.isNotEmpty}',
    );
    _debugLog('---------------------------------');

    if (token == null || token.isEmpty) {
      _debugLog('ERREUR : TOKEN ABSENT.');

      throw const AuthentificationException(
        'Le serveur n’a pas retourné de token.',
      );
    }

    // ----------------------------------------------------------
    // 5. VÉRIFICATION DES DONNÉES UTILISATEUR
    // ----------------------------------------------------------

    _debugLog('');
    _debugLog('------------- UTILISATEUR DJANGO -------------');
    _debugLog('Type user : ${reponse['user'].runtimeType}');
    _debugLog('User : ${reponse['user']}');
    _debugLog('-----------------------------------------------');

    if (reponse['user'] is! Map) {
      _debugLog(
        'ERREUR : LES INFORMATIONS UTILISATEUR '
        'SONT ABSENTES.',
      );

      throw const AuthentificationException(
        'Les informations de l’utilisateur sont absentes.',
      );
    }

    final user = Map<String, dynamic>.from(reponse['user'] as Map);

    // ----------------------------------------------------------
    // 6. ID DJANGO
    // ----------------------------------------------------------

    final userId = _obtenirUserId(user);

    _debugLog('');
    _debugLog('------------- ID DJANGO -------------');
    _debugLog('userId : $userId');
    _debugLog('-------------------------------------');

    if (userId == null || userId <= 0) {
      _debugLog('ERREUR : ID DJANGO INVALIDE.');

      throw const AuthentificationException(
        'L’identifiant du compte utilisateur est absent '
        'de la réponse du serveur.',
      );
    }

    // ----------------------------------------------------------
    // 7. BOUTIQUE
    // ----------------------------------------------------------

    final boutique = user['boutique'] is Map
        ? Map<String, dynamic>.from(user['boutique'] as Map)
        : <String, dynamic>{};

    final boutiqueId = _toNullableInt(boutique['id']);

    _debugLog('');
    _debugLog('------------- BOUTIQUE -------------');
    _debugLog('Boutique : $boutique');
    _debugLog('Boutique ID : $boutiqueId');
    _debugLog('------------------------------------');

    // ----------------------------------------------------------
    // 8. DONNÉES UTILISATEUR
    // ----------------------------------------------------------

    _debugLog('');
    _debugLog('============= AVANT SYNCHRONISATION =============');
    _debugLog('userId      : $userId');
    _debugLog('boutique    : $boutique');
    _debugLog('boutiqueId  : $boutiqueId');
    _debugLog('numero      : ${user['numero']}');
    _debugLog('username    : ${user['username']}');
    _debugLog('email       : ${user['email']}');

    // Django utilise first_name / last_name.
    _debugLog('first_name  : ${user['first_name']}');
    _debugLog('last_name   : ${user['last_name']}');

    _debugLog('telephone   : ${user['telephone']}');
    _debugLog('adresse     : ${user['adresse']}');
    _debugLog('statut      : ${user['statut']}');
    _debugLog('post        : ${user['post']}');
    _debugLog('points      : ${user['points']}');
    _debugLog('==================================================');

    // ----------------------------------------------------------
    // 9. VÉRIFICATION BOUTIQUE
    // ----------------------------------------------------------

    if (boutiqueId == null || boutiqueId <= 0) {
      _debugLog('');
      _debugLog('ERREUR : L’UTILISATEUR DJANGO N’A PAS DE BOUTIQUE VALIDE.');

      throw const AuthentificationException(
        'La boutique associée à cet utilisateur est absente '
        'ou invalide.',
      );
    }

    // ----------------------------------------------------------
    // Les référentiels seront importés en arrière-plan après ouverture.
    // Le lien local vers l'équipe est conservé seulement si elle est déjà
    // présente; le contexte complet de la boutique reste dans la session.
    final equipeLocale = await const EquipeRepository().obtenirParId(
      boutiqueId,
    );
    final boutiqueIdLocal = equipeLocale == null ? null : boutiqueId;
    // 11. ENREGISTREMENT LOCAL SQLITE
    // ----------------------------------------------------------

    _debugLog('');
    _debugLog('============================================================');
    _debugLog('DÉBUT ENREGISTREMENT UTILISATEUR SQLITE');
    _debugLog('============================================================');

    _debugLog('');
    _debugLog('Vérification des données avant insertion :');
    _debugLog('userId     : $userId');
    _debugLog('boutiqueId : $boutiqueId');
    _debugLog('numero     : ${user['numero']}');

    late final Utilisateur utilisateurLocal;
    try {
      utilisateurLocal = await _utilisateurRepository.enregistrerCompteDjango(
        userId: userId,

        boutiqueId: boutiqueIdLocal,

        telephone: user['telephone']?.toString() ?? '',

        adresse: user['adresse']?.toString() ?? '',

        statut: user['statut']?.toString() ?? '',

        post: user['post']?.toString() ?? '',

        numero: user['numero']?.toString(),
      );
    } catch (e, st) {
      await JournalErreurs.enregistrer(
        type: 'stockage_local',
        service: 'authentification',
        erreur: e,
        stackTrace: st,
      );
      throw const AuthentificationException(
        'Identifiants acceptés, mais l’enregistrement local a échoué. '
        'Aucune session n’a été enregistrée. Vérifiez l’accès au stockage local.',
      );
    }

    // ----------------------------------------------------------
    // 12. SQLITE OK
    // ----------------------------------------------------------

    _debugLog('');
    _debugLog('============= SQLITE OK =============');
    _debugLog('ID LOCAL       : ${utilisateurLocal.id}');
    _debugLog('USER ID DJANGO : ${utilisateurLocal.userId}');
    _debugLog('NUMERO         : ${utilisateurLocal.numero}');
    _debugLog('BOUTIQUE ID    : ${utilisateurLocal.boutiqueId}');
    _debugLog('TELEPHONE      : ${utilisateurLocal.telephone}');
    _debugLog('ADRESSE        : ${utilisateurLocal.adresse}');
    _debugLog('STATUT         : ${utilisateurLocal.statut}');
    _debugLog('POST           : ${utilisateurLocal.post}');
    _debugLog('======================================');

    // ----------------------------------------------------------
    // 13. CRÉATION DE LA SESSION
    // ----------------------------------------------------------

    _debugLog('');
    _debugLog('============================================================');
    _debugLog('CRÉATION DE LA SESSION');
    _debugLog('============================================================');

    final session = Session.fromLoginResponse(
      token,
      user,
      utilisateurIdLocal: utilisateurLocal.id,
    );

    _debugLog('');
    _debugLog('============= SESSION CRÉÉE =============');
    _debugLog('User ID Django : ${session.userId}');
    _debugLog('ID local       : ${session.utilisateurId}');
    _debugLog('Email          : ${session.email}');
    _debugLog('Username       : ${session.username}');
    _debugLog('Numero         : ${session.numero}');
    _debugLog('Prenom         : ${session.prenom}');
    _debugLog('Nom            : ${session.nom}');
    _debugLog('Boutique ID    : ${session.boutiqueId}');
    _debugLog('Point vente ID : ${session.pointVenteId}');
    _debugLog('Token présent  : ${session.token.isNotEmpty}');
    _debugLog('==========================================');

    // ----------------------------------------------------------
    // 14. SAUVEGARDE DE LA SESSION
    // ----------------------------------------------------------

    _debugLog('');
    _debugLog('------------- SAUVEGARDE SESSION -------------');

    try {
      await session.sauvegarder().timeout(
        const Duration(seconds: 15),
        onTimeout: () => throw TimeoutException(
          'La sauvegarde de la session locale a dépassé le délai prévu.',
        ),
      );
      unawaited(RapportErreursService.transmettre());
    } catch (e, st) {
      await JournalErreurs.enregistrer(
        type: 'stockage_local',
        service: 'session',
        erreur: e,
        stackTrace: st,
      );
      _debugLog(
        'La session reste active en mémoire pour cette ouverture; '
        'elle devra être recréée à la prochaine connexion.',
      );
      unawaited(RapportErreursService.transmettre());
    }

    _debugLog(
      Session.derniereSauvegardeLocaleReussie
          ? 'SESSION SAUVEGARDÉE AVEC SUCCÈS.'
          : 'SESSION ACTIVE EN MÉMOIRE; SAUVEGARDE LOCALE ÉCHOUÉE.',
    );
    _debugLog('----------------------------------------------');

    // ----------------------------------------------------------
    // 15. FIN CONNEXION
    // ----------------------------------------------------------

    _debugLog('');
    _debugLog('============================================================');
    _debugLog('CONNEXION FLUTTER TERMINÉE AVEC SUCCÈS');
    _debugLog('============================================================');
    _debugLog('');

    return session;
  }

  // ============================================================
  // SESSION
  // ============================================================

  Future<Session?> obtenirSession() async {
    _debugLog('');
    _debugLog('------------- VÉRIFICATION SESSION -------------');

    final session = await Session.fromPreferences();

    if (session == null) {
      _debugLog('Aucune session locale trouvée.');
    } else {
      _debugLog('Session locale trouvée.');
      _debugLog('User ID Django : ${session.userId}');
      _debugLog('ID local       : ${session.utilisateurId}');
      _debugLog('Email          : ${session.email}');
      _debugLog('Username       : ${session.username}');
      _debugLog('Numero         : ${session.numero}');
      _debugLog('Prenom         : ${session.prenom}');
      _debugLog('Nom            : ${session.nom}');
      _debugLog('Boutique ID    : ${session.boutiqueId}');
      _debugLog('Point vente ID : ${session.pointVenteId}');
      _debugLog(
        'Token présent  : '
        '${session.token.isNotEmpty}',
      );
    }

    _debugLog('------------------------------------------------');

    return session;
  }

  // ============================================================
  // TOKEN
  // ============================================================

  Future<String?> obtenirToken() async {
    final session = await obtenirSession();

    return session?.token;
  }

  // ============================================================
  // ID DJANGO
  // ============================================================

  /// Retourne l'ID Django.
  Future<int?> obtenirUserId() async {
    final session = await obtenirSession();

    return session?.userId;
  }

  // ============================================================
  // ID LOCAL SQLITE
  // ============================================================

  /// Retourne l'ID local SQLite.
  Future<int?> obtenirUtilisateurId() async {
    final session = await obtenirSession();

    return session?.utilisateurId;
  }

  // ============================================================
  // ÉTAT CONNEXION
  // ============================================================

  Future<bool> estConnecte() async {
    final session = await obtenirSession();

    return session != null && session.token.isNotEmpty;
  }

  // ============================================================
  // DÉCONNEXION
  // ============================================================

  Future<void> deconnecter() async {
    _debugLog('');
    _debugLog('============================================================');
    _debugLog('DÉCONNEXION');
    _debugLog('============================================================');

    final commandesLocales = await const CommandeRepository()
        .compterCommandesNonSynchronisees();
    if (commandesLocales > 0) {
      throw CommandesLocalesNonSynchroniseesException(commandesLocales);
    }

    final sessionEnMemoireSeulement =
        !Session.derniereSauvegardeLocaleReussie &&
        Session.sessionEnMemoire != null;
    late final SharedPreferences preferences;
    try {
      preferences = await SharedPreferences.getInstance().timeout(
        const Duration(seconds: 5),
      );
    } catch (_) {
      if (sessionEnMemoireSeulement) {
        Session.effacerSessionEnMemoire();
        return;
      }
      rethrow;
    }
    final anciennesValeurs = <String, Object>{};
    for (final cle in preferences.getKeys().where(
      (cle) => cle.startsWith('auth_'),
    )) {
      final valeur = preferences.get(cle);
      if (valeur != null) anciennesValeurs[cle] = valeur;
    }

    try {
      for (final cle in anciennesValeurs.keys) {
        await preferences.remove(cle);
      }
    } catch (_) {
      if (sessionEnMemoireSeulement) {
        try {
          await preferences.remove('auth_token');
        } catch (_) {
          // Le jeton n'est plus utilisé dans cette ouverture.
        }
        Session.effacerSessionEnMemoire();
        return;
      }
      // Si l'effacement de la session échoue à mi-chemin, tenter de restaurer
      // les valeurs afin de ne pas laisser un compte dans un état incomplet.
      for (final entree in anciennesValeurs.entries) {
        final valeur = entree.value;
        try {
          if (valeur is String) {
            await preferences.setString(entree.key, valeur);
          } else if (valeur is bool) {
            await preferences.setBool(entree.key, valeur);
          } else if (valeur is int) {
            await preferences.setInt(entree.key, valeur);
          } else if (valeur is double) {
            await preferences.setDouble(entree.key, valeur);
          } else if (valeur is List<String>) {
            await preferences.setStringList(entree.key, valeur);
          }
        } catch (_) {
          // Continuer la restauration des autres éléments de session.
        }
      }
      rethrow;
    }

    Session.effacerSessionEnMemoire();

    _debugLog('Session locale supprimée.');
    _debugLog('============================================================');
    _debugLog('');
  }

  // ============================================================
  // FERMETURE API CLIENT
  // ============================================================

  void fermer() {
    _apiClient.fermer();
  }

  // ============================================================
  // UTILITAIRES
  // ============================================================

  static int? _obtenirUserId(Map<String, dynamic> user) {
    final valeur = user['id'];

    if (valeur is int) {
      return valeur;
    }

    final resultat = int.tryParse(valeur?.toString() ?? '');

    return resultat;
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
}

// ============================================================
// EXCEPTION AUTHENTIFICATION
// ============================================================

class AuthentificationException implements Exception {
  final String message;

  const AuthentificationException(this.message);

  @override
  String toString() {
    return 'AuthentificationException: $message';
  }
}
