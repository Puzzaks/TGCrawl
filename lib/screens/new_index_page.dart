import 'dart:io';
import 'package:flutter/material.dart';
import 'package:m3x/m3x.dart';
import 'package:provider/provider.dart';
import 'package:tgcrawl/screens/index_page.dart';
import 'package:tgcrawl/tgback.dart';

class NewIndexPage extends StatefulWidget {
  const NewIndexPage({super.key});

  @override
  NewIndexPageState createState() => NewIndexPageState();
}

class NewIndexPageState extends State<NewIndexPage> {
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
              fit: BoxFit.cover,
              errorBuilder: (context, error, stackTrace) => fallback(),
            )
          : fallback(),
    );
  }

  Future<void> _addCandidateAndOpen(BuildContext context, tgProvider provider) async {
    if (provider.candidateChannel.isEmpty) return;
    final Map<String, dynamic> candidate =
        Map<String, dynamic>.from(provider.candidateChannel);
    final String idKey = candidate['id'].toString();

    await provider.updateIndexedChannels(idKey, candidate);
    provider.currentChannel = provider.addedIndexes[idKey] ?? candidate;
    provider.retreiveFullChannelInfo(provider.currentChannel['id']);
    provider.graphConnections.add(provider.currentChannel['id']);
    provider.filterIndexedChannels();
    provider.channelSearch.text = '';
    provider.candidateChannel = {};
    provider.channelNotFound = false;

    if (context.mounted) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (context) => const IndexPage()),
      );
    }
  }

  Widget _buildSearchResult(BuildContext context, tgProvider provider) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;

    if (provider.loadingSearch) {
      return CardGroup(
        children: [
          CardContents.progress(
            title: provider.dict('channel_searching_title'),
            subtitle: provider.dict('channel_searching_desc'),
            subsubtitle: '',
            progress: -1.0,
          ),
        ],
      );
    }

    if (provider.candidateChannel.isNotEmpty) {
      final String title = provider.candidateChannel['title']?.toString() ?? 'Channel';
      final String username = provider.candidateChannel['username']?.toString() ?? '';

      return CardGroup(
        children: [
          InkWell(
            onTap: () => _addCandidateAndOpen(context, provider),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  _buildChannelAvatar(
                    context,
                    provider,
                    provider.candidateChannel['picfile'],
                    title,
                    size: 56,
                  ),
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
                  const SizedBox(width: 12),
                  FilledButton.icon(
                    onPressed: () => _addCandidateAndOpen(context, provider),
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('Add & Index'),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    if (provider.channelNotFound) {
      return CardGroup(
        children: [
          CardContents.tapIcon(
            title: provider.dict('channel_not_found_title'),
            subtitle: provider.dict('channel_not_found_desc'),
            icon: Icons.error_outline_rounded,
            color: scheme.onErrorContainer,
            colorBG: scheme.errorContainer,
            action: () => provider.searchChannel(),
          ),
        ],
      );
    }

    return TextPart.infoShort(
      title: provider.dict('channel_search_desc'),
      subtitle: '',
      action: () {},
      context: context,
    );
  }

  Widget _buildSubscribedSection(BuildContext context, tgProvider provider) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Category.settings(
          title: 'Subscribed Channels',
          context: context,
          trailing: provider.subscribedChannels.isNotEmpty
              ? Text(
                  '${provider.subscribedChannels.length}',
                  style: textTheme.labelMedium?.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                )
              : null,
        ),
        CardGroup(
          children: [
            CardContents.tapIcon(
              title: 'Scan Subscribed Channels',
              subtitle: provider.subscribedChannels.isEmpty
                  ? 'Discover Telegram channels you are already subscribed to'
                  : 'Refresh your subscribed channels list',
              icon: Icons.radar_rounded,
              color: scheme.onPrimaryContainer,
              colorBG: scheme.primaryContainer,
              trailing: provider.loadingSubscribed
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    )
                  : const Icon(Icons.chevron_right_rounded),
              action: () {
                if (!provider.loadingSubscribed) {
                  provider.fetchSubscribedChannels();
                }
              },
            ),
          ],
        ),
        if (provider.loadingSubscribed) ...[
          const SizedBox(height: 8),
          CardGroup(
            children: [
              CardContents.progress(
                title: 'Scanning subscribed channels...',
                subtitle: 'Reading your Telegram chat list via TDLib',
                subsubtitle: '',
                progress: -1.0,
              ),
            ],
          ),
        ] else if (provider.subscribedChannels.isNotEmpty) ...[
          const SizedBox(height: 8),
          CardGroup(
            children: provider.subscribedChannels.map((ch) {
              final String idKey = ch['id'].toString();
              final String title = ch['title']?.toString() ?? 'Channel';
              final bool isIndexed = provider.addedIndexes.containsKey(idKey);

              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Row(
                  children: [
                    _buildChannelAvatar(
                      context,
                      provider,
                      ch['picfile'],
                      title,
                      size: 44,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    if (isIndexed)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.secondaryContainer,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.check_circle_rounded,
                              size: 16,
                              color: scheme.onSecondaryContainer,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Indexed',
                              style: textTheme.labelMedium?.copyWith(
                                color: scheme.onSecondaryContainer,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      FilledButton.tonalIcon(
                        onPressed: () {
                          provider.enqueueChannelFromMap(ch);
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Queued "$title" for indexing'),
                            ),
                          );
                        },
                        icon: const Icon(Icons.playlist_add_rounded, size: 18),
                        label: Text(provider.dict('add')),
                      ),
                  ],
                ),
              );
            }).toList(),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<tgProvider>(
      builder: (context, provider, child) {
        return SliverPageScaffold(
          title: provider.dict('index_channel'),
          showBackButton: true,
          children: [
            Category.settings(
              title: provider.dict('channel_search'),
              context: context,
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 15),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: provider.channelSearch,
                      autofocus: false,
                      keyboardType: TextInputType.text,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => provider.searchChannel(),
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search_rounded),
                        labelText: provider.dict('channel_search'),
                        hintText: '@username or https://t.me/...',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(20),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    onPressed: provider.loadingSearch
                        ? null
                        : () => provider.searchChannel(),
                    icon: const Icon(Icons.search_rounded),
                    label: Text(provider.dict('search')),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            _buildSearchResult(context, provider),
            _buildSubscribedSection(context, provider),
          ],
        );
      },
    );
  }
}
