import 'dart:async';
import 'dart:convert';
import '../../core/database/database_helper.dart';
import '../../core/database/database_tables.dart';
import '../../models/commande.dart';
import '../../models/session.dart';
import '../../repositories/commande_repository.dart';
import '../api/api_client.dart';
import '../journal_erreurs.dart';
import '../rapport_erreurs_service.dart';
import 'commande_sync_service.dart';
import 'donnees_reference_service.dart';

/// Répare le catalogue uniquement après une connexion réussie au compte.
/// Ce service n'est pas utilisé par le bouton d'envoi des commandes.
class SynchronisationConnexionService {
  static bool _enCours = false;

  final CommandeRepository _commandes;
  final ApiClient _api;
  late final CommandeSyncService _syncCommandes;
  late final DonneesReferenceService _references;

  SynchronisationConnexionService({
    CommandeRepository? commandes,
    ApiClient? api,
  }) : _commandes = commandes ?? const CommandeRepository(),
       _api = api ?? ApiClient() {
    _syncCommandes = CommandeSyncService(
      apiClient: _api,
      commandeRepository: _commandes,
    );
    _references = DonneesReferenceService(apiClient: _api);
  }

  Future<String> synchroniserApresConnexion() async {
    if (_enCours) return 'La synchronisation de connexion est déjà en cours.';
    _enCours = true;
    var commandesEnvoyees = 0;
    var commandesSignalees = 0;
    try {
      // Sur un poste partagé, ne jamais envoyer sous le compte courant une
      // commande créée par un autre utilisateur Windows/Django.
      final sessionCourante = await Session.fromPreferences();
      final commandesLocales = await _commandes
          .obtenirEnAttenteSynchronisation();
      for (final commande in commandesLocales) {
        if (commande.encaissePar == sessionCourante?.utilisateurId) continue;
        try {
          await _signalerEtSupprimerCommande(
            commande,
            StateError('Commande locale d’un autre compte utilisateur.'),
            typeRapport: 'commande_autre_compte_non_synchronisee',
          );
          commandesSignalees++;
        } catch (erreur, pile) {
          await JournalErreurs.enregistrer(
            type: 'commande_autre_compte',
            service: 'signalement avant changement de compte',
            erreur: erreur,
            stackTrace: pile,
            contexte: {'commande_locale': commande.idLocal},
          );
          if (commande.id != null) {
            await _commandes.supprimerCommandeNonSynchroniseeDernierRecours(
              commande.id!,
            );
          }
        }
      }
      try {
        await _references.synchroniserPointsDeVente();
        await _references.synchroniserEquipes();
        final compte = await _references.synchroniserCatalogue();
        final message =
            'Catalogue synchronisé à la connexion : '
            '${compte['produits']} produits, '
            '${compte['sous_produits']} sous-produits et '
            '${compte['stocks']} stocks.';
        await _envoyerResume(message);
        return message;
      } catch (erreur, pile) {
        await JournalErreurs.enregistrer(
          type: 'catalogue_initial',
          service: 'premier essai catalogue; lancement du secours',
          erreur: erreur,
          stackTrace: pile,
        );
      }

      final enAttente = await _commandes.obtenirEnAttenteSynchronisation();
      for (final commande in enAttente) {
        try {
          await _syncCommandes.synchroniserCommande(commande);
          commandesEnvoyees++;
        } catch (erreur) {
          try {
            await _signalerEtSupprimerCommande(commande, erreur);
            commandesSignalees++;
          } catch (erreurTelegram, pileTelegram) {
            await JournalErreurs.enregistrer(
              type: 'commande_non_synchronisee',
              service: 'Telegram avant purge de secours',
              erreur: erreurTelegram,
              stackTrace: pileTelegram,
              contexte: {'commande_locale': commande.idLocal},
            );
          }
        }
      }

      // Dernier recours explicitement autorisé : si une commande est encore
      // locale, elle n’a pas été confirmée par Django. Sa copie Telegram a été
      // tentée avant cette suppression.
      final commandesPerdues = await _commandes
          .supprimerCommandesNonSynchroniseesDernierRecours();

      try {
        await _references.synchroniserPointsDeVente();
        await _references.synchroniserEquipes();
        final compte = await _references.synchroniserCatalogue(
          purgeComplete: true,
        );
        final resume =
            'Récupération terminée après conflit du catalogue. '
            'Commandes envoyées : $commandesEnvoyees; '
            'commandes refusées envoyées à Telegram puis retirées : '
            '$commandesSignalees; commandes non envoyées supprimées en dernier recours : '
            '$commandesPerdues. Catalogue rechargé : '
            '${compte['produits']} produits, '
            '${compte['sous_produits']} sous-produits, '
            '${compte['stocks']} stocks.';
        await _envoyerResume(resume);
        return resume;
      } catch (erreur, pile) {
        await JournalErreurs.enregistrer(
          type: 'catalogue_final',
          service: 'synchronisation après connexion',
          erreur: erreur,
          stackTrace: pile,
        );
        unawaited(
          RapportErreursService.ajouter({
            'date_utc': DateTime.now().toUtc().toIso8601String(),
            'type': 'synchronisation_refusee',
            'service': 'catalogue après connexion',
            'message': erreur.toString(),
            'pile': pile.toString(),
          }),
        );
        throw SynchronisationConnexionException(
          'Les commandes ont été traitées, mais le catalogue n’a pas pu être rechargé : $erreur',
          cause: erreur,
        );
      }
    } on SynchronisationConnexionException catch (erreur) {
      unawaited(
        _envoyerResume(
          'Synchronisation de connexion interrompue : ${erreur.message}',
        ),
      );
      rethrow;
    } catch (erreur) {
      unawaited(
        _envoyerResume('Synchronisation de connexion refusée : $erreur'),
      );
      rethrow;
    } finally {
      _enCours = false;
    }
  }

  Future<void> _signalerEtSupprimerCommande(
    Commande commande,
    Object erreur, {
    String typeRapport = 'commande_refusee',
  }) async {
    if (commande.id == null) {
      throw SynchronisationConnexionException(
        'Une commande refusée n’a pas d’identifiant local; elle est conservée.',
        cause: erreur,
      );
    }
    final rapport = await _construireRapportCommande(commande, erreur);
    final parties = _decouper(rapport, 2800);
    try {
      for (var index = 0; index < parties.length; index++) {
        await RapportErreursService.envoyerEtAttendreCanal(
          type: typeRapport,
          service: '${commande.idLocal} (${index + 1}/${parties.length})',
          message: parties[index],
        );
      }
    } catch (e) {
      throw SynchronisationConnexionException(
        'Telegram n’a pas confirmé le rapport de la commande ${commande.idLocal}. '
        'La commande est conservée localement; vérifie la connexion puis reconnecte-toi.',
        cause: e,
      );
    }
    await _commandes.supprimerApresRefusSignaleTelegram(
      commande.id!,
      idLocal: commande.idLocal,
    );
  }

  Future<String> _construireRapportCommande(
    Commande commande,
    Object erreur,
  ) async {
    final db = await DatabaseHelper.obtenirBase();
    final shops = await _commandes.obtenirShopsParCommande(commande.id!);
    final session = await Session.fromPreferences();
    final articles = <Map<String, Object?>>[];
    for (final shop in shops) {
      final articleId = _toInt(shop['article_id']);
      Map<String, Object?> sousProduit = const {};
      Map<String, Object?> produit = const {};
      if (articleId != null) {
        final variantes = await db.query(
          DatabaseTables.sousProduit,
          where: 'id = ?',
          whereArgs: [articleId],
          limit: 1,
        );
        if (variantes.isNotEmpty) {
          sousProduit = variantes.first;
          final produits = await db.query(
            DatabaseTables.produit,
            where: 'id = ?',
            whereArgs: [sousProduit['produit_id']],
            limit: 1,
          );
          if (produits.isNotEmpty) produit = produits.first;
        }
      }
      articles.add({
        'article_local_id': articleId,
        'produit': produit['nom'] ?? 'Produit local ${articleId ?? 'inconnu'}',
        'identifiant': sousProduit['identifiant'] ?? '',
        'numero': sousProduit['numero'] ?? '',
        'couleur': shop['couleur'] ?? sousProduit['couleur'] ?? '',
        'pointure': shop['pointure'] ?? sousProduit['pointure'] ?? '',
        'quantite': shop['quantite'],
        'prix_unitaire': shop['prix'],
        'montant_ligne': shop['montant'],
      });
    }
    final entete = <String, Object?>{
      'commande_locale': commande.idLocal,
      'date_validation': commande.dateValidation?.toIso8601String(),
      'point_de_vente_id': session?.pointVenteId,
      'client': commande.nom,
      'telephone': commande.telephone,
      'ville': commande.ville,
      'deplacement': commande.deplacement,
      'montant': commande.montant,
      'remise': commande.remise,
      'livraison': commande.livraison,
      'total': commande.total,
      'payer': commande.payer,
      'articles': articles,
      'motif_refus': erreur.toString(),
    };
    return const JsonEncoder.withIndent('  ').convert(entete);
  }

  List<String> _decouper(String texte, int limite) {
    if (texte.length <= limite) return [texte];
    final lignes = texte.split('\n');
    final resultats = <String>[];
    var courant = '';
    for (final ligne in lignes) {
      final prochaine = courant.isEmpty ? ligne : '$courant\n$ligne';
      if (prochaine.length > limite && courant.isNotEmpty) {
        resultats.add(courant);
        courant = ligne;
      } else {
        courant = prochaine;
      }
    }
    if (courant.isNotEmpty) resultats.add(courant);
    return resultats;
  }

  Future<void> _envoyerResume(String resume) async {
    await RapportErreursService.ajouter({
      'date_utc': DateTime.now().toUtc().toIso8601String(),
      'type': 'synchronisation_connexion',
      'service': 'catalogue',
      'message': resume,
      'pile': '',
    });
  }

  int? _toInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '');
  }

  void fermer() {
    _api.fermer();
  }
}

class SynchronisationConnexionException implements Exception {
  final String message;
  final Object? cause;
  const SynchronisationConnexionException(this.message, {this.cause});
  @override
  String toString() => message;
}
