import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'database_migrations.dart';

class DatabaseHelper {
  static const String nomBase = 'kirikoubf.db';
  static const int versionBase = 7;

  static Database? _base;
  static Future<Database>? _ouvertureEnCours;
  static bool _baseReconstruite = false;
  static String? _cheminBaseActif;
  static Object? _erreurBaseReparee;
  static StackTrace? _pileErreurBaseReparee;

  const DatabaseHelper._();

  // ============================================================
  // CHEMIN UNIQUE DE LA BASE SQLITE
  // ============================================================

  static Future<String> obtenirCheminBase() async {
    final dossierApplication = await getApplicationSupportDirectory();

    final dossierBase = Directory(p.join(dossierApplication.path, 'KirikouBF'));

    await dossierBase.create(recursive: true);

    return p.join(dossierBase.path, nomBase);
  }

  // ============================================================
  // OUVERTURE DE LA BASE
  // ============================================================

  static Future<Database> obtenirBase() {
    if (_base != null && _base!.isOpen) {
      return Future.value(_base!);
    }

    final ouvertureExistante = _ouvertureEnCours;
    if (ouvertureExistante != null) return ouvertureExistante;

    late final Future<Database> ouverture;
    ouverture = _ouvrirEtVerifier().whenComplete(() {
      if (identical(_ouvertureEnCours, ouverture)) {
        _ouvertureEnCours = null;
      }
    });
    _ouvertureEnCours = ouverture;
    return ouverture;
  }

  /// Ouvre la base, puis la reconstruit une seule fois si SQLite confirme
  /// qu'elle est corrompue ou illisible. Une erreur réseau n'arrive jamais
  /// dans ce chemin et ne peut donc pas effacer les données locales.
  static Future<Database> obtenirBaseAvecRecuperation() async {
    try {
      return await obtenirBase();
    } catch (erreur, pile) {
      if (!_estCorruptionSQLite(erreur)) rethrow;
      _erreurBaseReparee = erreur;
      _pileErreurBaseReparee = pile;
      await reinitialiserBase();
      _baseReconstruite = true;
      return obtenirBase();
    }
  }

  static bool get baseReconstruite => _baseReconstruite;
  static Object? get erreurBaseReparee => _erreurBaseReparee;
  static StackTrace? get pileErreurBaseReparee => _pileErreurBaseReparee;

  static void confirmerBaseReconstruite() {
    _baseReconstruite = false;
  }

  static String? get cheminBaseActif => _cheminBaseActif;

  static bool _estCorruptionSQLite(Object erreur) {
    final texte = erreur.toString().toLowerCase();
    return texte.contains('database disk image is malformed') ||
        texte.contains('file is not a database') ||
        texte.contains('sqlite_corrupt') ||
        texte.contains('sqlite_notadb') ||
        texte.contains('database is malformed') ||
        texte.contains('file is encrypted or is not a database');
  }

  static bool peutProposerReinitialisation(Object erreur) {
    if (_estCorruptionSQLite(erreur)) return true;
    if (erreur is! DatabaseException) return false;
    final texte = erreur.toString().toLowerCase();
    if (texte.contains('locked') ||
        texte.contains('busy') ||
        texte.contains('readonly') ||
        texte.contains('read-only') ||
        texte.contains('permission denied') ||
        texte.contains('unable to open')) {
      return false;
    }
    return texte.contains('no such table') ||
        texte.contains('migration') ||
        texte.contains('sqlite_error') ||
        texte.contains('sqliteexception');
  }

  static Future<Database> _ouvrirEtVerifier() async {
    _cheminBaseActif = null;
    final cheminBase = await obtenirCheminBase().timeout(
      const Duration(seconds: 20),
      onTimeout: () => throw TimeoutException(
        'Le chemin des données locales n’a pas pu être déterminé à temps.',
      ),
    );
    _cheminBaseActif = cheminBase;

    debugPrint('BASE SQLITE ACTIVE : $cheminBase');

    Database? db;
    try {
      db = await openDatabase(
        cheminBase,
        version: versionBase,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON');
          await db.execute('PRAGMA busy_timeout = 5000');
        },
        onCreate: (db, version) async {
          debugPrint('Création de la nouvelle base SQLite');
          await DatabaseMigrations.onCreate(db);
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          debugPrint('Migration SQLite : $oldVersion vers $newVersion');
          await DatabaseMigrations.onUpgrade(db, oldVersion, newVersion);
        },
      );

      await DatabaseMigrations.creerTableSynchronisationIncrementale(db);
      _base = db;
      debugPrint('Table synchronisation_incrementale vérifiée.');
      return db;
    } catch (_) {
      if (db != null && db.isOpen) {
        try {
          await db.close();
        } catch (_) {}
      }
      _base = null;
      rethrow;
    }
  }

  /// Réinitialisation réservée au parcours de récupération SQLite.
  /// Supprime aussi les fichiers temporaires WAL/SHM de SQLite.
  static Future<void> reinitialiserBase() async {
    final ouvertureExistante = _ouvertureEnCours;
    if (ouvertureExistante != null) {
      try {
        await ouvertureExistante;
      } catch (_) {}
    }
    await fermerBase();
    final cheminBase = await obtenirCheminBase();
    for (final chemin in [cheminBase, '$cheminBase-wal', '$cheminBase-shm']) {
      final fichier = File(chemin);
      if (await fichier.exists()) await fichier.delete();
    }
    _baseReconstruite = true;
  }

  // ============================================================
  // FERMETURE DE LA BASE
  // ============================================================

  static Future<void> fermerBase() async {
    if (_base != null && _base!.isOpen) {
      await _base!.close();
    }

    _base = null;
  }
}
