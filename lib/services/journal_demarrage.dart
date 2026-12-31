import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Journal de démarrage autonome : il n'utilise ni SQLite, ni SharedPreferences,
/// ni plugin Flutter. Il peut donc enregistrer les étapes avant l'ouverture DB.
class JournalDemarrage {
  static Future<void> _queue = Future<void>.value();
  static const int _tailleMax = 1024 * 1024;

  static Future<void> ecrire(String etape, {String? detail}) {
    _queue = _queue.then((_) => _ecrireUneLigne(etape, detail: detail));
    return _queue;
  }

  static Future<void> _ecrireUneLigne(String etape, {String? detail}) async {
    try {
      final appData = Platform.environment['APPDATA'];
      final profil = Platform.environment['USERPROFILE'];
      final racine = (appData != null && appData.isNotEmpty)
          ? appData
          : (profil != null && profil.isNotEmpty
                ? '$profil${Platform.pathSeparator}AppData${Platform.pathSeparator}Roaming'
                : Directory.systemTemp.path);
      final dossier = Directory(
        '$racine${Platform.pathSeparator}KirikouBF${Platform.pathSeparator}Logs',
      );
      await dossier.create(recursive: true);
      final fichier = File(
        '${dossier.path}${Platform.pathSeparator}demarrage.jsonl',
      );
      if (await fichier.exists() && await fichier.length() >= _tailleMax) {
        final ancien = File('${fichier.path}.1');
        if (await ancien.exists()) await ancien.delete();
        await fichier.rename(ancien.path);
      }
      final ligne = jsonEncode({
        'date_utc': DateTime.now().toUtc().toIso8601String(),
        'etape': etape,
        if (detail != null && detail.isNotEmpty) 'detail': _nettoyer(detail),
      });
      await fichier.writeAsString(
        '$ligne\n',
        mode: FileMode.append,
        flush: true,
      );
    } catch (_) {
      // Le diagnostic ne doit jamais bloquer l'affichage ni le démarrage.
    }
  }

  static String _nettoyer(String texte) => texte
      .replaceAll(
        RegExp(
          r'(password|passwd|token|authorization|secret)(\s*[:=]\s*)[^\s,;]+',
          caseSensitive: false,
        ),
        r'$1$2[masqué]',
      )
      .replaceAll(
        RegExp(r'(Bearer|Token)\s+\S+', caseSensitive: false),
        r'$1 [masqué]',
      );
}
