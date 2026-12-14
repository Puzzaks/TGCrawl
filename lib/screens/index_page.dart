import 'dart:io';
import 'package:flutter/material.dart';
import 'package:m3x/m3x.dart';
import 'package:provider/provider.dart';
import 'package:tgcrawl/screens/relations_map.dart';
import 'package:tgcrawl/tgback.dart';
import 'package:url_launcher/url_launcher.dart';

class IndexPage extends StatefulWidget {
  const IndexPage({super.key});

  @override
  IndexPageState createState() => IndexPageState();
}

class IndexPageState extends State<IndexPage> {
  final TextEditingController _relationsSearchController =
      TextEditingController();
  String _relationsQuery = '';

  // Memoized sorted & filtered relations to avoid O(N log N) work on every 250ms tick
  String? _cachedChannelId;
  int _cachedRelationsCount = -1;
  String _cachedQuery = '';
  int _cachedKnownCount = -1;
  List<MapEntry<dynamic, dynamic>> _cachedRelations =
      const <MapEntry<dynamic, dynamic>>[];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final tgProvider provider = context.read<tgProvider>();
      final Map channel = provider.currentChannel;
      if (channel.isEmpty || channel['id'] == null) return;
      final bool isThisChannelIndexing =
          provider.isChannelActivelyIndexing(channel['id']);
      final bool isAnotherChannelIndexing =
          provider.isIndexing && !isThisChannelIndexing;
      if (!isAnotherChannelIndexing &&
          (channel['lastmsgid'] == null || channel['subs'] == null)) {
        provider.retreiveFullChannelInfo(channel['id']);
      }
    });
  }

  @override
  void dispose() {
    _relationsSearchController.dispose();
    super.dispose();
  }

  List<MapEntry<dynamic, dynamic>> _getSortedFilteredRelations(
    tgProvider provider,
    Map channel,
  ) {
    final String? channelId = channel['id']?.toString();
    final Map relations =
        channel['relations'] is Map ? channel['relations'] as Map : const {};
    final int relationsCount = relations.length;
    final String normalizedQuery = _relationsQuery.trim().toLowerCase();
    final int knownCount = provider.knownChannels.length;

    final bool cacheValid = channelId == _cachedChannelId &&
        relationsCount == _cachedRelationsCount &&
        normalizedQuery == _cachedQuery &&
        (normalizedQuery.isEmpty || knownCount == _cachedKnownCount);

    if (cacheValid) {
      return _cachedRelations;
    }

    final String cleanQuery = normalizedQuery.startsWith('@')
        ? normalizedQuery.substring(1)
        : normalizedQuery;

    final List<MapEntry<dynamic, dynamic>> entries = <MapEntry<dynamic, dynamic>>[];
    if (cleanQuery.isEmpty) {
      entries.addAll(relations.entries);
    } else {
      for (final MapEntry<dynamic, dynamic> entry in relations.entries) {
        final String relKey = entry.key.toString();
        bool matches = relKey.toLowerCase().contains(cleanQuery);
        if (!matches &&
            provider.knownChannels.containsKey(relKey) &&
            provider.knownChannels[relKey] is Map) {
          final Map known = provider.knownChannels[relKey] as Map;
          final String relTitle = known['title']?.toString().toLowerCase() ?? '';
          final String relUsername =
              known['username']?.toString().toLowerCase() ?? '';
          matches =
              relTitle.contains(cleanQuery) || relUsername.contains(cleanQuery);
        }
        if (matches) {
          entries.add(entry);
        }
      }
    }

    entries.sort((a, b) {
      final num aCount = (a.value is Map && a.value['reposts'] is num)
          ? a.value['reposts'] as num
          : 0;
      final num bCount = (b.value is Map && b.value['reposts'] is num)
          ? b.value['reposts'] as num
          : 0;
      return bCount.compareTo(aCount);
    });

    _cachedChannelId = channelId;
    _cachedRelationsCount = relationsCount;
    _cachedQuery = normalizedQuery;
    _cachedKnownCount = knownCount;
    _cachedRelations = entries;
    return entries;
  }

  static BorderRadius _segmentedBorderRadius(int index, int totalCount) {
    const Radius outer = Radius.circular(20);
    const Radius inner = Radius.circular(5);
    if (totalCount <= 1) {
      return const BorderRadius.all(outer);
    }
    if (index == 0) {
      return const BorderRadius.only(
        topLeft: outer,
        topRight: outer,
        bottomLeft: inner,
        bottomRight: inner,
      );
    }
    if (index == totalCount - 1) {
      return const BorderRadius.only(
        topLeft: inner,
        topRight: inner,
        bottomLeft: outer,
        bottomRight: outer,
      );
    }
    return const BorderRadius.all(inner);
  }

  static double _computeHorizontalPadding(double maxWidth) {
    final double basePadding = maxWidth >= 960.0
        ? 28.0
        : (maxWidth >= 680.0 ? 16.0 : 0.0);
    final double centeredPadding = (maxWidth - 880.0) / 2.0;
    return centeredPadding > basePadding ? centeredPadding : basePadding;
  }

  Widget _buildChannelAvatar(
    BuildContext context,
    tgProvider provider,
    dynamic picFile,
    String title, {
    double size = 56,
  }) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final String initial = title.trim().isNotEmpty ? title.trim()[0].toUpperCase() : '?';

    Widget fallback() => Container(
          width: size,
          height: size,
          color: scheme.primaryContainer,
          alignment: Alignment.center,
          child: Text(
            initial,
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: size * 0.42,
              color: scheme.onPrimaryContainer,
            ),
          ),
        );

    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: provider.hasValidPic(picFile)
          ? Image.file(
              File(picFile as String),
              width: size,
              height: size,
              cacheWidth: 96,
              cacheHeight: 96,
              fit: BoxFit.cover,
              errorBuilder: (context, error, stackTrace) => fallback(),
            )
          : fallback(),
    );
  }

  double _readDonePercent(Map channel) {
    final dynamic raw = channel['donepercent'];
    if (raw is num) {
      return raw.toDouble().clamp(0.0, 100.0);
    }
    return 0.0;
  }

  Widget _buildStatChip(
    BuildContext context, {
    required IconData icon,
    required String label,
    required String value,
  }) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: scheme.primary),
          const SizedBox(width: 6),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                value,
                style: textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                label,
                style: textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildHeaderCard(
    BuildContext context,
    tgProvider provider,
    Map channel,
  ) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;
    final String title = channel['title']?.toString() ?? 'Channel';
    final String username = channel['username']?.toString() ?? '';
    final String subs = channel.containsKey('subs') ? channel['subs'].toString() : '0';
    final String messages =
        channel.containsKey('lastmsgid') ? channel['lastmsgid'].toString() : '0';
    final String reposts =
        channel.containsKey('reposts') ? channel['reposts'].toString() : '0';
    final int relationsCount =
        channel['relations'] is Map ? (channel['relations'] as Map).length : 0;

    return CardGroup(
      children: [
        InkWell(
          onTap: username.isNotEmpty && username != 'deleted'
              ? () {
                  launchUrl(
                    Uri.parse('https://t.me/$username'),
                    mode: LaunchMode.externalApplication,
                  );
                }
              : null,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    _buildChannelAvatar(
                      context,
                      provider,
                      channel['picfile'],
                      title,
                      size: 60,
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            username.isNotEmpty
                                ? '@$username'
                                : provider.dict('no_username'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodyMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (username.isNotEmpty && username != 'deleted')
                      Icon(
                        Icons.open_in_new_rounded,
                        size: 20,
                        color: scheme.onSurfaceVariant,
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _buildStatChip(
                      context,
                      icon: Icons.people_outline_rounded,
                      label: provider.dict('subscribers'),
                      value: subs,
                    ),
                    _buildStatChip(
                      context,
                      icon: Icons.forum_outlined,
                      label: provider.dict('messages'),
                      value: messages,
                    ),
                    _buildStatChip(
                      context,
                      icon: Icons.repeat_rounded,
                      label: provider.dict('reposts_view'),
                      value: reposts,
                    ),
                    _buildStatChip(
                      context,
                      icon: Icons.hub_outlined,
                      label: provider.dict('indexed_relations'),
                      value: relationsCount.toString(),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _resetChannelIndexing(
    BuildContext context,
    tgProvider provider,
    Map channel,
  ) async {
    if (provider.isChannelActivelyIndexing(channel['id'])) {
      provider.pauseIndexing();
    }
    channel.remove('lastindexed');
    channel.remove('lastindexedid');
    channel.remove('reposts');
    channel.remove('relations');
    channel['donepercent'] = 0.0;
    channel['isDone'] = false;

    await provider.updateIndexedChannels(channel['id'].toString(), channel);
    await provider.saveAll();
    provider.refresh();

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(provider.dict('clear_index_title'))),
      );
    }
  }

  Future<void> _deleteChannel(
    BuildContext context,
    tgProvider provider,
    Map channel,
  ) async {
    if (provider.isChannelActivelyIndexing(channel['id'])) {
      provider.pauseIndexing();
    }
    await provider.deleteIndexedChannel(channel['id'].toString());
    provider.currentChannel = {};
    provider.confirmDelete = false;
    await provider.saveAll();
    if (context.mounted) {
      Navigator.pop(context);
    }
  }

  Widget _buildAnotherIndexingBanner(
    BuildContext context,
    tgProvider provider,
    Map channel,
  ) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;
    final Map<dynamic, dynamic>? activeChannel = provider.activeIndexingChannel;
    final String activeTitle =
        activeChannel?['title']?.toString() ?? '';
    final bool isInQueue =
        provider.channelQueue.any((c) => c['id'] == channel['id']);

    return CardGroup(
      children: [
        Container(
          color: scheme.tertiaryContainer.withValues(alpha: 0.55),
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.sync_rounded,
                    color: scheme.onTertiaryContainer,
                    size: 22,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Another channel ($activeTitle) is currently indexing — queue this channel instead',
                      style: textTheme.bodyMedium?.copyWith(
                        color: scheme.onTertiaryContainer,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (activeChannel != null && activeChannel.isNotEmpty)
                    FilledButton.tonalIcon(
                      onPressed: () {
                        provider.currentChannel = activeChannel;
                        provider.confirmDelete = false;
                        provider.refresh();
                      },
                      icon: const Icon(Icons.open_in_new_rounded, size: 18),
                      label: const Text('Jump to active'),
                    ),
                  if (!isInQueue)
                    FilledButton.icon(
                      onPressed: () {
                        provider.enqueueChannel(channel);
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Channel added to indexing queue'),
                          ),
                        );
                      },
                      icon: const Icon(Icons.queue_play_next_rounded, size: 18),
                      label: const Text('Queue this channel'),
                    )
                  else
                    Chip(
                      avatar: Icon(
                        Icons.schedule_rounded,
                        size: 16,
                        color: scheme.primary,
                      ),
                      label: const Text('Queued'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildControlsGroup(
    BuildContext context,
    tgProvider provider,
    Map channel, {
    required bool isThisChannelIndexing,
    required bool isAnotherChannelIndexing,
  }) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final double donePercent = _readDonePercent(channel);
    final int indexedMsgs =
        channel['lastindexedid'] is num ? (channel['lastindexedid'] as num).toInt() : 0;
    final String statusText = isThisChannelIndexing
        ? (provider.isAutoSaving
            ? provider.dict('saving')
            : provider.dict(provider.indexingStatus))
        : (channel['isDone'] == true ? 'Done' : 'Paused');

    final bool isInQueue =
        provider.channelQueue.any((c) => c['id'] == channel['id']);

    void handleBlockedToggle() {
      if (!isInQueue) {
        provider.enqueueChannel(channel);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Another channel is indexing — added this channel to the queue',
            ),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('This channel is already in the indexing queue'),
          ),
        );
      }
    }

    final List<Widget> controlCards = <Widget>[
      CardContents.progress(
        title: statusText,
        subtitle: '${provider.dict('indexed_messages')}: $indexedMsgs',
        subsubtitle: '${donePercent.toStringAsFixed(2)}%',
        progress: (isThisChannelIndexing && provider.isAutoSaving)
            ? -1.0
            : donePercent / 100.0,
      ),
      CardContents.turn(
        title: isThisChannelIndexing
            ? provider.dict('indexing_title')
            : provider.dict('ready_to_index'),
        subtitle: isAnotherChannelIndexing
            ? (isInQueue
                ? 'Queued behind active indexing job'
                : 'Another channel is indexing — tap to queue')
            : isThisChannelIndexing
                ? 'Pause active indexing'
                : 'Start indexing messages & reposts',
        value: isThisChannelIndexing,
        action: () {
          if (isAnotherChannelIndexing) {
            handleBlockedToggle();
            return;
          }
          if (isThisChannelIndexing) {
            provider.pauseIndexing();
          } else {
            provider.startIndexingChannel(channel);
          }
        },
        switcher: (value) {
          if (isAnotherChannelIndexing) {
            handleBlockedToggle();
            return;
          }
          if (value) {
            provider.startIndexingChannel(channel);
          } else {
            provider.pauseIndexing();
          }
        },
      ),
      if (isInQueue)
        CardContents.static(
          title: 'Queued for indexing',
          subtitle: 'This channel is waiting in the background queue',
          trailing: Icon(
            Icons.schedule_rounded,
            color: scheme.primary,
          ),
        )
      else if (isAnotherChannelIndexing ||
          (!isThisChannelIndexing && provider.channelQueue.isNotEmpty))
        CardContents.tapIcon(
          title: 'Add to indexing queue',
          subtitle: 'Queue this channel behind active jobs',
          icon: Icons.queue_play_next_rounded,
          color: scheme.onSecondaryContainer,
          colorBG: scheme.secondaryContainer,
          action: () {
            provider.enqueueChannel(channel);
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Channel added to indexing queue')),
            );
          },
        ),
      CardContents.tapIcon(
        title: provider.dict('export_data_title'),
        subtitle: provider.dict('export_data_desc'),
        icon: Icons.code_rounded,
        color: scheme.onPrimaryContainer,
        colorBG: scheme.primaryContainer,
        trailing: const Icon(Icons.download_rounded),
        action: () async {
          final String exportName =
              (channel['username']?.toString().isNotEmpty == true)
                  ? channel['username'].toString()
                  : channel['id'].toString();
          await provider.saveJSON(exportName, channel);
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(provider.dict('exported_data_desc'))),
            );
          }
        },
      ),
      CardContents.longTap(
        title: provider.dict('clear_index_title'),
        subtitle: '${provider.dict('clear_index_desc')} — Hold to confirm',
        action: () {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Hold down to confirm resetting indexing progress'),
            ),
          );
        },
        longAction: () => _resetChannelIndexing(context, provider, channel),
      ),
      CardContents.longTap(
        title: 'Delete channel',
        subtitle: 'Remove channel from indexed list — Hold to confirm',
        action: () {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Hold down to confirm deleting this channel'),
            ),
          );
        },
        longAction: () => _deleteChannel(context, provider, channel),
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Category.settings(
          title: provider.dict('indexed_title'),
          context: context,
        ),
        CardGroup(children: controlCards),
      ],
    );
  }

  Widget _buildRelationsHeader(
    BuildContext context,
    tgProvider provider, {
    required int totalCount,
    required int visibleCount,
  }) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool isFiltering = _relationsQuery.trim().isNotEmpty;
    final String countLabel =
        isFiltering ? '$visibleCount/$totalCount' : '$totalCount';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Category.settings(
          title: '${provider.dict('indexed_relations')} ($countLabel)',
          context: context,
        ),
        if (totalCount > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(15, 0, 15, 8),
            child: TextField(
              controller: _relationsSearchController,
              onChanged: (value) {
                setState(() {
                  _relationsQuery = value;
                });
              },
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Filter relations by name or ID...',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _relationsQuery.isNotEmpty
                    ? IconButton(
                        tooltip: 'Clear filter',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () {
                          _relationsSearchController.clear();
                          setState(() {
                            _relationsQuery = '';
                          });
                        },
                      )
                    : null,
                filled: true,
                fillColor: scheme.surfaceContainerHigh,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildRelationCardItem(
    BuildContext context,
    tgProvider provider,
    MapEntry<dynamic, dynamic> entry,
    int index,
    int totalCount,
  ) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;
    final String relKey = entry.key.toString();
    final dynamic reposts =
        entry.value is Map ? entry.value['reposts'] ?? 0 : 0;

    final Widget rowContent;
    if (provider.knownChannels.containsKey(relKey) &&
        provider.knownChannels[relKey] is Map) {
      final Map known = provider.knownChannels[relKey] as Map;
      final String relTitle = known['title']?.toString() ?? 'Channel';
      final String relUsername = known['username']?.toString() ?? '';
      final String relIdKey = known['id']?.toString() ?? relKey;
      final bool isAlreadyIndexed =
          provider.addedIndexes.containsKey(relIdKey);
      final bool isInQueue = provider.channelQueue.any(
        (c) => c['id']?.toString() == relIdKey,
      );
      final bool canEnqueue =
          known['id'] != null && relUsername != 'deleted';
      final bool canTapRow = isInQueue || isAlreadyIndexed || canEnqueue;

      void enqueueRelation() {
        if (isInQueue) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              const SnackBar(content: Text('Already in queue')),
            );
          return;
        }
        final Map<String, dynamic> channelMap =
            Map<String, dynamic>.from(known);
        provider.enqueueChannelFromMap(channelMap);
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text('Queued $relTitle for indexing')),
          );
      }

      rowContent = InkWell(
        onTap: canTapRow
            ? () {
                if (isInQueue) {
                  enqueueRelation();
                } else if (isAlreadyIndexed) {
                  provider.currentChannel = provider.addedIndexes[relIdKey];
                  Navigator.pushReplacement(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const IndexPage(),
                    ),
                  );
                } else {
                  enqueueRelation();
                }
              }
            : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 10,
          ),
          child: Row(
            children: [
              _buildChannelAvatar(
                context,
                provider,
                known['picfile'],
                relTitle,
                size: 46,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      relTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${provider.dict('reposts')} $reposts',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              if (isInQueue)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.schedule_rounded,
                        size: 16,
                        color: scheme.onSecondaryContainer,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'Queued',
                        style: textTheme.labelMedium?.copyWith(
                          color: scheme.onSecondaryContainer,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                )
              else if (isAlreadyIndexed)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.check_circle_outline_rounded,
                      size: 18,
                      color: scheme.primary,
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: scheme.primary,
                    ),
                  ],
                )
              else if (canEnqueue)
                IconButton(
                  tooltip: 'Queue for indexing',
                  icon: Icon(
                    Icons.add_circle_outline_rounded,
                    color: scheme.primary,
                  ),
                  onPressed: enqueueRelation,
                ),
            ],
          ),
        ),
      );
    } else {
      rowContent = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: scheme.primaryContainer,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(
                Icons.downloading_rounded,
                color: scheme.onPrimaryContainer,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    provider.dict('resolving_related_channel'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${provider.dict('reposts')} $reposts',
                    style: textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Card(
      clipBehavior: Clip.hardEdge,
      shape: RoundedRectangleBorder(
        borderRadius: _segmentedBorderRadius(index, totalCount),
      ),
      surfaceTintColor: scheme.primary,
      color: scheme.surfaceContainer,
      elevation: 3,
      margin: const EdgeInsets.symmetric(horizontal: 15, vertical: 2),
      child: SizedBox(
        width: double.infinity,
        child: rowContent,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<tgProvider>(
      builder: (context, provider, child) {
        final ColorScheme scheme = Theme.of(context).colorScheme;
        final Map channel = provider.currentChannel;
        final bool isThisChannelIndexing =
            channel.isNotEmpty && provider.isChannelActivelyIndexing(channel['id']);
        final bool isAnotherChannelIndexing =
            provider.isIndexing && !isThisChannelIndexing;
        final String pageTitle = channel.isNotEmpty
            ? (channel['title']?.toString() ?? provider.dict('channel_view'))
            : provider.dict('channel_view');

        final Map relations =
            channel.isNotEmpty && channel['relations'] is Map
                ? channel['relations'] as Map
                : const {};
        final List<MapEntry<dynamic, dynamic>> entries = channel.isEmpty
            ? const <MapEntry<dynamic, dynamic>>[]
            : _getSortedFilteredRelations(provider, channel);

        return Scaffold(
          body: LayoutBuilder(
            builder: (context, constraints) {
              final double horizontalPadding =
                  _computeHorizontalPadding(constraints.maxWidth);
              final EdgeInsets sliverInsets =
                  EdgeInsets.symmetric(horizontal: horizontalPadding);

              return CustomScrollView(
                slivers: [
                  SliverAppBar.large(
                    surfaceTintColor: Colors.transparent,
                    backgroundColor: scheme.surface,
                    scrolledUnderElevation: 0,
                    pinned: true,
                    automaticallyImplyLeading: false,
                    leading: Padding(
                      padding: const EdgeInsetsDirectional.only(start: 5),
                      child: IconButton(
                        icon: const Icon(Icons.arrow_back_rounded),
                        onPressed: () {
                          provider.confirmDelete = false;
                          provider.saveAll();
                          Navigator.maybePop(context);
                        },
                      ),
                    ),
                    title: Text(pageTitle),
                    actions: [
                      IconButton(
                        tooltip: provider.dict('constructed_graph'),
                        icon: const Icon(Icons.query_stats_rounded),
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(builder: (context) => relationsMap()),
                          );
                        },
                      ),
                    ],
                  ),
                  if (channel.isEmpty)
                    SliverPadding(
                      padding: sliverInsets,
                      sliver: SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 40),
                          child: EmptyStateView(
                            icon: Icons.hub_outlined,
                            title: provider.dict('no_indexed_title'),
                            description: provider.dict('no_indexed_desc'),
                          ),
                        ),
                      ),
                    )
                  else ...[
                    SliverPadding(
                      padding: sliverInsets,
                      sliver: SliverToBoxAdapter(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(height: 8),
                            if (isAnotherChannelIndexing)
                              _buildAnotherIndexingBanner(
                                  context, provider, channel),
                            _buildHeaderCard(context, provider, channel),
                            _buildControlsGroup(
                              context,
                              provider,
                              channel,
                              isThisChannelIndexing: isThisChannelIndexing,
                              isAnotherChannelIndexing: isAnotherChannelIndexing,
                            ),
                            _buildRelationsHeader(
                              context,
                              provider,
                              totalCount: relations.length,
                              visibleCount: entries.length,
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (entries.isEmpty)
                      SliverPadding(
                        padding: sliverInsets,
                        sliver: SliverToBoxAdapter(
                          child: CardGroup(
                            children: [
                              CardContents.static(
                                title: relations.isNotEmpty
                                    ? 'No matching relations'
                                    : (channel.containsKey('lastmsgid')
                                        ? provider.dict('no_relations_title')
                                        : provider.dict('no_messages_title')),
                                subtitle: relations.isNotEmpty
                                    ? 'Try a different channel name or ID'
                                    : (channel.containsKey('lastmsgid')
                                        ? provider.dict('no_relations_desc')
                                        : provider.dict('no_messages_desc')),
                              ),
                            ],
                          ),
                        ),
                      )
                    else
                      SliverPadding(
                        padding: sliverInsets,
                        sliver: SliverList.builder(
                          itemCount: entries.length,
                          itemBuilder: (context, index) =>
                              _buildRelationCardItem(
                            context,
                            provider,
                            entries[index],
                            index,
                            entries.length,
                          ),
                        ),
                      ),
                    const SliverToBoxAdapter(
                      child: SizedBox(height: 80),
                    ),
                  ],
                ],
              );
            },
          ),
        );
      },
    );
  }
}
