import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'app.dart';
import 'config/app_config.dart';

/// Entry: landscape + immersive sticky + wakelock, then Splash → Login → /tv.
///
/// Microsoft SSO inside WebView is intentionally not used.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

  await dotenv.load(fileName: '.env');
  await WakelockPlus.enable();

  final config = AppConfig.fromEnv();
  runApp(PortalTvApp(config: config));
}
