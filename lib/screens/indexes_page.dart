import 'dart:io';
import 'package:flutter/material.dart';
import 'package:m3x/m3x.dart';
import 'package:provider/provider.dart';
import 'package:tgcrawl/screens/index_page.dart';
import 'package:tgcrawl/screens/new_index_page.dart';
import 'package:tgcrawl/tgback.dart';

class IndexesPage extends StatefulWidget {
  const IndexesPage({super.key});

  @override
  IndexesPageState createState() => IndexesPageState();
}

class IndexesPageState extends State<IndexesPage> {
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
    double size = 48,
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
      borderRadius: BorderRadius.circular(14),
      child: provider.hasValidPic(picFile)
          ? Image.file(
              File(picFile as String),
              width: size,
              height: size,
              cacheWidth: 96,
              cacheHeight: 96,
              gaplessPlayback: true,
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

  void _openNewIndexPage(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const NewIndexPage()),
    );
  }

  void _openChannelDetail(BuildContext context, tgProvider provider, Map channel) {
    final String idKey = channel['id'].toString();
    final dynamic stored = provider.addedIndexes[idKey];
    provider.currentChannel = stored is Map ? stored : channel;
    provider.confirmDelete = false;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const IndexPage()),
    );
  }

  Widget _buildIndexingBanner(BuildContext context, tgProvider provider) {
    final Map<dynamic, dynamic>? activeChannel =
        provider.activeIndexingChannel ??
            (provider.currentChannel.isNotEmpty
                ? provider.currentChannel
                : null);

    if (!provider.isIndexing || activeChannel == null || activeChannel.isEmpty) {
      return const SizedBox.shrink();
    }

    final String activeTitle =
        provider.activeIndexingChannel?['title']?.toString() ??
            provider.currentChannel['title']?.toString() ??
            provider.dict('indexing_title');
    final double pct = _readDonePercent(activeChannel);
    final String statusLabel = provider.isAutoSaving
        ? provider.dict('saving')
        : provider.dict(provider.indexingStatus);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Category.settings(
          title: provider.dict('indexing_title'),
          context: context,
        ),
        CardGroup(
          children: [
            InkWell(
              onTap: () {
                provider.currentChannel = activeChannel;
                provider.confirmDelete = false;
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (context) => const IndexPage()),
                );
              },
              child: CardContents.progress(
                title: activeTitle,
                subtitle: statusLabel,
                subsubtitle: '${pct.toStringAsFixed(1)}%',
                progress: provider.isAutoSaving ? -1.0 : pct / 100.0,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildQueueHeader(BuildContext context, tgProvider provider) {
    return Category.settings(
      title: 'Indexing Queue (${provider.channelQueue.length})',
      context: context,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!provider.isIndexing)
            FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              onPressed: () {
                if (provider.channelQueue.isNotEmpty) {
                  provider.startIndexingChannel(provider.channelQueue.first);
                }
              },
              icon: const Icon(Icons.play_arrow_rounded, size: 18),
              label: const Text('Resume Queue'),
            ),
          IconButton(
            icon: const Icon(Icons.clear_all_rounded, size: 20),
            tooltip: 'Clear queue',
            visualDensity: VisualDensity.compact,
            onPressed: provider.clearQueue,
          ),
        ],
      ),
    );
  }

  Widget _buildQueueCardItem(
    BuildContext context,
    tgProvider provider,
    Map ch,
    int index,
    int totalCount,
  ) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;
    final String title = ch['title']?.toString() ?? 'Channel';
    final String rawUsername = ch['username']?.toString() ?? '';

    return Padding(
      key: ValueKey('queue_${ch['id'] ?? index}'),
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 2),
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.hardEdge,
        shape: RoundedRectangleBorder(
          borderRadius: _segmentedBorderRadius(index, totalCount),
        ),
        surfaceTintColor: scheme.primary,
        color: scheme.surfaceContainer,
        elevation: 3,
        child: Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: () => _openChannelDetail(context, provider, ch),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.tertiaryContainer,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '#${index + 1}',
                          style: textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: scheme.onTertiaryContainer,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      _buildChannelAvatar(
                        context,
                        provider,
                        ch['picfile'],
                        title,
                        size: 40,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (rawUsername.isNotEmpty)
                              Text(
                                '@$rawUsername',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close_rounded, size: 20),
                        tooltip: 'Remove from queue',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => provider.removeFromQueue(ch['id']),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: ReorderableDragStartListener(
                index: index,
                child: Icon(
                  Icons.drag_handle_rounded,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildChannelCardItem(
    BuildContext context,
    tgProvider provider,
    Map channel,
    int index,
    int totalCount,
  ) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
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
        child: _buildChannelTile(context, provider, channel),
      ),
    );
  }

  Widget _buildChannelTile(BuildContext context, tgProvider provider, Map channel) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;
    final String title = channel['title']?.toString() ?? 'Channel';
    final String rawUsername = channel['username']?.toString() ?? '';
    final String subtitle = rawUsername.isNotEmpty
        ? '@$rawUsername'
        : provider.dict('no_username');
    final bool hasProgress = channel.containsKey('donepercent');
    final double pct = _readDonePercent(channel);
    final bool isActive = provider.isChannelActivelyIndexing(channel['id']);
    final int qPos = provider.queuePosition(channel['id']);

    return InkWell(
      onTap: () => _openChannelDetail(context, provider, channel),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            _buildChannelAvatar(context, provider, channel['picfile'], title),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  if (hasProgress) ...[
                    const SizedBox(height: 8),
                    LinearProgressIndicator(
                      value: pct / 100.0,
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            if (isActive) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: scheme.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Indexing',
                      style: textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: scheme.onPrimaryContainer,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
            ] else if (qPos > 0) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: scheme.tertiaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.schedule_rounded,
                      size: 13,
                      color: scheme.onTertiaryContainer,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'Queued #$qPos',
                      style: textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: scheme.onTertiaryContainer,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
            ],
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: isActive
                    ? scheme.primaryContainer
                    : pct >= 100.0
                        ? scheme.secondaryContainer
                        : scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                '${pct.toStringAsFixed(0)}%',
                style: textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: isActive
                      ? scheme.onPrimaryContainer
                      : pct >= 100.0
                          ? scheme.onSecondaryContainer
                          : scheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<tgProvider>(
      builder: (context, provider, child) {
        final bool hasAnyChannels = provider.addedIndexes.isNotEmpty;
        final List<Map> visibleChannels =
            provider.displayIndexes.whereType<Map>().toList();
        final double bottomClearance = MediaQuery.paddingOf(context).bottom + 96;

        return LayoutBuilder(
          builder: (context, constraints) {
            final double horizontalPadding =
                _computeHorizontalPadding(constraints.maxWidth);
            final EdgeInsets sliverInsets =
                EdgeInsets.symmetric(horizontal: horizontalPadding);

            return SliverPageScaffold(
              title: provider.dict('indexed_channels'),
              floatingActionButton: FloatingActionButton.extended(
                onPressed: () => _openNewIndexPage(context),
                icon: const Icon(Icons.add_rounded),
                label: Text(provider.dict('add')),
              ),
              slivers: [
                if (provider.isIndexing)
                  SliverPadding(
                    padding: sliverInsets,
                    sliver: SliverToBoxAdapter(
                      child: _buildIndexingBanner(context, provider),
                    ),
                  ),
                if (provider.channelQueue.isNotEmpty) ...[
                  SliverPadding(
                    padding: sliverInsets,
                    sliver: SliverToBoxAdapter(
                      child: _buildQueueHeader(context, provider),
                    ),
                  ),
                  SliverPadding(
                    padding: sliverInsets,
                    sliver: SliverReorderableList(
                      itemCount: provider.channelQueue.length,
                      onReorderItem: (oldIndex, newIndex) {
                        final int adjustedNewIndex =
                            newIndex > oldIndex ? newIndex + 1 : newIndex;
                        provider.reorderQueue(oldIndex, adjustedNewIndex);
                      },
                      proxyDecorator: (child, index, animation) => Material(
                        elevation: 6,
                        color: Colors.transparent,
                        borderRadius: const BorderRadius.all(
                          Radius.circular(20),
                        ),
                        child: child,
                      ),
                      itemBuilder: (context, index) => _buildQueueCardItem(
                        context,
                        provider,
                        provider.channelQueue[index],
                        index,
                        provider.channelQueue.length,
                      ),
                    ),
                  ),
                ],
                if (!hasAnyChannels)
                  SliverPadding(
                    padding: sliverInsets,
                    sliver: SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 40),
                        child: EmptyStateView(
                          icon: Icons.hub_outlined,
                          title: provider.dict('no_indexed_title'),
                          description: provider.dict('no_indexed_desc'),
                          actionLabel: provider.dict('add'),
                          actionIcon: Icons.add_rounded,
                          onAction: () => _openNewIndexPage(context),
                        ),
                      ),
                    ),
                  )
                else ...[
                  SliverPadding(
                    padding: sliverInsets,
                    sliver: SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(15, 12, 15, 8),
                        child: TextField(
                          controller: provider.channelFilter,
                          onChanged: (_) => provider.filterIndexedChannels(),
                          textInputAction: TextInputAction.search,
                          decoration: InputDecoration(
                            prefixIcon: const Icon(Icons.filter_list_rounded),
                            suffixIcon: provider.channelFilter.text.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.clear_rounded),
                                    onPressed: () {
                                      provider.channelFilter.clear();
                                      provider.filterIndexedChannels();
                                    },
                                  )
                                : null,
                            labelText: provider.dict('filter_channels'),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(20),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (visibleChannels.isEmpty)
                    SliverPadding(
                      padding: sliverInsets,
                      sliver: SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 24),
                          child: EmptyStateView(
                            icon: Icons.search_off_rounded,
                            title: provider.dict('channel_not_found_title'),
                            description: provider.dict('filter_channels'),
                            actionLabel: provider.dict('cancel'),
                            actionIcon: Icons.clear_rounded,
                            onAction: () {
                              provider.channelFilter.clear();
                              provider.filterIndexedChannels();
                            },
                          ),
                        ),
                      ),
                    )
                  else ...[
                    SliverPadding(
                      padding: sliverInsets,
                      sliver: SliverToBoxAdapter(
                        child: Category.settings(
                          title:
                              '${provider.dict('channels')} ${visibleChannels.length}',
                          context: context,
                        ),
                      ),
                    ),
                    SliverPadding(
                      padding: sliverInsets,
                      sliver: SliverList.builder(
                        itemCount: visibleChannels.length,
                        itemBuilder: (context, index) => _buildChannelCardItem(
                          context,
                          provider,
                          visibleChannels[index],
                          index,
                          visibleChannels.length,
                        ),
                      ),
                    ),
                  ],
                ],
                SliverToBoxAdapter(
                  child: SizedBox(height: bottomClearance),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
