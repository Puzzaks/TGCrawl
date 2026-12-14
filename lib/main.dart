import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:m3x/m3x.dart';
import 'package:provider/provider.dart';
import 'package:tgcrawl/screens/first_boot.dart';
import 'package:tgcrawl/screens/tg_login.dart';
import 'package:tgcrawl/tgback.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Hive.initFlutter();
  await Hive.openBox('storage');
  runApp(
    ChangeNotifierProvider(
      create: (context) => tgProvider()..init(),
      child: const MyApp(),
    ),
  );
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer<tgProvider>(
      builder: (context, provider, _) {
        return DynamicColorBuilder(
          builder: (ColorScheme? lightDynamic, ColorScheme? darkDynamic) {
            final ThemeData lightTheme = PuzzakTheme.buildTheme(
              brightness: Brightness.light,
              seedColor: provider.seedColor,
              dynamicScheme: provider.useDynamicColor ? lightDynamic : null,
            );
            final ThemeData darkTheme = PuzzakTheme.buildTheme(
              brightness: Brightness.dark,
              seedColor: provider.seedColor,
              dynamicScheme: provider.useDynamicColor ? darkDynamic : null,
            );

            return MaterialApp(
              title: 'TGCrawl',
              theme: lightTheme,
              darkTheme: darkTheme,
              themeMode: provider.themeMode,
              debugShowCheckedModeBanner: false,
              home: const HomeScreen(),
            );
          },
        );
      },
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final tgProvider provider = context.read<tgProvider>();
    if (state == AppLifecycleState.detached) {
      provider.handleAppDetached();
      return;
    }
    final bool inBackground = state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden;
    provider.setAppInBackground(inBackground);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Consumer<tgProvider>(
        builder: (context, provider, child) {
          return StartupCrossFadeShell(
            appStarted: provider.langReady,
            showOnboarding: provider.isFirstBoot,
            onboardingChild: firstBoot(),
            child: tgLogin(),
          );
        },
      ),
    );
  }
}
