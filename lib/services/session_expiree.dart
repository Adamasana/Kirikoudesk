import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

class SessionExpiree {
  static final StreamController<void> _controller =
      StreamController<void>.broadcast();

  static Stream<void> get evenements => _controller.stream;

  static Future<void> signaler() async {
    final preferences = await SharedPreferences.getInstance();
    for (final key in preferences.getKeys().where(
      (key) => key.startsWith('auth_'),
    )) {
      await preferences.remove(key);
    }
    _controller.add(null);
  }
}
