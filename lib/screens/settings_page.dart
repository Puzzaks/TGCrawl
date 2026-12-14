import 'package:flutter/material.dart';
import 'package:m3x/m3x.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tgcrawl/services/device_power_service.dart';
import 'package:tgcrawl/tgback.dart';
import 'package:url_launcher/url_launcher.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  SettingsPageState createState() => SettingsPageState();
}

class SettingsPageState extends State<SettingsPage> {
  bool? _ignoringBatteryOptimizations;

  static const List<({String name, Color color})> _accentSeedPresets = [
    (name: 'Telegram Blue', color: Color(0xFF0088CC)),
    (name: 'Indigo', color: Color(0xFF3F51B5)),
    (name: 'Teal', color: Color(0xFF009688)),
    (name: 'Emerald', color: Color(0xFF2E7D32)),
    (name: 'Amber', color: Color(0xFFFF8F00)),
    (name: 'Crimson', color: Color(0xFFD32F2F)),
    (name: 'Deep Purple', color: Color(0xFF7B1FA2)),
    (name: 'Rose', color: Color(0xFFC2185B)),
  ];

  @override
  void initState() {
    super.initState();
    _refreshBatteryStatus();
  }

  Future<void> _refreshBatteryStatus() async {
    if (!mounted) return;
    final bool ignoring = await context
        .read<tgProvider>()
        .powerService
        .isIgnoringBatteryOptimizations();
    if (!mounted) return;
    setState(() => _ignoringBatteryOptimizations = ignoring);
  }

  Future<void> _pickScheduleTime(
    BuildContext context, {
    required int initialMinutes,
    required Future<void> Function(int minutes) onSelected,
  }) async {
    final int normalized = ((initialMinutes % 1440) + 1440) % 1440;
    final TimeOfDay? picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: normalized ~/ 60,
        minute: normalized % 60,
      ),
    );
    if (picked != null) {
      await onSelected(picked.hour * 60 + picked.minute);
    }
  }

  String _seedColorName(Color seed) {
    for (final preset in _accentSeedPresets) {
      if (preset.color.toARGB32() == seed.toARGB32()) {
        return preset.name;
      }
    }
    return '#${seed.toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}';
  }

  String _currentLanguageLabel(tgProvider provider) {
    for (final dynamic raw in provider.languages) {
      if (raw is Map && raw['id']?.toString() == provider.locale) {
        final String origin = raw['origin']?.toString() ?? '';
        if (origin.isNotEmpty) return origin;
      }
    }
    return provider.locale.toUpperCase();
  }

  Future<void> _pickAccentColor(
    BuildContext context,
    tgProvider provider,
  ) async {
    final List<OptionPickerItem<Color>> options = _accentSeedPresets
        .map(
          (preset) => OptionPickerItem<Color>(
            value: preset.color,
            title: preset.name,
            subtitle:
                '#${preset.color.toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}',
            icon: Icons.circle_rounded,
          ),
        )
        .toList();

    final Color? selected = await OptionPickerBottomSheet.show<Color>(
      context: context,
      title: 'Accent Seed Color',
      options: options,
      currentValue: provider.seedColor,
    );

    if (selected != null) {
      await provider.setSeedColor(selected);
    }
  }

  Future<void> _pickLanguage(
    BuildContext context,
    tgProvider provider,
  ) async {
    final List<OptionPickerItem<String>> options = <OptionPickerItem<String>>[];
    for (final dynamic raw in provider.languages) {
      if (raw is! Map) continue;
      final String id = raw['id']?.toString() ?? '';
      final String origin = raw['origin']?.toString() ?? id;
      final String english = raw['name']?.toString() ?? '';
      if (id.isEmpty) continue;
      options.add(
        OptionPickerItem<String>(
          value: id,
          title: origin,
          subtitle: english.isNotEmpty && english != origin
              ? english
              : id.toUpperCase(),
          icon: Icons.language_rounded,
        ),
      );
    }

    if (options.isEmpty) return;

    final String? selected = await OptionPickerBottomSheet.show<String>(
      context: context,
      title: provider.dict('language_select'),
      options: options,
      currentValue: provider.locale,
    );

    if (selected != null && selected.isNotEmpty) {
      provider.systemLanguage = false;
      await provider.dictionary.setLanguage(selected);
      await provider.saveAll();
      provider.refresh();
    }
  }

  Future<void> _toggleCrowdsource(tgProvider provider, bool value) async {
    provider.crowdsource = value;
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool('crowdsource', value);
    await provider.saveAll();
    provider.refresh();
  }

  void _showEngineLogsSheet(BuildContext context, tgProvider provider) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetCtx) {
        final ColorScheme scheme = Theme.of(sheetCtx).colorScheme;
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.78,
          minChildSize: 0.4,
          maxChildSize: 0.95,
          builder: (_, scrollCtrl) => Consumer<tgProvider>(
            builder: (ctx, liveProvider, _) => Column(
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 12, bottom: 6),
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: scheme.outlineVariant.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 12, 8),
                  child: Row(
                    children: [
                      Icon(
                        Icons.terminal_rounded,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Engine Logs (${liveProvider.analytics.logs.length})',
                          style: Theme.of(ctx).textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                        ),
                      ),
                      if (liveProvider.analytics.logs.isNotEmpty)
                        IconButton(
                          tooltip: 'Clear logs',
                          icon: const Icon(Icons.delete_outline_rounded),
                          onPressed: liveProvider.analytics.clearLogs,
                        ),
                      IconButton(
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => Navigator.of(sheetCtx).pop(),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: SingleChildScrollView(
                    controller: scrollCtrl,
                    padding: const EdgeInsets.only(bottom: 24),
                    child: LogViewerList(
                      logs: liveProvider.analytics.logs,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  List<Widget> _buildAuthorsSection(
    BuildContext context,
    tgProvider provider,
  ) {
    final dynamic rawAuthors = provider.authors['Authors'];
    if (rawAuthors is! List || rawAuthors.isEmpty) {
      return const <Widget>[];
    }

    final ColorScheme scheme = Theme.of(context).colorScheme;
    final List<Widget> authorCards = <Widget>[];

    for (final dynamic rawAuthor in rawAuthors) {
      if (rawAuthor is! Map) continue;
      final String name = rawAuthor['Name']?.toString() ?? 'Developer';
      final String role = rawAuthor['Role']?.toString() ?? '';
      final String rank = rawAuthor['Rank']?.toString() ?? '';
      final String subtitle = [rank, role].where((s) => s.isNotEmpty).join(' • ');
      final dynamic rawLinks = rawAuthor['Links'];
      final List<Map<String, String>> links = <Map<String, String>>[];
      if (rawLinks is List) {
        for (final dynamic item in rawLinks) {
          if (item is Map) {
            final String title = item['Title']?.toString() ?? '';
            final String link = item['Link']?.toString() ?? '';
            if (title.isNotEmpty && link.isNotEmpty) {
              links.add(<String, String>{'title': title, 'link': link});
            }
          }
        }
      }

      authorCards.add(
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 20,
                    backgroundColor: scheme.primaryContainer,
                    child: Text(
                      name.isNotEmpty ? name[0].toUpperCase() : 'P',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: scheme.onPrimaryContainer,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 17,
                          ),
                        ),
                        if (subtitle.isNotEmpty)
                          Text(
                            subtitle,
                            style: TextStyle(
                              fontSize: 13,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              if (links.isNotEmpty) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: links
                      .map(
                        (linkEntry) => ActionChip(
                          avatar: const Icon(Icons.open_in_new_rounded, size: 16),
                          label: Text(linkEntry['title']!),
                          onPressed: () {
                            launchUrl(
                              Uri.parse(linkEntry['link']!),
                              mode: LaunchMode.externalApplication,
                            );
                          },
                        ),
                      )
                      .toList(),
                ),
              ],
            ],
          ),
        ),
      );
    }

    if (authorCards.isEmpty) {
      return const <Widget>[];
    }

    return <Widget>[
      Category.settings(
        title: provider.dict('developer_contact'),
        context: context,
      ),
      CardGroup(children: authorCards),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;

    return Consumer<tgProvider>(
      builder: (context, provider, _) {
        final String appName =
            M3x.appName.isNotEmpty ? M3x.appName : 'TGCrawl';
        final String appSubtitle = M3x.appDescription.isNotEmpty
            ? M3x.appDescription
            : 'Telegram Channel Relations Crawler';
        final String versionDisplay = M3x.versionDisplay.isNotEmpty
            ? M3x.versionDisplay
            : (M3x.appVersion.isNotEmpty ? M3x.appVersion : '0.1.0');

        return SliverPageScaffold(
          title: provider.dict('settings'),
          onBack: () {
            provider.saveAll();
            Navigator.maybePop(context);
          },
          children: [
            SettingsBentoHeader(
              appName: appName,
              subtitle: appSubtitle,
              versionDisplay: versionDisplay,
            ),

            // Appearance section
            Category.settings(
              title: 'Appearance',
              context: context,
            ),
            ThemeModeSwitchCard(
              mode: provider.themeMode,
              onChanged: provider.setThemeMode,
            ),
            const SizedBox(height: 4),
            CardGroup(
              children: [
                CardContents.turn(
                  title: 'Dynamic Color',
                  subtitle: 'Adapt palette from device wallpaper',
                  value: provider.useDynamicColor,
                  action: () =>
                      provider.setUseDynamicColor(!provider.useDynamicColor),
                  switcher: provider.setUseDynamicColor,
                ),
                CardContents.tap(
                  title: 'Accent Seed Color',
                  subtitle: _seedColorName(provider.seedColor),
                  action: () => _pickAccentColor(context, provider),
                  trailing: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: provider.seedColor,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: scheme.outlineVariant,
                        width: 1.5,
                      ),
                    ),
                  ),
                ),
              ],
            ),

            // Localization section
            Category.settings(
              title: provider.dict('settings_language_title'),
              context: context,
            ),
            CardGroup(
              children: [
                CardContents.turn(
                  title: provider.dict('settings_language_title'),
                  subtitle: provider.dict(
                    provider.systemLanguage
                        ? 'settings_language_system_desc'
                        : 'settings_language_desc',
                  ),
                  value: provider.systemLanguage,
                  action: () async {
                    final bool next = !provider.systemLanguage;
                    provider.systemLanguage = next;
                    if (next) {
                      await provider.setSystemLanguage();
                    } else {
                      provider.refresh();
                    }
                    await provider.saveAll();
                  },
                  switcher: (value) async {
                    provider.systemLanguage = value;
                    if (value) {
                      await provider.setSystemLanguage();
                    } else {
                      provider.refresh();
                    }
                    await provider.saveAll();
                  },
                ),
                CardContents.tap(
                  title: provider.dict('language_select'),
                  subtitle: _currentLanguageLabel(provider),
                  action: () => _pickLanguage(context, provider),
                  trailing: Icon(
                    Icons.translate_rounded,
                    color: scheme.primary,
                  ),
                ),
              ],
            ),

            // Crawler section
            Category.settings(
              title: 'Crawler',
              context: context,
            ),
            CardGroup(
              children: [
                CardContents.slider(
                  title: provider.dict('settings_autosave_duration_title'),
                  subtitle: provider
                      .dict('settings_autosave_duration_desc')
                      .replaceAll(
                        '(SECONDS)',
                        provider.autoSaveSeconds.toString(),
                      ),
                  value: provider.autoSaveSeconds.toDouble().clamp(30, 180),
                  min: 30,
                  max: 180,
                  divisions: 15,
                  trailing: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      provider
                          .dict('settings_autosave_duration_tip')
                          .replaceAll(
                            '(SECONDS)',
                            provider.autoSaveSeconds.toString(),
                          ),
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                        color: scheme.onSecondaryContainer,
                      ),
                    ),
                  ),
                  onChanged: (value) {
                    setState(() {
                      provider.autoSaveSeconds = value.round().clamp(30, 180);
                    });
                  },
                  onChangeEnd: (value) {
                    provider.autoSaveSeconds = value.round().clamp(30, 180);
                    provider.saveAll();
                  },
                ),
                CardContents.slider(
                  title: provider.dict('settings_batches_title'),
                  subtitle: provider
                      .dict('settings_batches_desc')
                      .replaceAll(
                        '(MESSAGES)',
                        provider.messageBatchSize.toString(),
                      ),
                  value: provider.messageBatchSize.toDouble().clamp(1, 100),
                  min: 1,
                  max: 100,
                  divisions: 99,
                  trailing: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      provider.messageBatchSize.toString(),
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                        color: scheme.onSecondaryContainer,
                      ),
                    ),
                  ),
                  onChanged: (value) {
                    setState(() {
                      provider.messageBatchSize = value.round().clamp(1, 100);
                    });
                  },
                  onChangeEnd: (value) {
                    provider.messageBatchSize = value.round().clamp(1, 100);
                    provider.saveAll();
                  },
                ),
                CardContents.slider(
                  title: 'Graph Simulation Iterations',
                  subtitle: provider.graphMaxIterations == 0
                      ? 'Unlimited (continuous live simulation)'
                      : '${provider.graphMaxIterations} live iterations',
                  value: provider.graphMaxIterations.toDouble().clamp(0, 1000),
                  min: 0,
                  max: 1000,
                  divisions: 50,
                  trailing: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      provider.graphMaxIterations == 0
                          ? '∞'
                          : provider.graphMaxIterations.toString(),
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                        color: scheme.onSecondaryContainer,
                      ),
                    ),
                  ),
                  onChanged: (val) =>
                      provider.setGraphMaxIterations(val.round()),
                ),
                CardContents.turn(
                  title: provider.dict('sharing_title'),
                  subtitle: provider.dict(
                    provider.crowdsource
                        ? 'sharing_enabled_title'
                        : 'sharing_disabled_title',
                  ),
                  value: provider.crowdsource,
                  action: () =>
                      _toggleCrowdsource(provider, !provider.crowdsource),
                  switcher: (value) => _toggleCrowdsource(provider, value),
                ),
              ],
            ),

            // Background & Auto-Indexing section
            Category.settings(
              title: 'Background & Auto-Indexing',
              context: context,
            ),
            CardGroup(
              children: [
                CardContents.turn(
                  title: 'Auto-index discovered channels',
                  subtitle:
                      'Automatically queue newly discovered public channels (up to ${tgProvider.maxAutoQueueSize})',
                  value: provider.autoIndexDiscovered,
                  action: () => provider.setAutoIndexDiscovered(
                    !provider.autoIndexDiscovered,
                  ),
                  switcher: provider.setAutoIndexDiscovered,
                ),
                if (provider.autoIndexDiscovered)
                  CardContents.tapIcon(
                    title: 'Queue discovered channels now',
                    subtitle:
                        'Add already-discovered unindexed public channels (largest first, up to ${tgProvider.maxAutoQueueSize})',
                    icon: Icons.playlist_add_rounded,
                    color: scheme.onPrimaryContainer,
                    colorBG: scheme.primaryContainer,
                    trailing: const Icon(Icons.chevron_right_rounded),
                    action: () {
                      final int added =
                          provider.enqueueExistingDiscoveredChannels();
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          behavior: SnackBarBehavior.floating,
                          content: Text(
                            added > 0
                                ? 'Queued $added discovered channels for indexing'
                                : 'No eligible unindexed public channels left (or queue full)',
                          ),
                        ),
                      );
                    },
                  ),
                CardContents.turn(
                  title: 'Only index while charging',
                  subtitle: 'Pause when unplugged and auto-resume on charger',
                  value: provider.backgroundOnlyWhileCharging,
                  action: () => provider.setBackgroundOnlyWhileCharging(
                    !provider.backgroundOnlyWhileCharging,
                  ),
                  switcher: provider.setBackgroundOnlyWhileCharging,
                ),
                CardContents.turn(
                  title: 'Allowed indexing schedule',
                  subtitle: 'Only crawl during the selected time window',
                  value: provider.backgroundScheduleEnabled,
                  action: () => provider.setBackgroundScheduleEnabled(
                    !provider.backgroundScheduleEnabled,
                  ),
                  switcher: provider.setBackgroundScheduleEnabled,
                ),
                if (provider.backgroundScheduleEnabled) ...[
                  CardContents.tapIcon(
                    title: 'Start time',
                    subtitle: DevicePowerService.formatMinutes(
                      provider.backgroundScheduleStartMinutes,
                    ),
                    icon: Icons.schedule_rounded,
                    color: scheme.onSecondaryContainer,
                    colorBG: scheme.secondaryContainer,
                    trailing: const Icon(Icons.chevron_right_rounded),
                    action: () => _pickScheduleTime(
                      context,
                      initialMinutes: provider.backgroundScheduleStartMinutes,
                      onSelected: provider.setBackgroundScheduleStartMinutes,
                    ),
                  ),
                  CardContents.tapIcon(
                    title: 'End time',
                    subtitle: DevicePowerService.formatMinutes(
                      provider.backgroundScheduleEndMinutes,
                    ),
                    icon: Icons.alarm_off_rounded,
                    color: scheme.onSecondaryContainer,
                    colorBG: scheme.secondaryContainer,
                    trailing: const Icon(Icons.chevron_right_rounded),
                    action: () => _pickScheduleTime(
                      context,
                      initialMinutes: provider.backgroundScheduleEndMinutes,
                      onSelected: provider.setBackgroundScheduleEndMinutes,
                    ),
                  ),
                ],
                CardContents.tapIcon(
                  title: 'Battery optimization',
                  subtitle: _ignoringBatteryOptimizations == true
                      ? 'Unrestricted (recommended for overnight indexing)'
                      : 'Optimized — tap to allow uninterrupted background crawling',
                  icon: Icons.battery_saver_rounded,
                  color: _ignoringBatteryOptimizations == true
                      ? scheme.onPrimaryContainer
                      : scheme.onTertiaryContainer,
                  colorBG: _ignoringBatteryOptimizations == true
                      ? scheme.primaryContainer
                      : scheme.tertiaryContainer,
                  trailing: _ignoringBatteryOptimizations == true
                      ? Icon(Icons.check_circle_rounded, color: scheme.primary)
                      : const Icon(Icons.chevron_right_rounded),
                  action: () async {
                    await provider.powerService
                        .requestIgnoreBatteryOptimizations();
                    await Future<void>.delayed(
                      const Duration(milliseconds: 800),
                    );
                    await _refreshBatteryStatus();
                  },
                ),
              ],
            ),

            // Diagnostics & Community section
            Category.settings(
              title: 'Diagnostics & Community',
              context: context,
            ),
            CardGroup(
              children: [
                CardContents.tapIcon(
                  title: 'Engine Logs',
                  subtitle:
                      '${provider.analytics.logs.length} recorded events',
                  icon: Icons.terminal_rounded,
                  color: scheme.onSecondaryContainer,
                  colorBG: scheme.secondaryContainer,
                  trailing: const Icon(Icons.chevron_right_rounded),
                  action: () => _showEngineLogsSheet(context, provider),
                ),
                CardContents.tapIcon(
                  title: 'GitHub Repository',
                  subtitle: provider.dict('repo_desc'),
                  icon: Icons.code_rounded,
                  color: scheme.onTertiaryContainer,
                  colorBG: scheme.tertiaryContainer,
                  trailing: const Icon(Icons.open_in_new_rounded, size: 20),
                  action: () => M3xGitHub.openExplorer(context),
                ),
              ],
            ),

            ..._buildAuthorsSection(context, provider),
          ],
        );
      },
    );
  }
}
