import 'package:flutter/material.dart';
import 'package:m3x/m3x.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tgcrawl/tgback.dart';

// ignore: camel_case_types
class firstBoot extends StatefulWidget {
  const firstBoot({super.key});

  @override
  // ignore: library_private_types_in_public_api
  firstBootState createState() => firstBootState();
}

// ignore: camel_case_types
class firstBootState extends State<firstBoot> {
  static const Map<String, IconData> _introIcons = <String, IconData>{
    '0xf820': IconData(0xf820, fontFamily: 'MaterialIcons'),
    '0xf815': IconData(0xf815, fontFamily: 'MaterialIcons'),
    '0xf7e4': IconData(0xf7e4, fontFamily: 'MaterialIcons'),
    '0xf013e': IconData(0xf013e, fontFamily: 'MaterialIcons'),
    '0xf2bc': IconData(0xf2bc, fontFamily: 'MaterialIcons'),
    '0xf6d4': IconData(0xf6d4, fontFamily: 'MaterialIcons'),
  };

  IconData _resolveIntroIcon(dynamic rawIcon) {
    if (rawIcon == null) return Icons.explore_rounded;
    final String key = rawIcon.toString().trim().toLowerCase();
    return _introIcons[key] ?? Icons.explore_rounded;
  }

  String _currentLanguageLabel(tgProvider provider) {
    final String currentLocale = provider.locale;
    for (final dynamic entry in provider.languages) {
      if (entry is Map && entry['id']?.toString() == currentLocale) {
        return entry['origin']?.toString() ??
            entry['name']?.toString() ??
            currentLocale;
      }
    }
    return currentLocale;
  }

  Future<void> _showLanguagePicker(
    BuildContext context,
    tgProvider provider,
  ) async {
    final List<OptionPickerItem<String>> options = provider.languages
        .whereType<Map>()
        .map((Map lang) {
          final String id = lang['id']?.toString() ?? '';
          final String origin = lang['origin']?.toString() ?? id;
          final String name = lang['name']?.toString() ?? '';
          return OptionPickerItem<String>(
            value: id,
            title: origin,
            subtitle: name == origin ? '' : name,
            icon: Icons.language_rounded,
          );
        })
        .where((item) => item.value.isNotEmpty)
        .toList();

    if (options.isEmpty) return;

    final String? selected = await OptionPickerBottomSheet.show<String>(
      context: context,
      title: provider.dict('language_select'),
      options: options,
      currentValue: provider.locale,
    );

    if (selected != null && selected.isNotEmpty) {
      await provider.dictionary.setLanguage(selected);
      provider.systemLanguage = false;
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setString('language', selected);
      provider.refresh();
    }
  }

  Future<void> _setBoolPreference(
    tgProvider provider,
    String key,
    bool value,
  ) async {
    if (key == 'crowdsource') {
      provider.crowdsource = value;
    }
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(key, value);
    provider.refresh();
  }

  Future<void> _finishOnboarding(tgProvider provider) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool('first', false);
    await prefs.setBool('crowdsource', provider.crowdsource);
    provider.isFirstBoot = false;
    await provider.saveAll();
    provider.launch();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;

    return Scaffold(
      body: SafeArea(
        child: Consumer<tgProvider>(
          builder: (context, provider, child) {
            if (provider.introSequence.isEmpty) {
              return const Center(child: CircularProgressIndicator());
            }

            // intro.json has a duplicate trailing "done" entry for legacy
            // introPair lookahead; treat length - 1 as the logical step count.
            final int totalSteps = provider.introSequence.length > 1
                ? provider.introSequence.length - 1
                : 1;
            final int stepIndex = provider.introPosition.clamp(0, totalSteps - 1);
            final bool isFirstStep = stepIndex == 0;
            final bool isLastStep = stepIndex >= totalSteps - 1;
            final double progress = (stepIndex + 1) / totalSteps;

            final Map<dynamic, dynamic> currentStep =
                provider.introSequence[stepIndex] as Map<dynamic, dynamic>;
            final Map<dynamic, dynamic>? selector =
                currentStep['selector'] is Map<dynamic, dynamic>
                    ? currentStep['selector'] as Map<dynamic, dynamic>
                    : null;
            final String? selectorType = selector?['type']?.toString();

            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 540),
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                      child: TweenAnimationBuilder<double>(
                        duration: const Duration(milliseconds: 350),
                        curve: Curves.easeOutCubic,
                        tween: Tween<double>(begin: 0, end: progress),
                        builder: (context, value, _) {
                          return LinearProgressIndicator(
                            value: value,
                            borderRadius: BorderRadius.circular(4),
                          );
                        },
                      ),
                    ),
                    if (provider.isOffline)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                        child: Card(
                          color: scheme.errorContainer,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.cloud_off_rounded,
                                  color: scheme.onErrorContainer,
                                  size: 28,
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        provider.dict('offline_title'),
                                        style: textTheme.titleMedium?.copyWith(
                                          fontWeight: FontWeight.bold,
                                          color: scheme.onErrorContainer,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        provider.dict('offline_desc'),
                                        style: textTheme.bodyMedium?.copyWith(
                                          color: scheme.onErrorContainer,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    Expanded(
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 350),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        transitionBuilder: (child, animation) {
                          return FadeTransition(
                            opacity: animation,
                            child: SlideTransition(
                              position: Tween<Offset>(
                                begin: const Offset(0.04, 0),
                                end: Offset.zero,
                              ).animate(animation),
                              child: child,
                            ),
                          );
                        },
                        child: SingleChildScrollView(
                          key: ValueKey<int>(stepIndex),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 16,
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const SizedBox(height: 16),
                              Container(
                                width: 96,
                                height: 96,
                                decoration: BoxDecoration(
                                  color: scheme.primaryContainer,
                                  borderRadius: BorderRadius.circular(28),
                                ),
                                child: Icon(
                                  _resolveIntroIcon(currentStep['icon']),
                                  size: 48,
                                  color: scheme.onPrimaryContainer,
                                ),
                              ),
                              const SizedBox(height: 28),
                              CardGroup(
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.all(20),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          provider.dict(
                                            currentStep['title']?.toString() ??
                                                '',
                                          ),
                                          style: textTheme.headlineSmall
                                              ?.copyWith(
                                                fontWeight: FontWeight.bold,
                                                color: scheme.onSurface,
                                              ),
                                        ),
                                        const SizedBox(height: 10),
                                        Text(
                                          provider.dict(
                                            currentStep['description']
                                                    ?.toString() ??
                                                '',
                                          ),
                                          style: textTheme.bodyLarge?.copyWith(
                                            color: scheme.onSurfaceVariant,
                                            height: 1.45,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (selectorType == 'language')
                                    CardContents.tapIcon(
                                      title: provider.dict('language_select'),
                                      subtitle: _currentLanguageLabel(provider),
                                      icon: Icons.language_rounded,
                                      color: scheme.onPrimaryContainer,
                                      colorBG: scheme.primaryContainer,
                                      action: () =>
                                          _showLanguagePicker(context, provider),
                                    ),
                                ],
                              ),
                              if (selectorType == 'bool' &&
                                  selector != null) ...[
                                const SizedBox(height: 12),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  child: Column(
                                    children: [
                                      ChoiceCard(
                                        icon: Icons.public_rounded,
                                        title: provider.dict(
                                          selector['true']?.toString() ?? '',
                                        ),
                                        subtitle: '',
                                        selected: provider.crowdsource,
                                        onTap: () => _setBoolPreference(
                                          provider,
                                          selector['name']?.toString() ??
                                              'crowdsource',
                                          true,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      ChoiceCard(
                                        icon: Icons.lock_outline_rounded,
                                        title: provider.dict(
                                          selector['false']?.toString() ?? '',
                                        ),
                                        subtitle: '',
                                        selected: !provider.crowdsource,
                                        onTap: () => _setBoolPreference(
                                          provider,
                                          selector['name']?.toString() ??
                                              'crowdsource',
                                          false,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                      child: Row(
                        children: [
                          if (!isFirstStep) ...[
                            FilledButton.tonal(
                              onPressed: () {
                                if (provider.introPosition > 0) {
                                  provider.introPosition -= 1;
                                  provider.refresh();
                                }
                              },
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(56, 52),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                              ),
                              child: const Icon(Icons.navigate_before_rounded),
                            ),
                            const SizedBox(width: 12),
                          ],
                          Expanded(
                            child: isLastStep
                                ? FilledButton.icon(
                                    onPressed: () =>
                                        _finishOnboarding(provider),
                                    style: FilledButton.styleFrom(
                                      minimumSize: const Size.fromHeight(52),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(16),
                                      ),
                                    ),
                                    icon: const Icon(Icons.done_rounded),
                                    label: Text(provider.dict('done')),
                                  )
                                : FilledButton.icon(
                                    onPressed: () {
                                      if (stepIndex < totalSteps - 1) {
                                        provider.introPosition = stepIndex + 1;
                                        provider.refresh();
                                      }
                                    },
                                    style: FilledButton.styleFrom(
                                      minimumSize: const Size.fromHeight(52),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(16),
                                      ),
                                    ),
                                    iconAlignment: IconAlignment.end,
                                    icon: const Icon(
                                      Icons.navigate_next_rounded,
                                    ),
                                    label: Text(provider.dict('next')),
                                  ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
