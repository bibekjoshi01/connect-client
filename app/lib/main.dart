import 'package:flutter/widgets.dart';

import 'app/connect_app.dart';
import 'app/theme_preferences.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const preferences = ThemePreferences();
  final theme = await preferences.read();
  runApp(ConnectApp(initialThemeMode: theme, themePreferences: preferences));
}
