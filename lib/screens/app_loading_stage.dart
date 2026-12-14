import 'package:flutter/material.dart';
import 'package:m3x/m3x.dart';
import 'package:provider/provider.dart';
import 'package:tgcrawl/tgback.dart';

// ignore: camel_case_types
typedef appLoadingStage = AppLoadingStage;

class AppLoadingStage extends StatelessWidget {
  const AppLoadingStage({super.key});

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;

    return Scaffold(
      body: SafeArea(
        child: Consumer<tgProvider>(
          builder: (context, provider, child) {
            return Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 24,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 88,
                        height: 88,
                        decoration: BoxDecoration(
                          color: scheme.primaryContainer,
                          borderRadius: BorderRadius.circular(26),
                        ),
                        child: Icon(
                          Icons.downloading_rounded,
                          size: 44,
                          color: scheme.onPrimaryContainer,
                        ),
                      ),
                      const SizedBox(height: 28),
                      CardGroup(
                        children: [
                          CardContents.progress(
                            title: provider.dict('user_loading_title'),
                            subtitle: provider.status,
                            subsubtitle: '',
                            progress: -1,
                          ),
                        ],
                      ),
                      TextPart.infoShort(
                        title: provider.dict('user_loading_desc'),
                        subtitle: '',
                        action: () {},
                        context: context,
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
