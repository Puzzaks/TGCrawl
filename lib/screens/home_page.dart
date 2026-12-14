import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:m3x/m3x.dart';
import 'package:provider/provider.dart';
import 'package:tgcrawl/screens/index_page.dart';
import 'package:tgcrawl/screens/indexes_page.dart';
import 'package:tgcrawl/screens/new_index_page.dart';
import 'package:tgcrawl/screens/relations_map.dart';
import 'package:tgcrawl/screens/settings_page.dart';
import 'package:tgcrawl/services/device_power_service.dart';
import 'package:tgcrawl/tgback.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  HomePageState createState() => HomePageState();
}

class HomePageState extends State<HomePage> {
  static const int _rollingWindowSeconds = 30;
  static const int _maxSpeedHistoryPoints = 36;

  int _selectedIndex = 0;
  Timer? _throughputTimer;
  int? _lastSampledTotal;
  bool _wasIndexing = false;
  final List<int> _deltaWindow = <int>[];
  final List<double> _speedHistory = <double>[];
  double _currentSmoothedSpeed = 0.0;
  double _peakSmoothedSpeed = 0.0;

  @override
  void initState() {
    super.initState();
    final tgProvider provider = context.read<tgProvider>();
    _lastSampledTotal = provider.totalIndexed;
    _wasIndexing = provider.isIndexing;
    _throughputTimer = Timer.periodic(
      const Duration(seconds: 1),
      _sampleThroughput,
    );
  }

  @override
  void dispose() {
    _throughputTimer?.cancel();
    super.dispose();
  }

  void _sampleThroughput(Timer _) {
    if (!mounted) return;
    final tgProvider provider = context.read<tgProvider>();
    final bool isIndexing = provider.isIndexing;
    final int currentTotal = provider.totalIndexed;

    if (isIndexing) {
      int delta = 0;
      if (!_wasIndexing) {
        _wasIndexing = true;
        _deltaWindow.clear();
        _peakSmoothedSpeed = 0.0;
      }
      if (_lastSampledTotal == null || currentTotal < _lastSampledTotal!) {
        _lastSampledTotal = currentTotal;
      } else {
        delta = (currentTotal - _lastSampledTotal!).clamp(0, 1000000);
        _lastSampledTotal = currentTotal;
      }

      _deltaWindow.add(delta);
      if (_deltaWindow.length > _rollingWindowSeconds) {
        _deltaWindow.removeAt(0);
      }

      final int windowSum = _deltaWindow.fold<int>(0, (sum, d) => sum + d);
      final double smoothedSpeed = windowSum / _deltaWindow.length;

      _currentSmoothedSpeed = smoothedSpeed;
      if (smoothedSpeed > _peakSmoothedSpeed) {
        _peakSmoothedSpeed = smoothedSpeed;
      }

      _speedHistory.add(smoothedSpeed);
      if (_speedHistory.length > _maxSpeedHistoryPoints) {
        _speedHistory.removeAt(0);
      }

      setState(() {});
    } else {
      _wasIndexing = false;
      _lastSampledTotal = currentTotal;
      _deltaWindow.clear();

      if (_speedHistory.isNotEmpty &&
          (_currentSmoothedSpeed > 0.05 || _speedHistory.last > 0.05)) {
        final double decayed = _currentSmoothedSpeed * 0.6;
        _currentSmoothedSpeed = decayed < 0.05 ? 0.0 : decayed;
        _speedHistory.add(_currentSmoothedSpeed);
        if (_speedHistory.length > _maxSpeedHistoryPoints) {
          _speedHistory.removeAt(0);
        }
        setState(() {});
      }
    }
  }

  String _formatCount(int value) {
    final bool negative = value < 0;
    final String digits = value.abs().toString();
    final StringBuffer buffer = StringBuffer();
    for (int i = 0; i < digits.length; i++) {
      final int remaining = digits.length - i;
      if (i > 0 && remaining % 3 == 0) {
        buffer.write(',');
      }
      buffer.write(digits[i]);
    }
    return negative ? '-$buffer' : buffer.toString();
  }

  Widget _buildAvatarFallback(BuildContext context, String initial) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Container(
      width: 60,
      height: 60,
      color: scheme.primaryContainer,
      child: Center(
        child: Text(
          initial,
          style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.bold,
                color: scheme.onPrimaryContainer,
              ),
        ),
      ),
    );
  }

  Widget _buildUserProfileCard(BuildContext context, tgProvider provider) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;

    final String firstName =
        (provider.userData['first_name']?.toString() ?? '').trim();
    final String lastName =
        (provider.userData['last_name']?.toString() ?? '').trim();
    final String fullName =
        [firstName, lastName].where((part) => part.isNotEmpty).join(' ');
    final String displayName =
        fullName.isNotEmpty ? fullName : 'Telegram Account';
    final String initial =
        displayName.isNotEmpty ? displayName[0].toUpperCase() : 'T';

    final dynamic usernames = provider.userData['usernames'];
    final String? editableUsername = usernames is Map
        ? usernames['editable_username']?.toString()
        : null;
    final String usernameLabel =
        (editableUsername != null && editableUsername.isNotEmpty)
            ? '@$editableUsername'
            : provider.dict('no_username');

    final Widget avatar = ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: provider.hasValidPic(provider.userPic)
          ? Image.file(
              File(provider.userPic),
              width: 60,
              height: 60,
              fit: BoxFit.cover,
              errorBuilder: (ctx, error, stackTrace) =>
                  _buildAvatarFallback(ctx, initial),
            )
          : _buildAvatarFallback(context, initial),
    );

    return CardGroup(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              avatar,
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      displayName,
                      style: textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      usernameLabel,
                      style: textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.send_rounded,
                      size: 14,
                      color: scheme.onPrimaryContainer,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Telegram',
                      style: textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: scheme.onPrimaryContainer,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _openActiveChannel(
    BuildContext context,
    tgProvider provider,
    Map<dynamic, dynamic>? activeChannel,
  ) {
    if (activeChannel == null || activeChannel.isEmpty) return;
    provider.currentChannel = activeChannel;
    provider.displayChannel = activeChannel;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const IndexPage(),
      ),
    );
  }

  void _showLogsModal(BuildContext context, tgProvider provider) {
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
                      Icon(Icons.terminal_rounded, color: scheme.primary),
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

  String? _pauseReasonLabel(tgProvider provider) {
    switch (provider.indexingPauseReason) {
      case 'waiting_charging':
        return 'Paused — waiting for charger';
      case 'waiting_schedule':
        return 'Paused — outside schedule (${DevicePowerService.formatMinutes(provider.backgroundScheduleStartMinutes)}–${DevicePowerService.formatMinutes(provider.backgroundScheduleEndMinutes)})';
      case 'fgs_limit':
        return 'Paused — Android 6h limit reached (tap to resume)';
      case 'network_backoff':
        return 'Retrying — waiting for network';
      case null:
        return null;
      default:
        return 'Paused — ${provider.indexingPauseReason}';
    }
  }

  Widget _buildLiveIndexingSection(BuildContext context, tgProvider provider) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Map<dynamic, dynamic>? activeChannel =
        provider.activeIndexingChannel ??
            (provider.currentChannel.isNotEmpty
                ? provider.currentChannel
                : null);
    final bool hasActiveChannel =
        activeChannel != null && activeChannel.isNotEmpty;
    final String activeTitle = hasActiveChannel
        ? (activeChannel['title']?.toString() ??
            provider.dict('indexing_title'))
        : provider.dict('indexed_title');

    final int queueCount = provider.channelQueue.length;
    final String queueSuffix = queueCount > 0 ? ' • $queueCount queued' : '';
    final String? pauseStatusText = _pauseReasonLabel(provider);
    final String statusText = pauseStatusText != null
        ? '$pauseStatusText$queueSuffix'
        : provider.isIndexing
            ? '${provider.dict(provider.indexingStatus)}$queueSuffix'
            : hasActiveChannel
                ? '${provider.dict('ready_to_index')}$queueSuffix'
                : '${provider.dict('ready_to_index')} • ${provider.addedIndexes.length} ${provider.dict('indexed_channels').toLowerCase()}';

    final dynamic rawPct = activeChannel?['donepercent'];
    final double? progress = provider.isIndexing && rawPct is num
        ? (rawPct.toDouble() / 100.0).clamp(0.0, 1.0)
        : null;

    final bool showThroughputCard =
        provider.isIndexing || _speedHistory.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Category.settings(
          title: provider.dict('indexed_title'),
          context: context,
        ),
        SyncStatusCard(
          title: activeTitle,
          statusText: statusText,
          isSyncing: provider.isIndexing,
          progress: progress,
          onSyncTap: () {
            if (provider.indexingPauseReason == 'fgs_limit' &&
                hasActiveChannel) {
              provider.startIndexingChannel(activeChannel);
            } else if (hasActiveChannel) {
              _openActiveChannel(context, provider, activeChannel);
            } else {
              setState(() => _selectedIndex = 1);
            }
          },
        ),
        if (showThroughputCard)
          _buildThroughputCard(
            context,
            provider,
            onTap: hasActiveChannel
                ? () => _openActiveChannel(context, provider, activeChannel)
                : null,
          ),
        if (hasActiveChannel) ...[
          const SizedBox(height: 4),
          CardGroup(
            children: [
              CardContents.tapIcon(
                title: activeTitle,
                subtitle: provider.isIndexing
                    ? 'Open active indexing monitor'
                    : 'Open channel index details',
                icon: Icons.open_in_new_rounded,
                color: scheme.onPrimaryContainer,
                colorBG: scheme.primaryContainer,
                trailing: const Icon(Icons.chevron_right_rounded),
                action: () =>
                    _openActiveChannel(context, provider, activeChannel),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildThroughputCard(
    BuildContext context,
    tgProvider provider, {
    VoidCallback? onTap,
  }) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;
    final bool isOnline = provider.isIndexing;
    final Color accentColor = isOnline ? scheme.primary : scheme.outline;
    final String statusSubtitle = isOnline
        ? provider.dict(provider.indexingStatus)
        : 'Idle • ${_rollingWindowSeconds}s rolling average';
    final List<double> historySnapshot = List<double>.of(_speedHistory);

    final Widget cardBody = Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                Icons.speed_rounded,
                size: 18,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Indexing Throughput',
                  style: textTheme.labelLarge?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              AnimatedContainer(
                duration: const Duration(milliseconds: 300),
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: accentColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${_currentSmoothedSpeed.toStringAsFixed(1)} msg/s',
                      style: textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        letterSpacing: -0.3,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      statusSubtitle,
                      style: textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontWeight: FontWeight.w500,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              if (_peakSmoothedSpeed > 0) ...[
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Peak',
                      style: textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    Text(
                      '${_peakSmoothedSpeed.toStringAsFixed(1)} msg/s',
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          Container(
            height: 68,
            width: double.infinity,
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(14),
            ),
            clipBehavior: Clip.antiAlias,
            child: CustomPaint(
              painter: _ThroughputSparklinePainter(
                history: historySnapshot,
                maxPoints: _maxSpeedHistoryPoints,
                color: accentColor,
                guideColor: scheme.outlineVariant.withValues(alpha: 0.35),
                showLiveDot: isOnline && historySnapshot.isNotEmpty,
              ),
            ),
          ),
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 4),
      child: Card(
        margin: EdgeInsets.zero,
        color: scheme.surfaceContainer,
        surfaceTintColor: scheme.primary,
        clipBehavior: Clip.hardEdge,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
        child: onTap != null
            ? InkWell(onTap: onTap, child: cardBody)
            : cardBody,
      ),
    );
  }

  Widget _buildStatTrailing(BuildContext context, int count) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        _formatCount(count),
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: scheme.onSecondaryContainer,
            ),
      ),
    );
  }

  Widget _buildOverviewStatsSection(BuildContext context, tgProvider provider) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Category.settings(
          title: 'Overview',
          context: context,
        ),
        CardGroup(
          children: [
            CardContents.static(
              title: provider.dict('indexed_messages'),
              subtitle: 'Total messages analyzed across channels',
              trailing: _buildStatTrailing(context, provider.totalIndexed),
            ),
            CardContents.static(
              title: provider.dict('indexed_reposts'),
              subtitle: 'Forwarded messages detected',
              trailing: _buildStatTrailing(context, provider.totalReposts),
            ),
            CardContents.static(
              title: provider.dict('indexed_relations'),
              subtitle: 'Unique channel-to-channel links',
              trailing: _buildStatTrailing(context, provider.totalRelations),
            ),
            CardContents.tap(
              title: provider.dict('indexed_channels'),
              subtitle:
                  '${provider.dict('channels')} ${_formatCount(provider.addedIndexes.length)}',
              trailing: _buildStatTrailing(
                context,
                provider.addedIndexes.length,
              ),
              action: () {
                provider.filterIndexedChannels();
                setState(() => _selectedIndex = 1);
              },
            ),
            CardContents.static(
              title: provider.dict('indexed_related'),
              subtitle: 'Known channels discovered via reposts',
              trailing: _buildStatTrailing(
                context,
                provider.knownChannels.length,
              ),
            ),
            if (provider.addedIndexes.isNotEmpty)
              CardContents.progress(
                title: provider.graphConstructed
                    ? provider.dict('constructed_graph')
                    : provider.dict('constructing_graph'),
                subtitle: 'Relations graph',
                subsubtitle:
                    '${provider.graphDone.length} / ${provider.graphTotal.length}',
                progress: provider.graphTotal.isEmpty
                    ? 0.0
                    : provider.graphDone.length / provider.graphTotal.length,
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildQuickActionsSection(BuildContext context, tgProvider provider) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Category.settings(
          title: 'Quick Actions',
          context: context,
        ),
        CardGroup(
          children: [
            CardContents.tapIcon(
              title: 'Add / Discover Channels',
              subtitle: provider.dict('index_channel'),
              icon: Icons.add_circle_outline_rounded,
              color: scheme.onPrimaryContainer,
              colorBG: scheme.primaryContainer,
              trailing: const Icon(Icons.chevron_right_rounded),
              action: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => NewIndexPage(),
                  ),
                );
              },
            ),
            CardContents.tapIcon(
              title: 'View Logs',
              subtitle: '${provider.analytics.logs.length} engine events',
              icon: Icons.terminal_rounded,
              color: scheme.onSecondaryContainer,
              colorBG: scheme.secondaryContainer,
              trailing: const Icon(Icons.chevron_right_rounded),
              action: () => _showLogsModal(context, provider),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildDashboardTab(BuildContext context, tgProvider provider) {
    return SliverPageScaffold(
      title: provider.dict('welcome_title'),
      showBackButton: false,
      maxContentWidth: 880.0,
      children: [
        _buildUserProfileCard(context, provider),
        _buildLiveIndexingSection(context, provider),
        _buildOverviewStatsSection(context, provider),
        _buildQuickActionsSection(context, provider),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<tgProvider>(
      builder: (context, provider, _) {
        final List<AdaptiveNavDestination> destinations = [
          AdaptiveNavDestination(
            icon: Icons.dashboard_outlined,
            selectedIcon: Icons.dashboard,
            label: 'Dashboard',
          ),
          AdaptiveNavDestination(
            icon: Icons.list_alt_outlined,
            selectedIcon: Icons.list_alt,
            label: provider.dict('indexed_channels'),
            badgeLabel: provider.addedIndexes.isNotEmpty
                ? provider.addedIndexes.length.toString()
                : null,
          ),
          const AdaptiveNavDestination(
            icon: Icons.hub_outlined,
            selectedIcon: Icons.hub,
            label: 'Map',
          ),
          AdaptiveNavDestination(
            icon: Icons.settings_outlined,
            selectedIcon: Icons.settings,
            label: provider.dict('settings'),
          ),
        ];

        final Widget activeBody = switch (_selectedIndex) {
          0 => _buildDashboardTab(context, provider),
          1 => IndexesPage(),
          2 => RelationsMap(),
          3 => const SettingsPage(),
          _ => _buildDashboardTab(context, provider),
        };

        return AdaptiveNavScaffold(
          selectedIndex: _selectedIndex,
          onDestinationSelected: (index) {
            if (index == 1) {
              provider.filterIndexedChannels();
            }
            setState(() => _selectedIndex = index);
          },
          destinations: destinations,
          body: activeBody,
        );
      },
    );
  }
}

class _ThroughputSparklinePainter extends CustomPainter {
  final List<double> history;
  final int maxPoints;
  final Color color;
  final Color guideColor;
  final bool showLiveDot;

  const _ThroughputSparklinePainter({
    required this.history,
    required this.maxPoints,
    required this.color,
    required this.guideColor,
    required this.showLiveDot,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    const double topPad = 10.0;
    const double bottomPad = 10.0;
    const double rightPad = 8.0;
    final double usableWidth = math.max(1.0, size.width - rightPad);
    final double usableHeight = math.max(1.0, size.height - topPad - bottomPad);

    final Paint guidePaint = Paint()
      ..color = guideColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    final double midY = topPad + usableHeight * 0.5;
    final double baseY = size.height - bottomPad;
    canvas.drawLine(Offset(0, midY), Offset(size.width, midY), guidePaint);
    canvas.drawLine(Offset(0, baseY), Offset(size.width, baseY), guidePaint);

    if (history.isEmpty) return;

    final double maxVal = history.fold<double>(0.0, math.max);
    final int effectiveMax = maxPoints > 1 ? maxPoints : 2;
    final double step = usableWidth / (effectiveMax - 1);
    final double startX = usableWidth - ((history.length - 1) * step);

    final List<Offset> points = List<Offset>.generate(history.length, (i) {
      final double norm =
          maxVal > 0 ? (history[i] / maxVal).clamp(0.0, 1.0) : 0.0;
      final double x = startX + (i * step);
      final double y = topPad + usableHeight * (1.0 - norm);
      return Offset(x, y);
    });

    final Path linePath = Path()..moveTo(points.first.dx, points.first.dy);
    if (points.length == 1) {
      linePath.lineTo(usableWidth, points.first.dy);
    } else {
      for (int i = 0; i < points.length - 1; i++) {
        final Offset p0 = points[i];
        final Offset p1 = points[i + 1];
        final double controlX = (p0.dx + p1.dx) / 2;
        linePath.cubicTo(controlX, p0.dy, controlX, p1.dy, p1.dx, p1.dy);
      }
    }

    final Path fillPath = Path.from(linePath)
      ..lineTo(points.last.dx, size.height)
      ..lineTo(points.first.dx, size.height)
      ..close();

    final Paint fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          color.withValues(alpha: 0.24),
          color.withValues(alpha: 0.02),
        ],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height))
      ..style = PaintingStyle.fill;
    canvas.drawPath(fillPath, fillPaint);

    final Paint strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(linePath, strokePaint);

    if (showLiveDot) {
      final Offset last = points.last;
      canvas.drawCircle(
        last,
        6.0,
        Paint()..color = color.withValues(alpha: 0.22),
      );
      canvas.drawCircle(
        last,
        3.2,
        Paint()..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ThroughputSparklinePainter oldDelegate) {
    if (oldDelegate.color != color ||
        oldDelegate.guideColor != guideColor ||
        oldDelegate.showLiveDot != showLiveDot ||
        oldDelegate.maxPoints != maxPoints ||
        oldDelegate.history.length != history.length) {
      return true;
    }
    for (int i = 0; i < history.length; i++) {
      if (oldDelegate.history[i] != history[i]) return true;
    }
    return false;
  }
}
