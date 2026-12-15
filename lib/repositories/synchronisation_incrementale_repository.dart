import 'package:sqflite/sqflite.dart';

import '../core/database/database_helper.dart';
import '../core/database/database_tables.dart';
import '../models/produit.dart';
import '../models/sous_produit.dart';
import '../models/stock.dart';
import '../services/journal_erreurs.dart';

class SynchronisationIncrementaleRepository {
  const SynchronisationIncrementaleRepository();

  // ============================================================
  // BASE DE DONNEES
  // ============================================================

  Future<Database> get _db async {
    return DatabaseHelper.obtenirBase();
  }

  // ============================================================
  // INITIALISER LES CURSEURS
  // ============================================================

  /// Initialise les curseurs. Au premier passage, repart de zéro pour
  /// pouvoir réparer les trous d'importation des anciennes versions.
  ///
  /// Cette initialisation intervient une seule fois, après
  /// la synchronisation initiale des données de référence.
  ///
  /// Les lignes déjà présentes sont mises à jour sans suppression; les
  /// curseurs persistés évitent tout rechargement complet au démarrage suivant.

  Future<Map<String, int>> initialiserCurseurs() async {
    final db = await _db;

    return db.transaction((txn) async {
      final result = await txn.query(
        DatabaseTables.synchronisationIncrementale,
        where: 'id = ?',
        whereArgs: [1],
        limit: 1,
      );

      if (result.isEmpty) {
        throw StateError(
          'La table de synchronisation incrémentale '
          'ne contient pas sa ligne de configuration.',
        );
      }

      final configuration = result.first;

      final dateInitialisation = configuration['date_derniere_synchronisation'];

      // --------------------------------------------------------
      // PREMIERE INITIALISATION
      // --------------------------------------------------------

      if (dateInitialisation == null) {
        // Rejouer depuis zéro évite de masquer les trous laissés par
        // d'anciennes importations incomplètes (MAX(id) les ignorerait).
        const dernierProduitId = 0;
        const dernierSousProduitId = 0;
        final dernierStockId =
            (configuration['dernier_stock_id'] as num?)?.toInt() ?? 0;

        await txn.update(
          DatabaseTables.synchronisationIncrementale,
          {
            'dernier_produit_id': dernierProduitId,
            'dernier_sous_produit_id': dernierSousProduitId,
            'dernier_stock_id': dernierStockId,
            'date_derniere_synchronisation': DateTime.now().toIso8601String(),
          },
          where: 'id = ?',
          whereArgs: [1],
        );

        return {
          'dernier_produit_id': dernierProduitId,
          'dernier_sous_produit_id': dernierSousProduitId,
          'dernier_stock_id': dernierStockId,
        };
      }

      // --------------------------------------------------------
      // CURSEURS DEJA INITIALISES
      // --------------------------------------------------------

      return {
        'dernier_produit_id': (configuration['dernier_produit_id'] as num)
            .toInt(),
        'dernier_sous_produit_id':
            (configuration['dernier_sous_produit_id'] as num).toInt(),
        'dernier_stock_id': (configuration['dernier_stock_id'] as num).toInt(),
      };
    });
  }

  // ============================================================
  // OBTENIR LES CURSEURS
  // ============================================================

  Future<Map<String, int>> obtenirCurseurs() async {
    final db = await _db;

    final result = await db.query(
      DatabaseTables.synchronisationIncrementale,
      where: 'id = ?',
      whereArgs: [1],
      limit: 1,
    );

    if (result.isEmpty) {
      throw StateError(
        'Impossible de récupérer les curseurs de synchronisation.',
      );
    }

    final configuration = result.first;

    return {
      'dernier_produit_id': (configuration['dernier_produit_id'] as num)
          .toInt(),
      'dernier_sous_produit_id':
          (configuration['dernier_sous_produit_id'] as num).toInt(),
      'dernier_stock_id': (configuration['dernier_stock_id'] as num).toInt(),
    };
  }

  // ============================================================
  // ENREGISTRER LES NOUVEAUX PRODUITS
  // ============================================================

  /// Enregistre les nouveaux produits dans SQLite.
  ///
  /// Le curseur est mis à jour uniquement après l'insertion
  /// des produits, dans la même transaction.

  Future<void> enregistrerNouveauxProduits({
    required List<dynamic> produits,
    required int dernierId,
  }) async {
    final db = await _db;

    var erreurs = 0;
    for (final element in produits) {
      try {
        if (element is! Map) {
          throw const FormatException('Format de produit invalide.');
        }
        final produit = Produit.fromMap(Map<String, dynamic>.from(element));
        await db.transaction((txn) async {
          final updated = await txn.update(
            DatabaseTables.produit,
            produit.toMap(),
            where: 'id = ?',
            whereArgs: [produit.id],
          );
          if (updated == 0) {
            await txn.insert(DatabaseTables.produit, produit.toMap());
          }
        });
      } catch (e, st) {
        erreurs++;
        await JournalErreurs.enregistrer(
          type: 'sqlite_sync',
          service: 'produits',
          erreur: e,
          stackTrace: st,
        );
      }
    }
    if (erreurs > 0) {
      throw StateError(
        '$erreurs produit(s) n’ont pas été enregistrés. '
        'Le curseur est conservé pour permettre une nouvelle tentative.',
      );
    }

    await db.transaction((txn) async {
      // --------------------------------------------------------
      // METTRE A JOUR LE CURSEUR
      // --------------------------------------------------------

      final configuration = await txn.query(
        DatabaseTables.synchronisationIncrementale,
        columns: ['dernier_produit_id'],
        where: 'id = ?',
        whereArgs: [1],
        limit: 1,
      );

      if (configuration.isEmpty) {
        throw StateError('Configuration de synchronisation introuvable.');
      }

      final curseurActuel = (configuration.first['dernier_produit_id'] as num)
          .toInt();

      final nouveauCurseur = dernierId > curseurActuel
          ? dernierId
          : curseurActuel;

      await txn.update(
        DatabaseTables.synchronisationIncrementale,
        {
          'dernier_produit_id': nouveauCurseur,
          'date_derniere_synchronisation': DateTime.now().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [1],
      );
    });
  }

  // ============================================================
  // ENREGISTRER LES NOUVEAUX SOUS-PRODUITS ET STOCKS
  // ============================================================

  /// Enregistre les nouveaux sous-produits et leurs stocks.
  ///
  /// Les sous-produits sont insérés avant les stocks afin
  /// de respecter les clés étrangères SQLite.
  ///
  /// Le curseur des sous-produits est mis à jour uniquement
  /// après l'enregistrement de toutes les données.

  Future<void> enregistrerNouveauxSousProduits({
    required List<dynamic> sousProduits,
    required List<dynamic> stocks,
    required int dernierId,
    required int dernierStockId,
  }) async {
    final db = await _db;

    var erreurs = 0;
    final sousProduitsEnErreur = <int>{};
    for (final element in sousProduits) {
      SousProduit? item;
      try {
        if (element is! Map) {
          throw const FormatException('Format de sous-produit invalide.');
        }
        item = SousProduit.fromMap(Map<String, dynamic>.from(element));
        await db.transaction((txn) async {
          await _enregistrerSousProduitSansPerte(
            txn: txn,
            sousProduit: item!,
            stocksRecus: stocks,
          );
        });
      } catch (e, st) {
        erreurs++;
        if (item != null) sousProduitsEnErreur.add(item.id);
        await JournalErreurs.enregistrer(
          type: 'sqlite_sync',
          service: 'sous_produits',
          erreur: e,
          stackTrace: st,
          contexte: {
            if (item != null) 'sous_produit_id': item.id,
            'reprise': 'curseur conservé',
          },
        );
      }
    }
    for (final element in stocks) {
      try {
        if (element is! Map) {
          throw const FormatException('Format de stock invalide.');
        }
        final item = Stock.fromMap(Map<String, dynamic>.from(element));
        if (item.sousProduitId != null &&
            sousProduitsEnErreur.contains(item.sousProduitId)) {
          continue;
        }
        await db.transaction((txn) async {
          final updated = await txn.update(
            DatabaseTables.stock,
            item.toMap(),
            where: 'id = ?',
            whereArgs: [item.id],
          );
          if (updated == 0) {
            await txn.insert(DatabaseTables.stock, item.toMap());
          }
        });
      } catch (e, st) {
        erreurs++;
        await JournalErreurs.enregistrer(
          type: 'sqlite_sync',
          service: 'stocks',
          erreur: e,
          stackTrace: st,
        );
      }
    }
    if (erreurs > 0) {
      throw StateError(
        '$erreurs sous-produit(s) ou stock(s) n’ont pas été enregistrés. '
        'Le curseur est conservé pour permettre une nouvelle tentative.',
      );
    }

    await db.transaction((txn) async {
      // --------------------------------------------------------
      // METTRE A JOUR LE CURSEUR
      // --------------------------------------------------------

      final configuration = await txn.query(
        DatabaseTables.synchronisationIncrementale,
        columns: ['dernier_sous_produit_id'],
        where: 'id = ?',
        whereArgs: [1],
        limit: 1,
      );

      if (configuration.isEmpty) {
        throw StateError('Configuration de synchronisation introuvable.');
      }

      final curseurActuel =
          (configuration.first['dernier_sous_produit_id'] as num).toInt();

      final nouveauCurseur = dernierId > curseurActuel
          ? dernierId
          : curseurActuel;

      final stockRows = await txn.query(
        DatabaseTables.synchronisationIncrementale,
        columns: ['dernier_stock_id'],
        where: 'id = ?',
        whereArgs: [1],
        limit: 1,
      );
      if (stockRows.isEmpty) {
        throw StateError('Configuration du curseur de stock introuvable.');
      }
      final stockCurseurActuel = (stockRows.first['dernier_stock_id'] as num)
          .toInt();
      final nouveauStockCurseur = dernierStockId > stockCurseurActuel
          ? dernierStockId
          : stockCurseurActuel;

      await txn.update(
        DatabaseTables.synchronisationIncrementale,
        {
          'dernier_sous_produit_id': nouveauCurseur,
          'dernier_stock_id': nouveauStockCurseur,
          'date_derniere_synchronisation': DateTime.now().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [1],
      );
    });
  }

  Future<void> _enregistrerSousProduitSansPerte({
    required DatabaseExecutor txn,
    required SousProduit sousProduit,
    required List<dynamic> stocksRecus,
  }) async {
    {
      final criteres = <String>['identifiant = ?'];
      final arguments = <Object?>[sousProduit.id, sousProduit.identifiant];
      if (sousProduit.numero != null && sousProduit.numero!.isNotEmpty) {
        criteres.add('numero = ?');
        arguments.add(sousProduit.numero);
      }

      final conflits = await txn.query(
        DatabaseTables.sousProduit,
        columns: ['id'],
        where: 'id != ? AND (${criteres.join(' OR ')})',
        whereArgs: arguments,
      );

      if (conflits.length > 1) {
        throw StateError(
          'Le sous-produit ${sousProduit.id} correspond à plusieurs '
          'identités locales; aucune ligne n’a été supprimée.',
        );
      }

      if (conflits.isNotEmpty) {
        final ancienId = (conflits.first['id'] as num).toInt();
        final lignesCommande = await txn.rawQuery(
          'SELECT COUNT(*) AS total FROM ${DatabaseTables.shop} '
          'WHERE article_id = ?',
          [ancienId],
        );
        final nombreLignesCommande = (lignesCommande.first['total'] as num)
            .toInt();
        if (nombreLignesCommande > 0) {
          throw StateError(
            'Le numéro du sous-produit ${sousProduit.id} est déjà utilisé '
            'par l’article local $ancienId lié à '
            '$nombreLignesCommande ligne(s) de commande; données préservées.',
          );
        }

        final stocksLocaux = await txn.query(
          DatabaseTables.stock,
          columns: ['point_de_vente_id', 'quantite'],
          where: 'sous_produit_id = ?',
          whereArgs: [ancienId],
        );
        final stocksServeur = <Map<String, int>>[];
        for (final element in stocksRecus) {
          if (element is! Map) continue;
          final stock = Map<String, dynamic>.from(element);
          if (_entier(stock['sous_produit_id']) != sousProduit.id) continue;
          final pointVenteId = _entier(stock['point_de_vente_id']);
          final quantite = _entier(stock['quantite']);
          if (pointVenteId == null || quantite == null) {
            throw const FormatException(
              'Le stock reçu pour la réconciliation est invalide.',
            );
          }
          stocksServeur.add({
            'point_de_vente_id': pointVenteId,
            'quantite': quantite,
          });
        }

        if (!_stocksEgaux(stocksLocaux, stocksServeur)) {
          throw StateError(
            'Le numéro du sous-produit ${sousProduit.id} appartient à '
            'l’article local $ancienId, mais ses stocks diffèrent de ceux '
            'du serveur; données préservées pour réconciliation.',
          );
        }

        // Aucun article de commande ne dépend de cette ancienne ligne et
        // son stock est identique au serveur. La transaction remplace
        // uniquement cette identité de catalogue et ses stocks référentiels.
        await txn.delete(
          DatabaseTables.stock,
          where: 'sous_produit_id = ?',
          whereArgs: [ancienId],
        );
        await txn.delete(
          DatabaseTables.sousProduit,
          where: 'id = ?',
          whereArgs: [ancienId],
        );
      }
    }

    final updated = await txn.update(
      DatabaseTables.sousProduit,
      sousProduit.toMap(),
      where: 'id = ?',
      whereArgs: [sousProduit.id],
    );
    if (updated == 0) {
      await txn.insert(DatabaseTables.sousProduit, sousProduit.toMap());
    }
  }

  bool _stocksEgaux(
    List<Map<String, Object?>> locaux,
    List<Map<String, int>> serveur,
  ) {
    final localParPoint = <int, int>{};
    for (final stock in locaux) {
      final pointId = _entier(stock['point_de_vente_id']);
      final quantite = _entier(stock['quantite']);
      if (pointId == null ||
          quantite == null ||
          localParPoint.containsKey(pointId)) {
        return false;
      }
      localParPoint[pointId] = quantite;
    }

    final serveurParPoint = <int, int>{};
    for (final stock in serveur) {
      final pointId = stock['point_de_vente_id']!;
      if (serveurParPoint.containsKey(pointId)) return false;
      serveurParPoint[pointId] = stock['quantite']!;
    }
    return localParPoint.length == serveurParPoint.length &&
        localParPoint.entries.every(
          (entry) => serveurParPoint[entry.key] == entry.value,
        );
  }

  int? _entier(dynamic valeur) {
    if (valeur is int) return valeur;
    if (valeur is num) return valeur.toInt();
    return int.tryParse(valeur?.toString() ?? '');
  }
}
