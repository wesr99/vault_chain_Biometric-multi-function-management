import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/vault_controller.dart';
import 'home_screen.dart';
import 'master_unlock_screen.dart';
import 'setup_screen.dart';

class VaultChainApp extends StatelessWidget {
  const VaultChainApp({super.key});

  static const Color seed = Color(0xFF7C5CFF);

  @override
  Widget build(BuildContext context) {
    return Consumer<VaultController>(
      builder: (context, controller, _) {
        Widget home;
        switch (controller.status) {
          case AppStatus.booting:
            home = const Scaffold(
                body: Center(child: CircularProgressIndicator()));
            break;
          case AppStatus.uninitialized:
            home = const SetupScreen();
            break;
          case AppStatus.locked:
            home = const MasterUnlockScreen();
            break;
          case AppStatus.ready:
            home = const HomeScreen();
            break;
        }
        return ListenerRouter(controller: controller, home: home);
      },
    );
  }
}

/// 监听用户交互以刷新“最后活动时间”（用于自动锁定）
class ListenerRouter extends StatelessWidget {
  const ListenerRouter({super.key, required this.controller, required this.home});

  final VaultController controller;
  final Widget home;

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => controller.touch(),
      child: MaterialApp(
        title: '链锁账密',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(
            seedColor: VaultChainApp.seed,
            brightness: Brightness.dark,
          ),
          cardTheme: CardThemeData(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
            ),
          ),
        ),
        home: home,
      ),
    );
  }
}
