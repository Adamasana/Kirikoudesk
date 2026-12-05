import 'package:sqflite/sqflite.dart';

import '../core/database/database_helper.dart';
import '../core/database/database_tables.dart';
import '../models/utilisateur.dart';

void _debugLog(Object? message) {}

class UtilisateurRepository {
  const UtilisateurRepository();

  Future<Database> get _db async {
    return DatabaseHelper.obtenirBase();
  }

  // ============================================================
  // OBTENIR TOUS
  // ============================================================

  Future<List<Utilisateur>> obtenirTous() async {
    _debugLog('');
    _debugLog('============================================================');
    _debugLog('UTILISATEUR REPOSITORY : OBTENIR TOUS');
    _debugLog('============================================================');

    final db = await _db;

    final resultats = await db.query(
      DatabaseTables.utilisateur,
      orderBy: 'id ASC',
    );

    _debugLog('Nombre utilisateurs locaux : ${resultats.length}');

    return resultats.map((map) => Utilisateur.fromMap(map)).toList();
  }

  // ============================================================
  // OBTENIR PAR ID LOCAL
  // ============================================================

  Future<Utilisateur?> obtenirParIdLocal(int id) async {
    _debugLog('');
    _debugLog('============================================================');
    _debugLog('UTILISATEUR REPOSITORY : RECHERCHE PAR ID LOCAL');
    _debugLog('============================================================');

    _debugLog('ID local recherché : $id');

    final db = await _db;

    final resultats = await db.query(
      DatabaseTables.utilisateur,
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );

    _debugLog('Nombre de résultats : ${resultats.length}');

    if (resultats.isEmpty) {
      _debugLog('Aucun utilisateur trouvé avec ID local $id.');
      _debugLog('============================================================');
      return null;
    }

    _debugLog('Utilisateur trouvé :');
    _debugLog(resultats.first);

    _debugLog('============================================================');

    return Utilisateur.fromMap(resultats.first);
  }

  // ============================================================
  // OBTENIR PAR USER ID DJANGO
  // ============================================================

  Future<Utilisateur?> obtenirParUserId(int userId) async {
    _debugLog('');
    _debugLog('============================================================');
    _debugLog('UTILISATEUR REPOSITORY : RECHERCHE PAR USER ID DJANGO');
    _debugLog('============================================================');

    _debugLog('User ID Django recherché : $userId');

    final db = await _db;

    final resultats = await db.query(
      DatabaseTables.utilisateur,
      where: 'user_id = ?',
      whereArgs: [userId],
      limit: 1,
    );

    _debugLog('Nombre de résultats : ${resultats.length}');

    if (resultats.isEmpty) {
      _debugLog('Aucun utilisateur trouvé.');
      _debugLog('============================================================');
      return null;
    }

    _debugLog('Utilisateur trouvé :');
    _debugLog(resultats.first);

    _debugLog('============================================================');

    return Utilisateur.fromMap(resultats.first);
  }

  // ============================================================
  // OBTENIR PAR NUMERO
  // ============================================================

  Future<Utilisateur?> obtenirParNumero(String numero) async {
    _debugLog('');
    _debugLog('============================================================');
    _debugLog('UTILISATEUR REPOSITORY : RECHERCHE PAR NUMERO');
    _debugLog('============================================================');

    _debugLog('Numero reçu : "$numero"');

    final db = await _db;

    _debugLog('OK : BASE SQLITE RÉCUPÉRÉE.');

    final numeroNettoye = numero.trim();

    _debugLog('Numero nettoyé : "$numeroNettoye"');

    if (numeroNettoye.isEmpty) {
      _debugLog('Numero vide.');
      _debugLog('============================================================');
      return null;
    }

    _debugLog('');
    _debugLog('Exécution de la requête SQLite...');
    _debugLog('Table : ${DatabaseTables.utilisateur}');
    _debugLog('WHERE : numero = "$numeroNettoye"');

    final resultats = await db.query(
      DatabaseTables.utilisateur,
      where: 'numero = ?',
      whereArgs: [numeroNettoye],
      limit: 1,
    );

    _debugLog('');
    _debugLog('Requête SQLite terminée.');
    _debugLog('Nombre de résultats : ${resultats.length}');

    if (resultats.isEmpty) {
      _debugLog('Aucun utilisateur local trouvé.');
      _debugLog('============================================================');
      return null;
    }

    _debugLog('');
    _debugLog('Utilisateur local trouvé :');
    _debugLog(resultats.first);

    _debugLog('============================================================');

    return Utilisateur.fromMap(resultats.first);
  }

  // ============================================================
  // OBTENIR PAR ID
  // ============================================================

  Future<Utilisateur?> obtenirParId(int userId) async {
    return obtenirParUserId(userId);
  }

  // ============================================================
  // VÉRIFIER LES CLÉS ÉTRANGÈRES
  // ============================================================

  Future<void> _verifierClesEtrangeres({
    required Database db,
    required int userId,
    required int? boutiqueId,
  }) async {
    _debugLog('');
    _debugLog('============================================================');
    _debugLog('VÉRIFICATION DES CLÉS ÉTRANGÈRES');
    _debugLog('============================================================');

    _debugLog('user_id Django   : $userId');
    _debugLog('boutique_id local: $boutiqueId');

    // ----------------------------------------------------------
    // Vérification PRAGMA foreign_key_list
    // ----------------------------------------------------------

    _debugLog('');
    _debugLog(
      '------------- CONTRAINTES DE LA TABLE UTILISATEUR -------------',
    );

    try {
      final contraintes = await db.rawQuery(
        'PRAGMA foreign_key_list(${DatabaseTables.utilisateur})',
      );

      _debugLog('Nombre de contraintes : ${contraintes.length}');

      for (final contrainte in contraintes) {
        _debugLog(contrainte);
      }
    } catch (e) {
      _debugLog('Impossible de lire les contraintes : $e');
    }

    // ----------------------------------------------------------
    // Vérification des tables existantes
    // ----------------------------------------------------------

    _debugLog('');
    _debugLog('------------- TABLES SQLITE -------------');

    try {
      final tables = await db.rawQuery('''
        SELECT name
        FROM sqlite_master
        WHERE type = 'table'
        ORDER BY name
        ''');

      for (final table in tables) {
        _debugLog(table['name']);
      }
    } catch (e) {
      _debugLog('Erreur récupération tables : $e');
    }

    // ----------------------------------------------------------
    // Vérification user_id
    // ----------------------------------------------------------

    _debugLog('');
    _debugLog('------------- VÉRIFICATION USER_ID = $userId -------------');

    try {
      final utilisateurs = await db.rawQuery(
        '''
        SELECT *
        FROM utilisateur
        WHERE user_id = ?
        LIMIT 1
        ''',
        [userId],
      );

      _debugLog(
        'Résultat recherche user_id = $userId : '
        '${utilisateurs.length}',
      );

      if (utilisateurs.isNotEmpty) {
        _debugLog(utilisateurs.first);
      } else {
        _debugLog(
          'AUCUNE ligne utilisateur locale avec '
          'user_id = $userId.',
        );
      }
    } catch (e) {
      _debugLog('Erreur vérification user_id : $e');
    }

    // ----------------------------------------------------------
    // Vérification boutique_id
    // ----------------------------------------------------------

    _debugLog('');
    _debugLog(
      '------------- VÉRIFICATION BOUTIQUE_ID = $boutiqueId -------------',
    );

    if (boutiqueId == null) {
      _debugLog('boutiqueId est NULL.');
    } else {
      try {
        final equipes = await db.rawQuery(
          '''
          SELECT *
          FROM equipe
          WHERE id = ?
          LIMIT 1
          ''',
          [boutiqueId],
        );

        _debugLog(
          'Résultat recherche equipe.id = $boutiqueId : '
          '${equipes.length}',
        );

        if (equipes.isNotEmpty) {
          _debugLog(equipes.first);
        } else {
          _debugLog(
            'AUCUNE ligne equipe locale avec '
            'id = $boutiqueId.',
          );
        }
      } catch (e) {
        _debugLog('Erreur vérification equipe : $e');
      }
    }

    // ----------------------------------------------------------
    // Vérification PRAGMA foreign_keys
    // ----------------------------------------------------------

    _debugLog('');
    _debugLog('------------- SQLITE FOREIGN KEYS -------------');

    try {
      final foreignKeys = await db.rawQuery('PRAGMA foreign_keys');

      _debugLog(foreignKeys);
    } catch (e) {
      _debugLog('Erreur PRAGMA foreign_keys : $e');
    }

    _debugLog('');
    _debugLog('============================================================');
    _debugLog('FIN VÉRIFICATION DES CLÉS ÉTRANGÈRES');
    _debugLog('============================================================');
  }

  // ============================================================
  // ENREGISTRER COMPTE DJANGO
  // ============================================================

  Future<Utilisateur> enregistrerCompteDjango({
    required int userId,
    required int? boutiqueId,
    required String telephone,
    required String adresse,
    required String statut,
    required String post,
    required String? numero,
  }) async {
    _debugLog('');
    _debugLog('============================================================');
    _debugLog('UTILISATEUR REPOSITORY : DÉBUT ENREGISTREMENT');
    _debugLog('============================================================');

    _debugLog('userId      : $userId');
    _debugLog('boutiqueId  : $boutiqueId');
    _debugLog('telephone   : $telephone');
    _debugLog('adresse     : $adresse');
    _debugLog('statut      : $statut');
    _debugLog('post        : $post');
    _debugLog('numero      : $numero');

    _debugLog('');
    _debugLog('------------- RÉCUPÉRATION BASE SQLITE -------------');

    final db = await _db;

    _debugLog('OK : BASE SQLITE RÉCUPÉRÉE.');
    _debugLog('Database : $db');

    // ----------------------------------------------------------
    // NUMERO
    // ----------------------------------------------------------

    final numeroNettoye = numero?.trim();

    _debugLog('');
    _debugLog('------------- VALIDATION NUMERO -------------');
    _debugLog('Numero original : $numero');
    _debugLog('Numero nettoyé  : "$numeroNettoye"');

    if (numeroNettoye == null || numeroNettoye.isEmpty) {
      _debugLog('');
      _debugLog('ERREUR : NUMERO VIDE.');

      throw const UtilisateurRepositoryException(
        'Le numero de l’utilisateur Django est obligatoire '
        'pour identifier le compte local.',
      );
    }

    _debugLog('Numero valide.');

    // ----------------------------------------------------------
    // RECHERCHE EXISTANT
    // ----------------------------------------------------------

    _debugLog('');
    _debugLog('============================================================');
    _debugLog('RECHERCHE UTILISATEUR LOCAL EXISTANT');
    _debugLog('============================================================');

    _debugLog('Recherche avec numero : "$numeroNettoye"');

    final utilisateurExistant = await obtenirParNumero(numeroNettoye);

    _debugLog('');
    _debugLog('Retour de obtenirParNumero().');
    _debugLog('Utilisateur existant : $utilisateurExistant');

    // ----------------------------------------------------------
    // SI EXISTANT : UPDATE
    // ----------------------------------------------------------

    if (utilisateurExistant != null) {
      _debugLog('');
      _debugLog('============================================================');
      _debugLog('UTILISATEUR LOCAL EXISTANT');
      _debugLog('============================================================');

      _debugLog('ID LOCAL : ${utilisateurExistant.id}');

      final donneesMiseAJour = {
        'user_id': userId,
        'boutique_id': boutiqueId,
        'telephone': telephone,
        'adresse': adresse,
        'statut': statut,
        'post': post,
        'numero': numeroNettoye,
      };

      _debugLog('');
      _debugLog('------------- DONNÉES UPDATE -------------');
      _debugLog(donneesMiseAJour);

      try {
        final nombreModifie = await db.update(
          DatabaseTables.utilisateur,
          donneesMiseAJour,
          where: 'id = ?',
          whereArgs: [utilisateurExistant.id],
        );

        _debugLog('');
        _debugLog('UPDATE TERMINÉ.');
        _debugLog('Nombre de lignes modifiées : $nombreModifie');
      } catch (e, stackTrace) {
        _debugLog('');
        _debugLog(
          '!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!',
        );
        _debugLog('ERREUR SQLITE PENDANT UPDATE UTILISATEUR');
        _debugLog(
          '!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!',
        );

        _debugLog('Erreur : $e');

        _debugLog('');
        _debugLog('StackTrace :');
        _debugLog(stackTrace);

        _debugLog('');
        _debugLog('Données :');
        _debugLog(donneesMiseAJour);

        rethrow;
      }

      final utilisateurMisAJour = await obtenirParIdLocal(
        utilisateurExistant.id,
      );

      if (utilisateurMisAJour == null) {
        throw const UtilisateurRepositoryException(
          'Impossible de relire l’utilisateur local après sa mise à jour.',
        );
      }

      _debugLog('');
      _debugLog('============================================================');
      _debugLog('UTILISATEUR REPOSITORY : FIN UPDATE');
      _debugLog('============================================================');

      return utilisateurMisAJour;
    }

    // ----------------------------------------------------------
    // NOUVEL UTILISATEUR
    // ----------------------------------------------------------

    _debugLog('');
    _debugLog('============================================================');
    _debugLog('AUCUN UTILISATEUR LOCAL EXISTANT');
    _debugLog('============================================================');

    _debugLog('Création d’un nouvel utilisateur SQLite.');

    // ----------------------------------------------------------
    // NOUVEAU : DIAGNOSTIC FOREIGN KEY
    // ----------------------------------------------------------

    await _verifierClesEtrangeres(
      db: db,
      userId: userId,
      boutiqueId: boutiqueId,
    );

    // ----------------------------------------------------------
    // DONNÉES INSERT
    // ----------------------------------------------------------

    final donneesInsertion = {
      'user_id': userId,
      'boutique_id': boutiqueId,
      'telephone': telephone,
      'adresse': adresse,
      'statut': statut,
      'post': post,
      'numero': numeroNettoye,
    };

    _debugLog('');
    _debugLog('------------- DONNÉES INSERT -------------');
    _debugLog(donneesInsertion);

    // ----------------------------------------------------------
    // INSERT
    // ----------------------------------------------------------

    _debugLog('');
    _debugLog('------------- INSERT SQLITE -------------');
    _debugLog('Insertion en cours...');

    int idLocal;

    try {
      idLocal = await db.insert(DatabaseTables.utilisateur, donneesInsertion);

      _debugLog('');
      _debugLog('INSERT TERMINÉ.');
      _debugLog('ID LOCAL CRÉÉ : $idLocal');
    } catch (e, stackTrace) {
      _debugLog('');
      _debugLog('!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!');
      _debugLog('ERREUR SQLITE PENDANT INSERT UTILISATEUR');
      _debugLog('!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!');

      _debugLog('');
      _debugLog('Erreur : $e');

      _debugLog('');
      _debugLog('StackTrace :');
      _debugLog(stackTrace);

      _debugLog('');
      _debugLog('Données envoyées à SQLite :');
      _debugLog(donneesInsertion);

      _debugLog('');
      _debugLog('Table : ${DatabaseTables.utilisateur}');

      _debugLog('');
      _debugLog('Colonnes utilisées :');
      _debugLog('user_id');
      _debugLog('boutique_id');
      _debugLog('telephone');
      _debugLog('adresse');
      _debugLog('statut');
      _debugLog('post');
      _debugLog('numero');

      _debugLog('');
      _debugLog('!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!');

      rethrow;
    }

    // ----------------------------------------------------------
    // RELECTURE
    // ----------------------------------------------------------

    _debugLog('');
    _debugLog('------------- RELECTURE APRÈS INSERT -------------');

    final utilisateur = await obtenirParIdLocal(idLocal);

    _debugLog('');
    _debugLog('Utilisateur relu : $utilisateur');

    if (utilisateur == null) {
      _debugLog('');
      _debugLog('ERREUR : UTILISATEUR INTROUVABLE APRÈS INSERT.');

      throw const UtilisateurRepositoryException(
        'Impossible de récupérer l’utilisateur local après son enregistrement.',
      );
    }

    _debugLog('');
    _debugLog('============================================================');
    _debugLog('UTILISATEUR REPOSITORY : FIN INSERT');
    _debugLog('============================================================');

    return utilisateur;
  }

  // ============================================================
  // ENREGISTRER
  // ============================================================

  Future<void> enregistrer(Utilisateur utilisateur) async {
    final db = await _db;
    await db.transaction((txn) async {
      final updated = await txn.update(
        DatabaseTables.utilisateur,
        utilisateur.toMap(),
        where: 'id = ?',
        whereArgs: [utilisateur.id],
      );
      if (updated == 0) {
        await txn.insert(DatabaseTables.utilisateur, utilisateur.toMap());
      }
    });
  }

  // ============================================================
  // ENREGISTRER PLUSIEURS
  // ============================================================

  Future<void> enregistrerPlusieurs(List<Utilisateur> utilisateurs) async {
    if (utilisateurs.isEmpty) {
      return;
    }

    final db = await _db;

    await db.transaction((txn) async {
      for (final utilisateur in utilisateurs) {
        final updated = await txn.update(
          DatabaseTables.utilisateur,
          utilisateur.toMap(),
          where: 'id = ?',
          whereArgs: [utilisateur.id],
        );
        if (updated == 0) {
          await txn.insert(DatabaseTables.utilisateur, utilisateur.toMap());
        }
      }
    });
  }

  // ============================================================
  // METTRE À JOUR
  // ============================================================

  Future<int> mettreAJour(Utilisateur utilisateur) async {
    final db = await _db;

    return db.update(
      DatabaseTables.utilisateur,
      utilisateur.toMap(),
      where: 'id = ?',
      whereArgs: [utilisateur.id],
    );
  }

  // ============================================================
  // SUPPRIMER
  // ============================================================

  Future<int> supprimer(int id) async {
    final db = await _db;

    return db.delete(
      DatabaseTables.utilisateur,
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  // ============================================================
  // SUPPRIMER TOUS
  // ============================================================

  Future<int> supprimerTous() async {
    final db = await _db;

    return db.delete(DatabaseTables.utilisateur);
  }

  // ============================================================
  // COMPTER PAR BOUTIQUE
  // ============================================================

  Future<int> compterParBoutique(int boutiqueId) async {
    final db = await _db;

    final resultats = await db.rawQuery(
      '''
      SELECT COUNT(*) AS total
      FROM ${DatabaseTables.utilisateur}
      WHERE boutique_id = ?
      ''',
      [boutiqueId],
    );

    return Sqflite.firstIntValue(resultats) ?? 0;
  }
}

// ============================================================
// EXCEPTION
// ============================================================

class UtilisateurRepositoryException implements Exception {
  final String message;

  const UtilisateurRepositoryException(this.message);

  @override
  String toString() {
    return 'UtilisateurRepositoryException: $message';
  }
}
