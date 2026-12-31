import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/session.dart';
import 'rapport_erreurs_service.dart';

/// Journal technique indépendant de la base métier.
/// Les données fournies doivent être expurgées des secrets par l'appelant.
class JournalErreurs {
  static const int _tailleMax = 1024 * 1024;
  static const int _tailleEntreeMax = 4000;

  static String _masquerSecrets(String valeur) => valeur
      .replaceAll(
        RegExp(
          r'(password|passwd|mot\s*de\s*passe|token|authorization|api[_-]?key|secret)(\s*[:=]\s*)[^\s,;]+',
          caseSensitive: false,
        ),
        r'$1$2[masqué]',
      )
      .replaceAll(
        RegExp(r'(Bearer|Token)\s+[A-Za-z0-9._~+/=-]+', caseSensitive: false),
        r'$1 [masqué]',
      );

  static Object? _nettoyerContexte(Object? valeur) {
    if (valeur is String) return _masquerSecrets(valeur);
    if (valeur is Map) {
      return {
        for (final entree in valeur.entries)
          entree.key.toString(): _nettoyerContexte(entree.value),
      };
    }
    if (valeur is Iterable) {
      return valeur.map(_nettoyerContexte).toList();
    }
    if (valeur == null || valeur is num || valeur is bool) return valeur;
    return _masquerSecrets(valeur.toString());
  }

  static Future<Map<String, Object?>> _contexteAvecCompte(
    Map<String, Object?> contexte,
  ) async {
    final resultat = Map<String, Object?>.from(
      _nettoyerContexte(contexte) as Map,
    );
    // Une connexion peut être acceptée alors que Windows refuse d'enregistrer
    // les préférences. Dans ce cas, utiliser la session active en mémoire afin
    // que le rapport Telegram identifie quand même le compte concerné.
    final session = Session.sessionEnMemoire;
    if (session != null) {
      final nom = '${session.prenom} ${session.nom}'.trim();
      resultat.addAll({
        'email_compte': session.email,
        'nom_compte': nom.isEmpty ? session.username : nom,
        'boutique': session.boutiqueNom,
        'point_de_vente': session.ville,
        'quartier': session.quartier,
        'user_id': session.userId,
        if (session.pointVenteId != null)
          'point_de_vente_id': session.pointVenteId,
      });
    }
    try {
      final preferences = await SharedPreferences.getInstance().timeout(
        const Duration(seconds: 3),
      );
      void ajouterTexte(String cleRapport, String clePreference) {
        if (resultat[cleRapport] != null) return;
        final valeur = preferences.get(clePreference);
        if (valeur is String && valeur.isNotEmpty) {
          resultat[cleRapport] = valeur;
        }
      }

      ajouterTexte('email_compte', 'auth_email');
      ajouterTexte('nom_compte', 'auth_username');
      ajouterTexte('boutique', 'auth_boutique_nom');
      ajouterTexte('point_de_vente', 'auth_ville');
      ajouterTexte('quartier', 'auth_quartier');
      final userId = preferences.get('auth_django_user_id');
      if (userId is int) resultat.putIfAbsent('user_id', () => userId);
      final pointVenteId = preferences.get('auth_point_vente_id');
      if (pointVenteId is int) {
        resultat.putIfAbsent('point_de_vente_id', () => pointVenteId);
      }
    } catch (_) {
      // Le journal garde les autres détails si la session ne peut pas être lue.
    }
    return resultat;
  }

  static Future<void> enregistrer({
    required String type,
    required String service,
    required Object erreur,
    StackTrace? stackTrace,
    Map<String, Object?> contexte = const {},
  }) async {
    try {
      final contexteNettoye = await _contexteAvecCompte(contexte);
      final entry = <String, Object?>{
        'date_utc': DateTime.now().toUtc().toIso8601String(),
        'type': type,
        'service': service,
        'erreur': _masquerSecrets(erreur.toString()),
        if (stackTrace != null) 'stack': _masquerSecrets(stackTrace.toString()),
        'contexte': contexteNettoye,
      };
      var line = jsonEncode(entry);
      if (line.length > _tailleEntreeMax) {
        line = jsonEncode({
          ...entry,
          'stack': null,
          'erreur': 'Détails tronqués',
        });
      }

      // Le journal local facilite le diagnostic sur le poste, mais un refus
      // d'écriture ne doit pas empêcher l'envoi au canal des logs.
      var dejaJournalise = false;
      try {
        final dir = await getApplicationSupportDirectory();
        final file = File(p.join(dir.path, 'kirikoubf-errors.jsonl'));
        if (await file.exists() && await file.length() > 0) {
          final lignes = await file.readAsLines();
          final limite = DateTime.now().toUtc().subtract(
            const Duration(hours: 1),
          );
          for (final ligneExistante in lignes.reversed.take(200)) {
            try {
              final precedent =
                  jsonDecode(ligneExistante) as Map<String, dynamic>;
              final date = DateTime.tryParse(
                precedent['date_utc']?.toString() ?? '',
              );
              if (precedent['type'] == type &&
                  precedent['service'] == service &&
                  precedent['erreur'] == erreur.toString() &&
                  jsonEncode(precedent['contexte'] ?? const {}) ==
                      jsonEncode(contexteNettoye) &&
                  date != null &&
                  date.isAfter(limite)) {
                dejaJournalise = true;
                break;
              }
            } catch (_) {
              continue;
            }
          }
        }
        if (!dejaJournalise) {
          if (await file.exists() && await file.length() >= _tailleMax) {
            final previous = File('${file.path}.1');
            if (await previous.exists()) await previous.delete();
            await file.rename(previous.path);
          }
          await file.writeAsString(
            '$line\n',
            mode: FileMode.append,
            flush: true,
          );
        }
      } catch (_) {
        // La boîte d'envoi Telegram est indépendante du journal JSONL local.
      }
      if (dejaJournalise) return;

      await RapportErreursService.ajouter({
        'date_utc': entry['date_utc'],
        'type': type,
        'service': service,
        'message': _masquerSecrets(erreur.toString()),
        'pile': _masquerSecrets(stackTrace?.toString() ?? ''),
        'contexte': entry['contexte'],
      });
    } catch (_) {
      // Le journal ne doit jamais masquer l'erreur métier initiale.
    }
  }
}
