import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../core/database/database_helper.dart';
import '../core/database/database_tables.dart';

class OperationBrouillon {
  final String id;
  final Map<String, dynamic> donnees;

  const OperationBrouillon({required this.id, required this.donnees});
}

class OperationBrouillonRepository {
  Future<OperationBrouillon?> obtenir({
    required String type,
    required int utilisateurId,
    required int pointVenteId,
    String reference = '',
  }) async {
    final db = await DatabaseHelper.obtenirBase();
    final rows = await db.query(
      DatabaseTables.operationBrouillon,
      where:
          'type = ? AND utilisateur_id = ? AND point_vente_id = ? AND reference = ?',
      whereArgs: [type, utilisateurId, pointVenteId, reference],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    try {
      return OperationBrouillon(
        id: row['id'] as String,
        donnees: Map<String, dynamic>.from(
          jsonDecode(row['donnees_json'] as String) as Map,
        ),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> enregistrer({
    required String id,
    required String type,
    required int utilisateurId,
    required int pointVenteId,
    String reference = '',
    required Map<String, dynamic> donnees,
  }) async {
    final db = await DatabaseHelper.obtenirBase();
    await db.insert(
      DatabaseTables.operationBrouillon,
      {
        'id': id,
        'type': type,
        'utilisateur_id': utilisateurId,
        'point_vente_id': pointVenteId,
        'reference': reference,
        'donnees_json': jsonEncode(donnees),
        'date_modification': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> supprimer({
    required String type,
    required int utilisateurId,
    required int pointVenteId,
    String reference = '',
  }) async {
    final db = await DatabaseHelper.obtenirBase();
    await db.delete(
      DatabaseTables.operationBrouillon,
      where:
          'type = ? AND utilisateur_id = ? AND point_vente_id = ? AND reference = ?',
      whereArgs: [type, utilisateurId, pointVenteId, reference],
    );
  }
}
