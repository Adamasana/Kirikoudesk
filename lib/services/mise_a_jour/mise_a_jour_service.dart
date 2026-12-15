import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class MiseAJourDesktop {
  final String version;
  final int numeroBuild;
  final Uri urlTelechargement;
  final String sha256;
  final String notes;

  const MiseAJourDesktop({
    required this.version,
    required this.numeroBuild,
    required this.urlTelechargement,
    required this.sha256,
    required this.notes,
  });
}

class MiseAJourService {
  static const _urlManifest =
      'https://kirikoubf.com/api/desktop/updates/latest/';
  static const versionActuelle = String.fromEnvironment(
    'APP_VERSION',
    defaultValue: '1.0.4',
  );
  static const numeroBuildActuel = int.fromEnvironment(
    'APP_BUILD_NUMBER',
    defaultValue: 5,
  );

  final http.Client _client;

  MiseAJourService({http.Client? client}) : _client = client ?? http.Client();

  Future<MiseAJourDesktop?> verifier() async {
    await _nettoyerAnciensTelechargementsTemporaires();
    try {
      final repertoire = await _obtenirRepertoireInstallateurs();
      await _conserverDeuxInstallateursRecents(repertoire);
    } catch (_) {
      // Le contrôle en ligne reste disponible même si le cache local est inaccessible.
    }
    final response = await _client
        .get(
          Uri.parse(_urlManifest),
          headers: const {'Accept': 'application/json'},
        )
        .timeout(const Duration(seconds: 10));
    if (response.statusCode == 404) {
      try {
        final corps = jsonDecode(utf8.decode(response.bodyBytes));
        if (corps is Map && corps['available'] == false) return null;
      } on FormatException {
        // Un 404 HTML indique probablement une route absente, pas une
        // application simplement à jour.
      }
      throw HttpException(
        'Le service de mise à jour est introuvable sur le serveur.',
      );
    }
    if (response.statusCode == 503) {
      throw HttpException(
        'Le service de mise à jour est temporairement indisponible.',
      );
    }
    if (response.statusCode != 200) {
      throw HttpException(
        'Vérification de mise à jour : HTTP ${response.statusCode}.',
      );
    }

    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map) {
      throw const FormatException('Le manifeste de mise à jour est invalide.');
    }
    final version = decoded['version']?.toString() ?? '';
    final build = int.tryParse(decoded['build_number']?.toString() ?? '');
    final fileName = decoded['file_name']?.toString() ?? '';
    final hash = decoded['sha256']?.toString().toLowerCase() ?? '';
    final notes = decoded['release_notes']?.toString() ?? '';
    if (version.isEmpty ||
        build == null ||
        build < 1 ||
        fileName.isEmpty ||
        fileName != Uri.file(fileName).pathSegments.last ||
        !fileName.toLowerCase().endsWith('.exe') ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(hash)) {
      throw const FormatException(
        'Le manifeste ne contient pas une version et un installateur valides.',
      );
    }

    final uriTelechargement = Uri.parse(
      decoded['download_url']?.toString() ?? '',
    );
    if (uriTelechargement.scheme != 'https' ||
        uriTelechargement.host.toLowerCase() != 'kirikoubf.com' ||
        !uriTelechargement.path.startsWith('/media/desktop_updates/')) {
      throw const FormatException(
        'Le lien de téléchargement n’est pas une adresse sécurisée de KirikouBF.',
      );
    }

    if (build <= numeroBuildActuel) return null;
    return MiseAJourDesktop(
      version: version,
      numeroBuild: build,
      urlTelechargement: uriTelechargement,
      sha256: hash,
      notes: notes,
    );
  }

  Future<File> telechargerEtVerifier(
    MiseAJourDesktop miseAJour, {
    void Function(double progression)? onProgression,
  }) async {
    final repertoire = await _obtenirRepertoireInstallateurs();
    final nomVersion = miseAJour.version.replaceAll(
      RegExp(r'[^A-Za-z0-9._-]'),
      '_',
    );
    final fichier = File(
      p.join(
        repertoire.path,
        'KirikouBF-Setup-$nomVersion-build-${miseAJour.numeroBuild}.exe',
      ),
    );

    if (await fichier.exists()) {
      var fichierValide = false;
      try {
        final hashExistant = await sha256.bind(fichier.openRead()).first;
        fichierValide = hashExistant.toString() == miseAJour.sha256;
      } catch (_) {
        // Un fichier illisible ou incomplet sera retéléchargé ci-dessous.
      }
      if (fichierValide) {
        try {
          await fichier.setLastModified(DateTime.now());
        } on FileSystemException {
          // La date n'est qu'un repère de nettoyage; le fichier reste utilisable.
        }
        await _conserverDeuxInstallateursRecents(
          repertoire,
          prioritaire: fichier.path,
        );
        return fichier;
      }
      await fichier.delete();
    }

    final request = http.Request('GET', miseAJour.urlTelechargement);
    final response = await _client
        .send(request)
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      await response.stream.drain<void>();
      throw HttpException(
        'Téléchargement de la mise à jour refusé : HTTP ${response.statusCode}.',
      );
    }

    final longueur = response.contentLength;
    if (longueur != null && (longueur <= 0 || longueur > 250 * 1024 * 1024)) {
      await response.stream.drain<void>();
      throw const FormatException('La taille de l’installateur est invalide.');
    }

    final fichierPartiel = File('${fichier.path}.download');
    if (await fichierPartiel.exists()) await fichierPartiel.delete();
    final output = fichierPartiel.openWrite();
    var recus = 0;
    try {
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 30),
      )) {
        recus += chunk.length;
        if (recus > 250 * 1024 * 1024) {
          throw const FormatException(
            'L’installateur dépasse la taille autorisée.',
          );
        }
        output.add(chunk);
        if (longueur != null && longueur > 0) {
          onProgression?.call((recus / longueur).clamp(0.0, 1.0));
        }
      }
      await output.flush();
      await output.close();
      if (longueur != null && recus != longueur) {
        throw const FormatException(
          'Le téléchargement de l’installateur est incomplet.',
        );
      }
      final hashTelecharge = await sha256.bind(fichierPartiel.openRead()).first;
      if (hashTelecharge.toString() != miseAJour.sha256) {
        throw const FormatException(
          'La vérification de sécurité de l’installateur a échoué.',
        );
      }
      await fichierPartiel.rename(fichier.path);
      await _conserverDeuxInstallateursRecents(
        repertoire,
        prioritaire: fichier.path,
      );
      return fichier;
    } catch (_) {
      try {
        await output.close();
      } catch (_) {}
      if (await fichierPartiel.exists()) await fichierPartiel.delete();
      rethrow;
    }
  }

  Future<Directory> _obtenirRepertoireInstallateurs() async {
    final support = await getApplicationSupportDirectory();
    final repertoire = Directory(p.join(support.path, 'desktop_updates'));
    await repertoire.create(recursive: true);
    return repertoire;
  }

  Future<void> _conserverDeuxInstallateursRecents(
    Directory repertoire, {
    String? prioritaire,
  }) async {
    final installateurs = <File>[];
    await for (final entree in repertoire.list(followLinks: false)) {
      if (entree is File && entree.path.endsWith('.download')) {
        try {
          await entree.delete();
        } on FileSystemException {
          // Ignorer un fichier temporairement utilisé par Windows.
        }
        continue;
      }
      if (entree is File &&
          RegExp(
            r'^KirikouBF-Setup-.+\.exe$',
          ).hasMatch(p.basename(entree.path))) {
        installateurs.add(entree);
      }
    }
    final dates = <String, DateTime>{};
    for (final fichier in installateurs) {
      dates[fichier.path] = await fichier.lastModified();
    }
    installateurs.sort((a, b) {
      if (a.path == prioritaire) return -1;
      if (b.path == prioritaire) return 1;
      return dates[b.path]!.compareTo(dates[a.path]!);
    });
    for (final ancien in installateurs.skip(2)) {
      try {
        await ancien.delete();
      } on FileSystemException {
        // Un fichier utilisé par Windows sera retiré au prochain nettoyage.
      }
    }
  }

  Future<void> _nettoyerAnciensTelechargementsTemporaires() async {
    try {
      final temporaire = Directory.systemTemp;
      await for (final entree in temporaire.list(followLinks: false)) {
        if (entree is File &&
            RegExp(
              r'^KirikouBF-Setup-\d+(?:\.\d+){1,3}\.exe$',
            ).hasMatch(p.basename(entree.path))) {
          try {
            await entree.delete();
          } on FileSystemException {
            // Ignorer un fichier temporairement utilisé par Windows.
          }
        }
      }
    } on FileSystemException {
      // Le contrôle de mise à jour doit continuer même si TEMP est inaccessible.
    }
  }

  Future<void> lancerInstallateurEtFermer(File installateur) async {
    await Process.start(installateur.path, const [
      '/NORESTART',
    ], mode: ProcessStartMode.detached);
    exit(0);
  }

  void fermer() => _client.close();
}
