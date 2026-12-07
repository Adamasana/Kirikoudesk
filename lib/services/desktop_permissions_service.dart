import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/desktop_permissions.dart';
import 'api/api_client.dart';

class DesktopPermissionsService {
  static const _cleCache = 'desktop_permissions_cache';
  final ApiClient _api;

  DesktopPermissionsService({ApiClient? api}) : _api = api ?? ApiClient();

  Future<DesktopPermissions> charger({bool utiliserCacheHorsLigne = true}) async {
    try {
      final resultat = await _api.get('/desktop-permissions/');
      final permissions = DesktopPermissions.fromJson(resultat);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cleCache, jsonEncode(permissions.toJson()));
      return permissions;
    } on ApiException catch (e) {
      if (e.statusCode == 401 || e.statusCode == 403) {
        return DesktopPermissions.fromJson(const <String, dynamic>{});
      }
      if (!utiliserCacheHorsLigne) rethrow;
    } catch (_) {
      if (!utiliserCacheHorsLigne) rethrow;
    }
    {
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
    }
  }

  Future<void> fermer() async => _api.fermer();
}
