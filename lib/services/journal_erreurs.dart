import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'rapport_erreurs_service.dart';

/// Journal technique indépendant de la base métier.
/// Les données fournies doivent être expurgées des secrets par l'appelant.
class JournalErreurs {
  static const int _tailleMax = 1024 * 1024;
  static const int _tailleEntreeMax = 4000;

  static String _masquerSecrets(String valeur) => valeur
      .replaceAll(
        RegExp(
          r'(?i)(password|passwd|mot\s*de\s*passe|token|authorization|api[_-]?key|secret)(\s*[:=]\s*)[^\s,;]+',
        ),
        r'$1$2[masqué]',
      )
      .replaceAll(
        RegExp(r'(?i)(Bearer|Token)\s+[A-Za-z0-9._~+/=-]+'),
        r'$1 [masqué]',
      );

  static Future<void> enregistrer({
    required String type,
    required String service,
    required Object erreur,
    StackTrace? stackTrace,
    Map<String, Object?> contexte = const {},
  }) async {
    try {
      final dir = await getApplicationSupportDirectory();
      final file = File(p.join(dir.path, 'kirikoubf-errors.jsonl'));
      if (await file.exists() && await file.length() > 0) {
        final lignes = await file.readAsLines();
        final limite = DateTime.now().toUtc().subtract(
          const Duration(hours: 1),
        );
        for (final ligne in lignes.reversed.take(200)) {
          try {
            final precedent = jsonDecode(ligne) as Map<String, dynamic>;
            final date = DateTime.tryParse(
              precedent['date_utc']?.toString() ?? '',
            );
            if (precedent['type'] == type &&
                precedent['service'] == service &&
                precedent['erreur'] == erreur.toString() &&
                date != null &&
                date.isAfter(limite)) {
              return;
            }
          } catch (_) {
            continue;
          }
        }
      }
      if (await file.exists() && await file.length() >= _tailleMax) {
        final previous = File('${file.path}.1');
        if (await previous.exists()) await previous.delete();
        await file.rename(previous.path);
      }
      final entry = <String, Object?>{
        'date_utc': DateTime.now().toUtc().toIso8601String(),
        'type': type,
        'service': service,
        'erreur': _masquerSecrets(erreur.toString()),
        if (stackTrace != null) 'stack': _masquerSecrets(stackTrace.toString()),
        'contexte': contexte,
      };
      var line = jsonEncode(entry);
      if (line.length > _tailleEntreeMax) {
        line = jsonEncode({
          ...entry,
          'stack': null,
          'erreur': 'Détails tronqués',
        });
      }
      await file.writeAsString('$line\n', mode: FileMode.append, flush: true);
      await RapportErreursService.ajouter({
        'date_utc': entry['date_utc'],
        'type': type,
        'service': service,
        'message': _masquerSecrets(erreur.toString()),
        'pile': _masquerSecrets(stackTrace?.toString() ?? ''),
      });
    } catch (_) {
      // Le journal ne doit jamais masquer l'erreur métier initiale.
    }
  }
}
