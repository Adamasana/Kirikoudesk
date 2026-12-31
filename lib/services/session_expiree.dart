import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';
import '../models/session.dart';

class SessionExpiree {
  static final StreamController<void> _controller =
      StreamController<void>.broadcast();

  static Stream<void> get evenements => _controller.stream;

  static Future<void> signaler() async {
    Session.effacerSessionEnMemoire();
    try {
      final preferences = await SharedPreferences.getInstance().timeout(
        const Duration(seconds: 5),
      );
      for (final key in preferences.getKeys().where(
        (key) => key.startsWith('auth_'),
      )) {
        await preferences.remove(key);
      }
    } catch (_) {
      // Même si le stockage local est indisponible, la session en mémoire est
      // invalidée et l'application peut retourner à l'écran de connexion.
    }
    _controller.add(null);
  }
}
