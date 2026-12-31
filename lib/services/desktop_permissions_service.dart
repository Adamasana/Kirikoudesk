import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/desktop_permissions.dart';
import 'api/api_client.dart';

class DesktopPermissionsService {
  static const _cleCache = 'desktop_permissions_cache';
  final ApiClient _api;

  DesktopPermissionsService({ApiClient? api}) : _api = api ?? ApiClient();

  Future<DesktopPermissions> charger({
    bool utiliserCacheHorsLigne = true,
  }) async {
    try {
      final resultat = await _api.get('/desktop-permissions/');
      final permissions = DesktopPermissions.fromJson(resultat);
      try {
        final prefs = await SharedPreferences.getInstance().timeout(
          const Duration(seconds: 5),
        );
        await prefs.setString(_cleCache, jsonEncode(permissions.toJson()));
      } catch (_) {
        // L'autorisation reçue de Django reste utilisable même si son cache
        // local ne peut pas être écrit sur ce poste.
      }
      return permissions;
    } on ApiException catch (e) {
      if (e.statusCode == 401 || e.statusCode == 403) {
        return DesktopPermissions.fromJson(const <String, dynamic>{});
      }
      if (!utiliserCacheHorsLigne) rethrow;
    } catch (_) {
      if (!utiliserCacheHorsLigne) rethrow;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final donnees = prefs.getString(_cleCache);
      if (donnees == null) {
        return DesktopPermissions.fromJson(const <String, dynamic>{});
      }
      try {
        return DesktopPermissions.fromJson(
          Map<String, dynamic>.from(jsonDecode(donnees) as Map),
        );
      } catch (_) {
        return DesktopPermissions.fromJson(const <String, dynamic>{});
      }
    } catch (_) {
      return DesktopPermissions.fromJson(const <String, dynamic>{});
    }
  }

  Future<void> fermer() async => _api.fermer();
}
