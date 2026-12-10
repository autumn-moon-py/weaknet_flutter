import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'control/control_server.dart';
import 'core/palette.dart';
import 'data/repositories/profile_repository.dart';
import 'data/repositories/settings_repository.dart';
import 'data/repositories/vpn_repository.dart';
import 'data/services/prefs_service.dart';
import 'data/services/vpn_channel_service.dart';
import 'ui/features/home/home_view.dart';
import 'ui/features/home/home_view_model.dart';

/// 调试构建下启动的本地控制面，供 CLI / MCP 调用。
ControlServer? _controlServer;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await PrefsService.create();

  // 组合根：Service / Repository 只装配一次，避免 build 时重建
  final vpnRepository = VpnRepository(VpnChannelService());
  final profileRepository = ProfileRepository(prefs);
  final settingsRepository = SettingsRepository(prefs);

  // 仅 debug 构建开放控制面；自动化场景用 release 包时，
  // 可用 --dart-define=WEAKNET_CONTROL=true 显式打开（仍只监听 127.0.0.1）。
  const forceControl = bool.fromEnvironment('WEAKNET_CONTROL', defaultValue: false);
  if (kDebugMode || forceControl) {
    _controlServer = await ControlServer.start(
      vpn: vpnRepository,
      profiles: profileRepository,
    );
    debugPrint(
      _controlServer == null
          ? '控制面未启动（端口 ${ControlServer.defaultPort} 可能被占用）'
          : '控制面已启动: 127.0.0.1:${ControlServer.defaultPort}',
    );
  }

  runApp(
    WeakNetApp(
      vpnRepository: vpnRepository,
      profileRepository: profileRepository,
      settingsRepository: settingsRepository,
    ),
  );
}

class WeakNetApp extends StatelessWidget {
  const WeakNetApp({
    super.key,
    required this.vpnRepository,
    required this.profileRepository,
    required this.settingsRepository,
  });

  final VpnRepository vpnRepository;
  final ProfileRepository profileRepository;
  final SettingsRepository settingsRepository;

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        Provider<VpnRepository>.value(value: vpnRepository),
        Provider<ProfileRepository>.value(value: profileRepository),
        Provider<SettingsRepository>.value(value: settingsRepository),
        ChangeNotifierProvider(
          create: (_) => HomeViewModel(
            vpn: vpnRepository,
            profiles: profileRepository,
            settings: settingsRepository,
          )..load(),
        ),
      ],
      child: MaterialApp(
        title: 'WeakNet',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(
            seedColor: Palette.primary,
            brightness: Brightness.light,
          ),
          scaffoldBackgroundColor: Colors.white,
          appBarTheme: const AppBarTheme(
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
          ),
        ),
        home: const HomeView(),
      ),
    );
  }
}
