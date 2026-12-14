import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:tgcrawl/screens/app_loading_stage.dart';
import 'package:tgcrawl/screens/home_page.dart';
import 'package:tgcrawl/screens/login_code_stage.dart';
import 'package:tgcrawl/screens/login_loading_stage.dart';
import 'package:tgcrawl/screens/login_password_stage.dart';
import 'package:tgcrawl/screens/login_phone_stage.dart';
import 'package:tgcrawl/tgback.dart';

// ignore: camel_case_types
class tgLogin extends StatefulWidget {
  const tgLogin({super.key});

  @override
  // ignore: library_private_types_in_public_api
  tgLoginState createState() => tgLoginState();
}

// ignore: camel_case_types
class tgLoginState extends State<tgLogin> {
  Widget _buildActiveStage(tgProvider provider) {
    if (provider.isLoggedIn) {
      if (provider.userPic.isEmpty) {
        return const AppLoadingStage(key: ValueKey<String>('app_loading'));
      }
      return KeyedSubtree(
        key: const ValueKey<String>('home'),
        child: HomePage(),
      );
    }
    if (provider.isWaitingPassword) {
      return const LoginPasswordStage(key: ValueKey<String>('login_password'));
    }
    if (provider.isWaitingCode) {
      return const LoginCodeStage(key: ValueKey<String>('login_code'));
    }
    if (provider.isWaitingNumber) {
      return const LoginPhoneStage(key: ValueKey<String>('login_phone'));
    }
    return const LoginLoadingStage(key: ValueKey<String>('login_loading'));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Consumer<tgProvider>(
        builder: (context, provider, child) {
          return AnimatedSwitcher(
            duration: const Duration(milliseconds: 350),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child: _buildActiveStage(provider),
          );
        },
      ),
    );
  }
}
