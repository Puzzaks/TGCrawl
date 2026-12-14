import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:m3x/m3x.dart';
import 'package:m3x_graph/m3x_graph.dart';
import 'package:provider/provider.dart';
import 'package:tgcrawl/screens/index_page.dart';
import 'package:tgcrawl/tgback.dart';

// Backward-compatible alias for any legacy callers referencing `relationsMap`.
// ignore: camel_case_types
typedef relationsMap = RelationsMap;

enum _ViewportMode {
  fullscreen,
  framedHud,
  splitInspector,
}

class RelationsMap extends StatefulWidget {
  const RelationsMap({super.key});

  @override
  State<RelationsMap> createState() => _RelationsMapState();
}

class _RelationsMapState extends State<RelationsMap> {
  static const Duration _layoutAnimDuration = Duration(milliseconds: 280);
  static const Curve _layoutAnimCurve = Curves.easeOutCubic;
  static const double _framedMargin = 12.0;
  static const double _cardRadius = 24.0;
  static const double _hudHeight = 58.0;
  static const double _sectionGap = 10.0;
  static const List<int> _minRepostPresets = <int>[1, 2, 5, 10, 25];
  static const List<int?> _maxNodePresets = <int?>[null, 500, 1500, 3000];

  final M3xGraphController _graphController = M3xGraphController();

  _ViewportMode _viewportMode = _ViewportMode.framedHud;
  double _compactDragDelta = 0.0;

  String? _selectedChannelId;
  int _minReposts = 1;
  int _focusHops = 0; // 0 = All, 1 = 1-Hop, 2 = 2-Hop
  GraphFilterDirection _filterDirection = GraphFilterDirection.both;
  int? _maxNodes;
  GraphLayoutConfig _layoutConfig = const GraphLayoutConfig();

  // Isolate OSINT analytics & display encoding state.
  GraphAnalyticsResult _analytics = GraphAnalyticsResult.empty;
  int _analyticsGeneration = 0;
  bool _colorByCommunity = true;
  Map<String, Color>? _communityColors;
  bool _sizeBySubscribers = true;
  GraphSizeMetric _sizeMetric = GraphSizeMetric.inDegree;
  double _nodeScale = 1.0;

  // 2-Node shortest path tracer state.
  GraphPathResult? _highlightedPath;
  String? _pathTargetId;

  // Multi-node common channels comparison state.
  final Set<String> _comparedChannelIds = <String>{};
  GraphIntersectionResult? _highlightedIntersection;

  int? _lastLayoutMs;
  bool _fitOnNextLayout = false;
  String? _focusNodeIdOnNextLayout;

  // Memoized filtered graph so tapping/panning never triggers unnecessary re-layouts.
  GraphData? _cachedFilteredGraph;
  int _cachedGraphVersion = -1;
  int _cachedMinReposts = -1;
  String? _cachedFocusNodeId;
  int _cachedFocusHops = -1;
  GraphFilterDirection _cachedFilterDirection = GraphFilterDirection.both;
  int? _cachedMaxNodes;

  // Memoized display graph with metric-normalized node radii.
  GraphData? _cachedDisplayGraph;
  GraphData? _cachedDisplaySource;
  GraphAnalyticsResult? _cachedDisplayAnalytics;
  bool _cachedDisplaySizeBySubscribers = true;
  GraphSizeMetric _cachedDisplaySizeMetric = GraphSizeMetric.inDegree;
  double _cachedDisplayNodeScale = 1.0;

  bool get _hasActiveFilter =>
      _minReposts > 1 || _focusHops > 0 || _maxNodes != null;

  @override
  void initState() {
    super.initState();
    _loadPersistedMapSettings();
  }

  void _loadPersistedMapSettings() {
    if (!M3xStorage.instance.isInitialized) return;
    final M3xStorage storage = M3xStorage.instance;

    final double scalingRatio =
        (storage.getDouble('map_scaling_ratio') ?? 75.0).clamp(10.0, 500.0);
    final double gravity =
        (storage.getDouble('map_gravity') ?? 1.0).clamp(0.1, 5.0);
    final bool linLogMode = storage.getBool('map_linlog') ?? false;
    final bool dissuadeHubs = storage.getBool('map_dissuade_hubs') ?? false;
    final bool strongGravityMode =
        storage.getBool('map_strong_gravity') ?? false;

    _layoutConfig = GraphLayoutConfig(
      scalingRatio: scalingRatio,
      gravity: gravity,
      linLogMode: linLogMode,
      dissuadeHubs: dissuadeHubs,
      strongGravityMode: strongGravityMode,
    );

    _colorByCommunity = storage.getBool('map_color_by_community') ?? true;
    _sizeBySubscribers = storage.getBool('map_size_by_subscribers') ?? true;
    _nodeScale = (storage.getDouble('map_node_scale') ?? 1.0).clamp(0.5, 3.0);

    final int savedMetricIdx =
        storage.getInt('map_size_metric') ?? GraphSizeMetric.inDegree.index;
    _sizeMetric = (savedMetricIdx >= 0 &&
            savedMetricIdx < GraphSizeMetric.values.length)
        ? GraphSizeMetric.values[savedMetricIdx]
        : GraphSizeMetric.inDegree;

    final int savedMinReposts = storage.getInt('map_min_reposts') ?? 1;
    _minReposts =
        _minRepostPresets.contains(savedMinReposts) ? savedMinReposts : 1;

    final int savedMaxNodes = storage.getInt('map_max_nodes') ?? -1;
    _maxNodes = (savedMaxNodes > 0 && _maxNodePresets.contains(savedMaxNodes))
        ? savedMaxNodes
        : null;
  }

  void _persistMapSettings() {
    if (!M3xStorage.instance.isInitialized) return;
    final M3xStorage storage = M3xStorage.instance;
    unawaited(storage.setDouble('map_scaling_ratio', _layoutConfig.scalingRatio));
    unawaited(storage.setDouble('map_gravity', _layoutConfig.gravity));
    unawaited(storage.setBool('map_linlog', _layoutConfig.linLogMode));
    unawaited(storage.setBool('map_dissuade_hubs', _layoutConfig.dissuadeHubs));
    unawaited(
      storage.setBool('map_strong_gravity', _layoutConfig.strongGravityMode),
    );
    unawaited(storage.setBool('map_color_by_community', _colorByCommunity));
    unawaited(storage.setBool('map_size_by_subscribers', _sizeBySubscribers));
    unawaited(storage.setDouble('map_node_scale', _nodeScale));
    unawaited(storage.setInt('map_size_metric', _sizeMetric.index));
    unawaited(storage.setInt('map_min_reposts', _minReposts));
    unawaited(storage.setInt('map_max_nodes', _maxNodes ?? -1));
  }

  @override
  void dispose() {
    _analyticsGeneration++;
    _graphController.dispose();
    super.dispose();
  }

  void _scheduleAnalytics(GraphData graph) {
    final int gen = ++_analyticsGeneration;
    if (graph.nodes.isEmpty) {
      _analytics = GraphAnalyticsResult.empty;
      _communityColors = null;
      return;
    }
    computeGraphAnalytics(graph).then((GraphAnalyticsResult result) {
      if (!mounted || gen != _analyticsGeneration) return;
      final Map<String, Color> colors = <String, Color>{
        for (final GraphNode node in graph.nodes)
          node.id: result.colorForNode(node.id),
      };
      setState(() {
        _analytics = result;
        _communityColors = colors;
      });
    });
  }

  GraphData _getFilteredGraph(tgProvider provider) {
    final String? effectiveFocusId =
        (_focusHops > 0 && _selectedChannelId != null)
            ? _selectedChannelId
            : null;
    final int effectiveHops = effectiveFocusId != null ? _focusHops : 0;

    if (_cachedFilteredGraph != null &&
        _cachedGraphVersion == provider.graphVersion &&
        _cachedMinReposts == _minReposts &&
        _cachedFocusNodeId == effectiveFocusId &&
        _cachedFocusHops == effectiveHops &&
        _cachedFilterDirection == _filterDirection &&
        _cachedMaxNodes == _maxNodes) {
      return _cachedFilteredGraph!;
    }

    final GraphData raw = provider.graphModel;
    final bool needsFilter = _minReposts > 1 ||
        effectiveFocusId != null ||
        (_maxNodes != null && raw.nodes.length > _maxNodes!);

    final GraphData next;
    if (!needsFilter) {
      next = raw;
    } else {
      next = raw.filter(
        minEdgeWeight: _minReposts.toDouble(),
        focusNodeId: effectiveFocusId,
        maxHops: effectiveHops > 0 ? effectiveHops : 1,
        direction: _filterDirection,
        maxNodes: _maxNodes,
        pruneIsolated: true,
      );
    }

    _cachedFilteredGraph = next;
    _cachedGraphVersion = provider.graphVersion;
    _cachedMinReposts = _minReposts;
    _cachedFocusNodeId = effectiveFocusId;
    _cachedFocusHops = effectiveHops;
    _cachedFilterDirection = _filterDirection;
    _cachedMaxNodes = _maxNodes;

    // Recompute Louvain communities, PageRank, and directional degrees in isolate.
    _scheduleAnalytics(next);

    // Keep active shortest-path highlight consistent with the filtered topology.
    if (_highlightedPath != null) {
      if (_selectedChannelId != null && _pathTargetId != null) {
        final GraphPathResult updated = findShortestPath(
          next,
          _selectedChannelId!,
          _pathTargetId!,
        );
        if (updated.isFound) {
          _highlightedPath = updated;
        } else {
          _highlightedPath = null;
          _pathTargetId = null;
        }
      } else {
        _highlightedPath = null;
        _pathTargetId = null;
      }
    }

    // Keep active multi-node common channels intersection consistent with the filtered topology.
    _recomputeIntersection(next);

    return next;
  }

  void _recomputeIntersection(GraphData graph) {
    if (_comparedChannelIds.length >= 2) {
      _highlightedIntersection = findCommonNeighbors(
        graph,
        _comparedChannelIds,
      );
    } else {
      _highlightedIntersection = null;
    }
  }

  GraphData _getDisplayGraph(tgProvider provider, GraphData filteredGraph) {
    if (_cachedDisplayGraph != null &&
        identical(_cachedDisplaySource, filteredGraph) &&
        identical(_cachedDisplayAnalytics, _analytics) &&
        _cachedDisplaySizeBySubscribers == _sizeBySubscribers &&
        _cachedDisplaySizeMetric == _sizeMetric &&
        _cachedDisplayNodeScale == _nodeScale) {
      return _cachedDisplayGraph!;
    }

    final List<GraphNode> sizedNodes = filteredGraph.nodes.map((GraphNode node) {
      final double factor;
      if (_sizeBySubscribers) {
        final dynamic channelData =
            provider.addedIndexes[node.id] ?? provider.knownChannels[node.id];
        final dynamic rawSubs = channelData is Map ? channelData['subs'] : null;
        final int parsedSubs = rawSubs is int
            ? rawSubs
            : (rawSubs is num
                ? rawSubs.round()
                : (int.tryParse(rawSubs?.toString() ?? '') ?? 0));
        final int subs = parsedSubs < 0 ? 0 : parsedSubs;
        factor = subs > 0
            ? (math.log(1.0 + subs) / math.log(1.0 + 2000000.0)).clamp(0.0, 1.0)
            : 0.0;
      } else {
        factor = _analytics.normalizedMetric(node.id, _sizeMetric);
      }
      final double radius =
          ((node.isHub ? 44.0 : 22.0) + factor * (node.isHub ? 66.0 : 56.0)) *
              _nodeScale;
      return GraphNode(
        id: node.id,
        label: node.label,
        subtitle: node.subtitle,
        radius: radius,
        weight: node.weight,
        isHub: node.isHub,
        color: node.color,
        imagePath: node.imagePath,
        metadata: node.metadata,
      );
    }).toList(growable: false);

    final GraphData display = GraphData(
      nodes: sizedNodes,
      edges: filteredGraph.edges,
    );

    _cachedDisplayGraph = display;
    _cachedDisplaySource = filteredGraph;
    _cachedDisplayAnalytics = _analytics;
    _cachedDisplaySizeBySubscribers = _sizeBySubscribers;
    _cachedDisplaySizeMetric = _sizeMetric;
    _cachedDisplayNodeScale = _nodeScale;
    return display;
  }

  void _toggleFullscreen() {
    HapticFeedback.mediumImpact();
    setState(() {
      _viewportMode = _viewportMode == _ViewportMode.fullscreen
          ? _ViewportMode.framedHud
          : _ViewportMode.fullscreen;
    });
  }

  void _toggleInspector() {
    HapticFeedback.lightImpact();
    setState(() {
      _viewportMode = _viewportMode == _ViewportMode.splitInspector
          ? _ViewportMode.framedHud
          : _ViewportMode.splitInspector;
    });
  }

  void _closeInspector() {
    if (_viewportMode != _ViewportMode.splitInspector) return;
    HapticFeedback.lightImpact();
    setState(() {
      _viewportMode = _ViewportMode.framedHud;
    });
  }

  void _fitGraphBounds() {
    HapticFeedback.lightImpact();
    _graphController.fitToBounds();
  }

  void _setMinReposts(int value) {
    if (_minReposts == value) return;
    HapticFeedback.selectionClick();
    setState(() {
      _minReposts = value;
      _fitOnNextLayout = true;
    });
    _persistMapSettings();
  }

  void _setFocusHops(int hops) {
    final int nextHops = _selectedChannelId != null ? hops : 0;
    if (_focusHops == nextHops) return;
    HapticFeedback.selectionClick();
    setState(() {
      _focusHops = nextHops;
      _fitOnNextLayout = true;
    });
  }

  void _setFilterDirection(GraphFilterDirection direction) {
    if (_filterDirection == direction) return;
    HapticFeedback.selectionClick();
    setState(() {
      _filterDirection = direction;
      if (_focusHops > 0) {
        _fitOnNextLayout = true;
      }
    });
  }

  void _setMaxNodes(int? maxNodes) {
    if (_maxNodes == maxNodes) return;
    HapticFeedback.selectionClick();
    setState(() {
      _maxNodes = maxNodes;
      _fitOnNextLayout = true;
    });
    _persistMapSettings();
  }

  void _setSizeBySubscribers() {
    if (_sizeBySubscribers) return;
    HapticFeedback.selectionClick();
    setState(() {
      _sizeBySubscribers = true;
    });
    _persistMapSettings();
  }

  void _setSizeMetric(GraphSizeMetric metric) {
    if (!_sizeBySubscribers && _sizeMetric == metric) return;
    HapticFeedback.selectionClick();
    setState(() {
      _sizeBySubscribers = false;
      _sizeMetric = metric;
    });
    _persistMapSettings();
  }

  void _setColorByCommunity(bool value) {
    if (_colorByCommunity == value) return;
    HapticFeedback.selectionClick();
    setState(() {
      _colorByCommunity = value;
    });
    _persistMapSettings();
  }

  void _setNodeScale(double value) {
    final double clamped = value.clamp(0.5, 3.0);
    if ((_nodeScale - clamped).abs() < 0.001) return;
    setState(() {
      _nodeScale = clamped;
    });
    _persistMapSettings();
  }

  void _updateLayoutConfig(GraphLayoutConfig next) {
    if (_layoutConfig == next) return;
    setState(() {
      _layoutConfig = next;
    });
    _persistMapSettings();
  }

  void _resetLayoutConfig() {
    const GraphLayoutConfig defaults = GraphLayoutConfig();
    if (_layoutConfig == defaults) return;
    HapticFeedback.lightImpact();
    setState(() {
      _layoutConfig = defaults;
    });
    _persistMapSettings();
  }

  void _resetFilters() {
    HapticFeedback.lightImpact();
    setState(() {
      _minReposts = 1;
      _focusHops = 0;
      _filterDirection = GraphFilterDirection.both;
      _maxNodes = null;
      _fitOnNextLayout = true;
    });
    _persistMapSettings();
  }

  void _clearPath() {
    if (_highlightedPath == null && _pathTargetId == null) return;
    HapticFeedback.selectionClick();
    setState(() {
      _highlightedPath = null;
      _pathTargetId = null;
    });
  }

  void _clearComparison() {
    if (_comparedChannelIds.isEmpty && _highlightedIntersection == null) return;
    HapticFeedback.selectionClick();
    setState(() {
      _comparedChannelIds.clear();
      _highlightedIntersection = null;
    });
  }

  void _removeComparedChannel(GraphData filteredGraph, String channelId) {
    if (!_comparedChannelIds.contains(channelId)) return;
    HapticFeedback.selectionClick();
    setState(() {
      _comparedChannelIds.remove(channelId);
      _recomputeIntersection(filteredGraph);
    });
  }

  void _traceShortestPath(
    BuildContext context,
    tgProvider provider,
    GraphData filteredGraph,
    String targetId,
  ) {
    final String? sourceId = _selectedChannelId;
    if (sourceId == null) return;
    final GraphPathResult result = findShortestPath(
      filteredGraph,
      sourceId,
      targetId,
    );
    if (result.isFound) {
      HapticFeedback.mediumImpact();
      setState(() {
        _highlightedPath = result;
        _pathTargetId = targetId;
        _comparedChannelIds.clear();
        _highlightedIntersection = null;
      });
    } else {
      HapticFeedback.lightImpact();
      setState(() {
        _highlightedPath = null;
        _pathTargetId = null;
      });
      final Map<dynamic, dynamic> targetChannel =
          _resolveChannel(provider, targetId);
      final String targetTitle =
          targetChannel['title']?.toString().trim().isNotEmpty == true
              ? targetChannel['title'].toString()
              : targetId;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text(
              'No repost path found to "$targetTitle" in the current view',
            ),
          ),
        );
    }
  }

  void _selectChannel(
    tgProvider provider,
    String nodeId,
    Map<dynamic, dynamic> fallback, {
    bool focusCamera = false,
    double targetScale = 1.35,
    bool preservePath = false,
  }) {
    HapticFeedback.selectionClick();
    if (provider.addedIndexes.containsKey(nodeId) &&
        provider.addedIndexes[nodeId] is Map) {
      provider.displayChannel = provider.addedIndexes[nodeId] as Map;
    } else if (provider.knownChannels.containsKey(nodeId) &&
        provider.knownChannels[nodeId] is Map) {
      provider.displayChannel = provider.knownChannels[nodeId] as Map;
    } else {
      provider.displayChannel = fallback;
    }
    setState(() {
      final bool changedSelection = _selectedChannelId != nodeId;
      _selectedChannelId = nodeId;
      _viewportMode = _ViewportMode.splitInspector;
      if (changedSelection && !preservePath) {
        _highlightedPath = null;
        _pathTargetId = null;
      }
      if (_focusHops > 0) {
        _fitOnNextLayout = true;
      }
    });
    if (focusCamera && _focusHops == 0) {
      _graphController.focusOnNode(
        nodeId,
        targetScale: targetScale,
        animate: true,
      );
    }
  }

  void _clearSelection(tgProvider provider) {
    if (_selectedChannelId == null && provider.displayChannel.isEmpty) return;
    HapticFeedback.selectionClick();
    provider.displayChannel = <dynamic, dynamic>{};
    setState(() {
      final bool wasFocused = _focusHops > 0;
      _selectedChannelId = null;
      _focusHops = 0;
      _highlightedPath = null;
      _pathTargetId = null;
      if (wasFocused) {
        _fitOnNextLayout = true;
      }
    });
  }

  Future<void> _openChannelSearchSheet(
    BuildContext context,
    tgProvider provider,
    GraphData filteredGraph,
  ) {
    return _openChannelPickerSheet(
      context: context,
      provider: provider,
      title: 'Search Channels',
      hintText: 'Title, @username, or channel ID…',
      onSelected: (GraphNode node) {
        final bool inFiltered =
            filteredGraph.nodes.any((GraphNode n) => n.id == node.id);
        final Map<dynamic, dynamic> resolved = _resolveChannel(provider, node.id);
        if (!inFiltered && _focusHops == 0) {
          setState(() {
            _minReposts = 1;
            _maxNodes = null;
            _focusNodeIdOnNextLayout = node.id;
          });
          _selectChannel(
            provider,
            node.id,
            resolved,
            focusCamera: false,
          );
        } else {
          _selectChannel(
            provider,
            node.id,
            resolved,
            focusCamera: true,
            targetScale: 1.35,
          );
        }
      },
    );
  }

  Future<void> _openPathTargetSheet(
    BuildContext context,
    tgProvider provider,
    GraphData filteredGraph,
  ) {
    final String? sourceId = _selectedChannelId;
    if (sourceId == null) return Future<void>.value();
    final Map<dynamic, dynamic> sourceChannel =
        _resolveChannel(provider, sourceId);
    final String sourceTitle =
        sourceChannel['title']?.toString().trim().isNotEmpty == true
            ? sourceChannel['title'].toString()
            : sourceId;

    return _openChannelPickerSheet(
      context: context,
      provider: provider,
      title: 'Trace Path from "$sourceTitle"',
      hintText: 'Pick destination channel…',
      excludeNodeId: sourceId,
      nodesOverride: filteredGraph.nodes,
      onSelected: (GraphNode targetNode) {
        _traceShortestPath(context, provider, filteredGraph, targetNode.id);
      },
    );
  }

  Future<void> _openCompareChannelSheet(
    BuildContext context,
    tgProvider provider,
    GraphData filteredGraph, {
    String? seedChannelId,
  }) {
    if (seedChannelId != null && !_comparedChannelIds.contains(seedChannelId)) {
      setState(() {
        _comparedChannelIds.add(seedChannelId);
        _highlightedPath = null;
        _pathTargetId = null;
        _recomputeIntersection(filteredGraph);
      });
    }

    final Set<String> excluded = Set<String>.of(_comparedChannelIds);

    String sheetTitle = 'Add Channel to Compare';
    if (seedChannelId != null && _comparedChannelIds.length <= 1) {
      final Map<dynamic, dynamic> seedChannel =
          _resolveChannel(provider, seedChannelId);
      final String seedTitle =
          seedChannel['title']?.toString().trim().isNotEmpty == true
              ? seedChannel['title'].toString()
              : seedChannelId;
      sheetTitle = 'Compare "$seedTitle" with…';
    }

    return _openChannelPickerSheet(
      context: context,
      provider: provider,
      title: sheetTitle,
      hintText: 'Pick channel to find common connections…',
      excludeNodeIds: excluded,
      nodesOverride: filteredGraph.nodes,
      onSelected: (GraphNode targetNode) {
        HapticFeedback.mediumImpact();
        setState(() {
          if (seedChannelId != null) {
            _comparedChannelIds.add(seedChannelId);
          }
          _comparedChannelIds.add(targetNode.id);
          _highlightedPath = null;
          _pathTargetId = null;
          _recomputeIntersection(filteredGraph);
        });
        if (_comparedChannelIds.length >= 2) {
          _graphController.fitToBounds();
        } else {
          _graphController.focusOnNode(
            targetNode.id,
            targetScale: 1.35,
            animate: true,
          );
        }
      },
    );
  }

  Future<void> _openChannelPickerSheet({
    required BuildContext context,
    required tgProvider provider,
    required String title,
    required String hintText,
    required ValueChanged<GraphNode> onSelected,
    String? excludeNodeId,
    Set<String>? excludeNodeIds,
    List<GraphNode>? nodesOverride,
  }) async {
    final List<GraphNode> sourceNodes = (nodesOverride ?? provider.graphModel.nodes)
        .where(
          (GraphNode n) =>
              n.id != excludeNodeId &&
              (excludeNodeIds == null || !excludeNodeIds.contains(n.id)),
        )
        .toList(growable: false);

    // Pre-sort by hub status then normalized metric / weight descending.
    final List<GraphNode> sortedNodes = List<GraphNode>.of(sourceNodes)
      ..sort((GraphNode a, GraphNode b) {
        if (a.isHub != b.isHub) return a.isHub ? -1 : 1;
        final double ma = _analytics.normalizedMetric(a.id, _sizeMetric);
        final double mb = _analytics.normalizedMetric(b.id, _sizeMetric);
        final int mDiff = mb.compareTo(ma);
        if (mDiff != 0) return mDiff;
        return b.weight.compareTo(a.weight);
      });

    final TextEditingController searchController = TextEditingController();
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (BuildContext sheetContext) {
          final ColorScheme scheme = Theme.of(sheetContext).colorScheme;
          final TextTheme textTheme = Theme.of(sheetContext).textTheme;
          return StatefulBuilder(
            builder: (BuildContext innerContext, StateSetter setSheetState) {
              final String query = searchController.text.trim().toLowerCase();
              final List<GraphNode> matches = query.isEmpty
                  ? sortedNodes
                  : sortedNodes.where((GraphNode node) {
                      if (node.id.toLowerCase().contains(query)) return true;
                      if (node.label.toLowerCase().contains(query)) return true;
                      if (node.subtitle != null &&
                          node.subtitle!.toLowerCase().contains(query)) {
                        return true;
                      }
                      final Map<dynamic, dynamic> info =
                          _resolveChannel(provider, node.id);
                      final String chTitle =
                          (info['title']?.toString() ?? '').toLowerCase();
                      final String chUser =
                          (info['username']?.toString() ?? '').toLowerCase();
                      return chTitle.contains(query) ||
                          chUser.contains(query) ||
                          '@$chUser'.contains(query);
                    }).toList(growable: false);

              return DraggableScrollableSheet(
                expand: false,
                initialChildSize: 0.72,
                minChildSize: 0.45,
                maxChildSize: 0.92,
                builder: (BuildContext ctx, ScrollController scrollController) {
                  return Column(
                    children: <Widget>[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                        child: Row(
                          children: <Widget>[
                            Expanded(
                              child: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.secondaryContainer,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                '${matches.length}',
                                style: textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: scheme.onSecondaryContainer,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        child: TextField(
                          controller: searchController,
                          autofocus: true,
                          textInputAction: TextInputAction.search,
                          onChanged: (_) => setSheetState(() {}),
                          decoration: InputDecoration(
                            hintText: hintText,
                            prefixIcon: const Icon(Icons.search_rounded),
                            suffixIcon: query.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.close_rounded),
                                    onPressed: () {
                                      searchController.clear();
                                      setSheetState(() {});
                                    },
                                  )
                                : null,
                            filled: true,
                            fillColor: scheme.surfaceContainerHighest
                                .withValues(alpha: 0.6),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(28),
                              borderSide: BorderSide.none,
                            ),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 12,
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: matches.isEmpty
                            ? Center(
                                child: Text(
                                  'No matching channels',
                                  style: textTheme.bodyMedium?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              )
                            : ListView.builder(
                                controller: scrollController,
                                itemCount: matches.length,
                                itemBuilder:
                                    (BuildContext listCtx, int index) {
                                  final GraphNode node = matches[index];
                                  final Map<dynamic, dynamic> info =
                                      _resolveChannel(provider, node.id);
                                  final String chTitle =
                                      info['title']?.toString().trim().isNotEmpty ==
                                              true
                                          ? info['title'].toString()
                                          : node.label;
                                  final String rawUser =
                                      info['username']?.toString() ?? '';
                                  final bool hasUser =
                                      rawUser.isNotEmpty && rawUser != 'deleted';
                                  final String subtitle = hasUser
                                      ? '@$rawUser • ID ${node.id}'
                                      : 'ID ${node.id}';
                                  final bool hasComm = _analytics.nodeCommunity
                                      .containsKey(node.id);
                                  final Color dotColor = hasComm
                                      ? _analytics.colorForNode(node.id)
                                      : (node.isHub
                                          ? scheme.primary
                                          : scheme.secondary);
                                  final int inDeg =
                                      (_analytics.inDegree[node.id] ?? 0.0)
                                          .round();

                                  return ListTile(
                                    leading: CircleAvatar(
                                      radius: 18,
                                      backgroundColor:
                                          dotColor.withValues(alpha: 0.18),
                                      child: Icon(
                                        node.isHub
                                            ? Icons.hub_rounded
                                            : Icons.circle,
                                        size: node.isHub ? 18 : 12,
                                        color: dotColor,
                                      ),
                                    ),
                                    title: Text(
                                      chTitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: textTheme.bodyLarge?.copyWith(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    subtitle: Text(
                                      subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: textTheme.bodySmall?.copyWith(
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                    trailing: inDeg > 0
                                        ? Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 3,
                                            ),
                                            decoration: BoxDecoration(
                                              color:
                                                  scheme.surfaceContainerHigh,
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                            ),
                                            child: Text(
                                              'In: $inDeg',
                                              style: textTheme.labelSmall
                                                  ?.copyWith(
                                                color: scheme.onSurfaceVariant,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          )
                                        : null,
                                    onTap: () {
                                      Navigator.of(sheetContext).pop();
                                      onSelected(node);
                                    },
                                  );
                                },
                              ),
                      ),
                    ],
                  );
                },
              );
            },
          );
        },
      );
    } finally {
      searchController.dispose();
    }
  }

  Map<String, dynamic> _asStringKeyMap(Map<dynamic, dynamic> raw) {
    return raw.map((key, value) => MapEntry(key.toString(), value));
  }

  void _openChannelIndex(
    BuildContext context,
    tgProvider provider,
    Map<dynamic, dynamic> channel,
  ) {
    final String channelId = channel['id']?.toString() ?? '';
    if (channelId.isEmpty) return;

    if (provider.addedIndexes.containsKey(channelId) &&
        provider.addedIndexes[channelId] is Map) {
      provider.currentChannel = provider.addedIndexes[channelId] as Map;
    } else {
      final Map<String, dynamic> channelMap = _asStringKeyMap(channel);
      provider.enqueueChannelFromMap(channelMap);
      if (provider.addedIndexes.containsKey(channelId) &&
          provider.addedIndexes[channelId] is Map) {
        provider.currentChannel = provider.addedIndexes[channelId] as Map;
      } else {
        provider.currentChannel = channelMap;
      }
    }

    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (BuildContext context) => IndexPage(),
      ),
    );
  }

  void _enqueueChannel(
    BuildContext context,
    tgProvider provider,
    Map<dynamic, dynamic> channel,
  ) {
    final String channelId = channel['id']?.toString() ?? '';
    if (channelId.isEmpty) return;

    provider.enqueueChannelFromMap(_asStringKeyMap(channel));
    final String title = channel['title']?.toString().trim().isNotEmpty == true
        ? channel['title'].toString()
        : channelId;

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('Enqueued "$title" for indexing'),
        ),
      );
    setState(() {});
  }

  List<({String id, int reposts})> _connectedChannels(
    tgProvider provider,
    String channelId,
  ) {
    final Map<String, int> connected = <String, int>{};
    for (final GraphEdge edge in provider.graphModel.edges) {
      if (edge.sourceId == channelId && edge.targetId != channelId) {
        final int w = edge.weight.round();
        connected[edge.targetId] = (connected[edge.targetId] ?? 0) + w;
      } else if (edge.targetId == channelId && edge.sourceId != channelId) {
        final int w = edge.weight.round();
        connected[edge.sourceId] = (connected[edge.sourceId] ?? 0) + w;
      }
    }
    final List<({String id, int reposts})> entries = connected.entries
        .map((MapEntry<String, int> e) => (id: e.key, reposts: e.value))
        .toList(growable: false)
      ..sort((a, b) => b.reposts.compareTo(a.reposts));
    return entries;
  }

  Map<dynamic, dynamic> _resolveChannel(tgProvider provider, String channelId) {
    if (provider.addedIndexes.containsKey(channelId) &&
        provider.addedIndexes[channelId] is Map) {
      return provider.addedIndexes[channelId] as Map;
    }
    if (provider.knownChannels.containsKey(channelId) &&
        provider.knownChannels[channelId] is Map) {
      return provider.knownChannels[channelId] as Map;
    }
    return <String, dynamic>{
      'id': channelId,
      'title': 'Channel $channelId',
      'picfile': 'NOPIC',
      'username': 'deleted',
    };
  }

  String _formatCount(dynamic raw) {
    if (raw == null) return '—';
    final int? value = raw is int ? raw : int.tryParse(raw.toString());
    if (value == null) return raw.toString();
    if (value >= 1000000) {
      return '${(value / 1000000).toStringAsFixed(1)}M';
    }
    if (value >= 1000) {
      return '${(value / 1000).toStringAsFixed(1)}K';
    }
    return value.toString();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final EdgeInsets mediaPadding = MediaQuery.paddingOf(context);
    final bool canPop = Navigator.of(context).canPop();

    return PopScope(
      canPop: _viewportMode == _ViewportMode.framedHud,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (didPop) return;
        setState(() {
          _viewportMode = _ViewportMode.framedHud;
        });
      },
      child: Scaffold(
        backgroundColor: scheme.surfaceContainerLow,
        body: Consumer<tgProvider>(
          builder: (BuildContext context, tgProvider provider, Widget? child) {
            final GraphData filteredGraph = _getFilteredGraph(provider);

            return LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                final double maxW = constraints.maxWidth;
                final double maxH = constraints.maxHeight;
                final M3xWindowSizeClass sizeClass =
                    M3xWindowSizeClass.fromWidth(maxW);
                final bool isExpandedLayout =
                    sizeClass == M3xWindowSizeClass.expanded || maxW >= 840.0;

                final bool isFullscreen =
                    _viewportMode == _ViewportMode.fullscreen;
                final bool isFramed = _viewportMode == _ViewportMode.framedHud;
                final bool isInspectorOpen =
                    _viewportMode == _ViewportMode.splitInspector;

                final double padLeft =
                    isFullscreen ? 0.0 : mediaPadding.left + _framedMargin;
                final double padTop =
                    isFullscreen ? 0.0 : mediaPadding.top + _framedMargin;
                final double padRight =
                    isFullscreen ? 0.0 : mediaPadding.right + _framedMargin;
                final double padBottom =
                    isFullscreen ? 0.0 : mediaPadding.bottom + _framedMargin;

                final double innerW =
                    (maxW - padLeft - padRight).clamp(0.0, maxW);
                final double innerH =
                    (maxH - padTop - padBottom).clamp(0.0, maxH);

                // Compute canvas geometry across all 3 states without unmounting.
                final double canvasLeft = padLeft;
                final double canvasTop = padTop;
                late final double canvasWidth;
                late final double canvasHeight;

                // Compute inspector geometry.
                late final double inspectorLeft;
                late final double inspectorTop;
                late final double inspectorWidth;
                late final double inspectorHeight;

                if (isFullscreen) {
                  canvasWidth = maxW;
                  canvasHeight = maxH;
                  if (isExpandedLayout) {
                    inspectorWidth = (innerW * 0.33).clamp(280.0, maxW * 0.45);
                    inspectorHeight = maxH;
                    inspectorLeft = maxW + _sectionGap;
                    inspectorTop = 0.0;
                  } else {
                    inspectorWidth = maxW;
                    inspectorHeight = (maxH * 0.60).clamp(0.0, maxH);
                    inspectorLeft = 0.0;
                    inspectorTop = maxH + _sectionGap;
                  }
                } else if (isFramed) {
                  canvasWidth = innerW;
                  canvasHeight =
                      (innerH - _hudHeight - _sectionGap).clamp(0.0, innerH);
                  if (isExpandedLayout) {
                    inspectorWidth =
                        (innerW * 0.33).clamp(280.0, innerW * 0.45);
                    inspectorHeight = innerH;
                    inspectorLeft = maxW + _sectionGap;
                    inspectorTop = padTop;
                  } else {
                    inspectorWidth = innerW;
                    inspectorHeight =
                        ((innerH - _sectionGap) * 0.60).clamp(0.0, innerH);
                    inspectorLeft = padLeft;
                    inspectorTop = maxH + _sectionGap;
                  }
                } else {
                  // State 2: Adaptive Split Inspector
                  if (isExpandedLayout) {
                    final double availableW =
                        (innerW - _sectionGap).clamp(0.0, innerW);
                    inspectorWidth =
                        (availableW * 0.33).clamp(280.0, availableW * 0.45);
                    canvasWidth =
                        (availableW - inspectorWidth).clamp(0.0, availableW);
                    canvasHeight = innerH;
                    inspectorHeight = innerH;
                    inspectorLeft = padLeft + canvasWidth + _sectionGap;
                    inspectorTop = padTop;
                  } else {
                    final double availableH =
                        (innerH - _sectionGap).clamp(0.0, innerH);
                    canvasWidth = innerW;
                    canvasHeight = (availableH * 0.40).clamp(0.0, availableH);
                    inspectorWidth = innerW;
                    inspectorHeight =
                        (availableH - canvasHeight).clamp(0.0, availableH);
                    inspectorLeft = padLeft;
                    inspectorTop = padTop + canvasHeight + _sectionGap;
                  }
                }

                final double hudTop = isFramed
                    ? padTop + innerH - _hudHeight
                    : maxH + _sectionGap;

                return Stack(
                  clipBehavior: Clip.none,
                  children: <Widget>[
                    // Live Graph Canvas (never unmounted across state transitions)
                    AnimatedPositioned(
                      duration: _layoutAnimDuration,
                      curve: _layoutAnimCurve,
                      left: canvasLeft,
                      top: canvasTop,
                      width: canvasWidth,
                      height: canvasHeight,
                      child: TweenAnimationBuilder<double>(
                        duration: _layoutAnimDuration,
                        curve: _layoutAnimCurve,
                        tween: Tween<double>(
                          end: isFullscreen ? 0.0 : _cardRadius,
                        ),
                        builder: (
                          BuildContext context,
                          double radius,
                          Widget? canvasChild,
                        ) {
                          return DecoratedBox(
                            decoration: BoxDecoration(
                              color: scheme.surface,
                              borderRadius: BorderRadius.circular(radius),
                              border: isFullscreen
                                  ? null
                                  : Border.all(
                                      color: scheme.surfaceContainerHighest,
                                      width: 1.5,
                                    ),
                              boxShadow: isFullscreen
                                  ? const <BoxShadow>[]
                                  : <BoxShadow>[
                                      BoxShadow(
                                        color: scheme.shadow
                                            .withValues(alpha: 0.08),
                                        blurRadius: 12,
                                        offset: const Offset(0, 4),
                                      ),
                                    ],
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(radius),
                              clipBehavior: Clip.antiAlias,
                              child: canvasChild,
                            ),
                          );
                        },
                        child: _buildGraphSurface(
                          context: context,
                          provider: provider,
                          filteredGraph: filteredGraph,
                          isFullscreen: isFullscreen,
                          mediaPadding: mediaPadding,
                        ),
                      ),
                    ),

                    // State 1: Non-overlapping Stadium HUD below the framed card
                    AnimatedPositioned(
                      duration: _layoutAnimDuration,
                      curve: _layoutAnimCurve,
                      left: padLeft,
                      top: hudTop,
                      width: innerW,
                      height: isFramed ? _hudHeight : 0.0,
                      child: IgnorePointer(
                        ignoring: !isFramed,
                        child: ExcludeSemantics(
                          excluding: !isFramed,
                          child: ExcludeFocus(
                            excluding: !isFramed,
                            child: AnimatedOpacity(
                              duration: _layoutAnimDuration,
                              curve: _layoutAnimCurve,
                              opacity: isFramed ? 1.0 : 0.0,
                              child: OverflowBox(
                                minHeight: 0.0,
                                maxHeight: _hudHeight,
                                alignment: Alignment.topCenter,
                                child: _buildStadiumHud(
                                  context: context,
                                  provider: provider,
                                  filteredGraph: filteredGraph,
                                  canPop: canPop,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),

                    // State 2: Adaptive Split Inspector Card
                    AnimatedPositioned(
                      duration: _layoutAnimDuration,
                      curve: _layoutAnimCurve,
                      left: inspectorLeft,
                      top: inspectorTop,
                      width: inspectorWidth,
                      height: inspectorHeight,
                      child: IgnorePointer(
                        ignoring: !isInspectorOpen,
                        child: ExcludeSemantics(
                          excluding: !isInspectorOpen,
                          child: ExcludeFocus(
                            excluding: !isInspectorOpen,
                            child: AnimatedOpacity(
                              duration: _layoutAnimDuration,
                              curve: _layoutAnimCurve,
                              opacity: isInspectorOpen ? 1.0 : 0.0,
                              child: _buildInspectorPanel(
                                context: context,
                                provider: provider,
                                filteredGraph: filteredGraph,
                                isCompact: !isExpandedLayout,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }

  Widget _buildGraphSurface({
    required BuildContext context,
    required tgProvider provider,
    required GraphData filteredGraph,
    required bool isFullscreen,
    required EdgeInsets mediaPadding,
  }) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final GraphData rawGraph = provider.graphModel;
    final int rawNodeCount = rawGraph.nodes.length;
    final int filteredNodeCount = filteredGraph.nodes.length;
    final bool isBuilding = !provider.graphConstructed;
    final int doneCount = provider.graphDone.length;
    final int totalCount = provider.graphTotal.length;
    final double? buildProgress =
        totalCount > 0 ? (doneCount / totalCount).clamp(0.0, 1.0) : null;

    final M3xGraphStyle graphStyle = M3xGraphStyle(
      edgeColor: scheme.outlineVariant,
      highlightColor: scheme.primary,
      nodeFillColor: scheme.secondary,
      hubFillColor: scheme.primary,
      labelColor: scheme.onSurface,
      labelBackgroundColor: scheme.surfaceContainerHigh.withValues(alpha: 0.92),
    );

    Widget content;
    if (rawNodeCount == 0) {
      content = Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Expanded(
            child: EmptyStateView(
              icon: isBuilding
                  ? Icons.query_stats_rounded
                  : Icons.hub_outlined,
              title: isBuilding
                  ? provider.dict('constructing_graph')
                  : provider.dict('no_relations_title'),
              description: isBuilding
                  ? '$doneCount / $totalCount'
                  : provider.dict('no_relations_desc'),
              actionLabel: !isBuilding && provider.addedIndexes.isNotEmpty
                  ? 'Rebuild Map'
                  : null,
              actionIcon: Icons.refresh_rounded,
              onAction: !isBuilding && provider.addedIndexes.isNotEmpty
                  ? () => provider.createGraph()
                  : null,
            ),
          ),
          if (isBuilding)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: LinearProgressIndicator(
                  value: buildProgress,
                  minHeight: 6,
                ),
              ),
            ),
        ],
      );
    } else if (filteredNodeCount == 0) {
      content = EmptyStateView(
        icon: Icons.filter_alt_off_rounded,
        title: 'No channels match filters',
        description:
            'Try lowering the minimum reposts threshold, adjusting hop depth, or clearing node limits.',
        actionLabel: 'Reset Filters',
        actionIcon: Icons.restart_alt_rounded,
        onAction: _resetFilters,
      );
    } else {
      final GraphData displayGraph = _getDisplayGraph(provider, filteredGraph);
      final GraphLayoutConfig effectiveLayoutConfig = _layoutConfig.copyWith(
        maxLiveIterations: provider.graphMaxIterations,
        iterations:
            provider.graphMaxIterations == 0 ? 20 : _layoutConfig.iterations,
      );
      content = M3xGraphView(
        data: displayGraph,
        controller: _graphController,
        selectedNodeId: _selectedChannelId,
        followSelectedNode: _viewportMode == _ViewportMode.splitInspector &&
            _selectedChannelId != null &&
            _comparedChannelIds.length < 2 &&
            (_highlightedPath == null || !_highlightedPath!.isFound),
        style: graphStyle,
        layoutConfig: effectiveLayoutConfig,
        nodeColors: _colorByCommunity ? _communityColors : null,
        highlightedPath: _highlightedPath,
        highlightedIntersection: _highlightedIntersection,
        onNodeTap: (GraphNode? node) {
          if (node == null) {
            _clearSelection(provider);
          } else {
            _selectChannel(
              provider,
              node.id,
              _resolveChannel(provider, node.id),
            );
          }
        },
        onLayoutComplete: (GraphLayoutResult result) {
          if (!mounted) return;
          final int ms = result.computeTime.inMilliseconds;
          final bool shouldFit = _fitOnNextLayout;
          final String? pendingFocusId = _focusNodeIdOnNextLayout;
          _fitOnNextLayout = false;
          _focusNodeIdOnNextLayout = null;
          if (_lastLayoutMs != ms) {
            setState(() {
              _lastLayoutMs = ms;
            });
          }
          if (pendingFocusId != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                _graphController.focusOnNode(
                  pendingFocusId,
                  targetScale: 1.35,
                  animate: true,
                );
              }
            });
          } else if (shouldFit) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                _graphController.fitToBounds();
              }
            });
          }
        },
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        content,

        // Thin live progress bar when graph is still constructing with partial nodes
        if (isBuilding && rawNodeCount > 0)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: LinearProgressIndicator(
              value: buildProgress,
              minHeight: 3,
              backgroundColor: scheme.surfaceContainerHighest,
            ),
          ),

        // Subtle floating exit-fullscreen pill in State 0
        Positioned(
          top: mediaPadding.top + 12,
          right: mediaPadding.right + 12,
          child: IgnorePointer(
            ignoring: !isFullscreen,
            child: ExcludeSemantics(
              excluding: !isFullscreen,
              child: AnimatedOpacity(
                duration: _layoutAnimDuration,
                curve: _layoutAnimCurve,
                opacity: isFullscreen ? 1.0 : 0.0,
                child: Material(
                  color: scheme.surfaceContainerHigh.withValues(alpha: 0.92),
                  elevation: 2,
                  shape: StadiumBorder(
                    side: BorderSide(
                      color: scheme.outlineVariant.withValues(alpha: 0.5),
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: _toggleFullscreen,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minHeight: 48.0,
                        minWidth: 48.0,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Icon(
                              Icons.fullscreen_exit_rounded,
                              size: 20,
                              color: scheme.onSurface,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Exit',
                              style: Theme.of(context)
                                  .textTheme
                                  .labelLarge
                                  ?.copyWith(color: scheme.onSurface),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStadiumHud({
    required BuildContext context,
    required tgProvider provider,
    required GraphData filteredGraph,
    required bool canPop,
  }) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;
    final bool hasSelected =
        _selectedChannelId != null || provider.displayChannel.isNotEmpty;
    final bool hasActiveFilter = _hasActiveFilter;
    final bool isBuilding = !provider.graphConstructed;
    final int rawNodeCount = provider.graphModel.nodes.length;
    final int nodeCount = filteredGraph.nodes.length;
    final int edgeCount = filteredGraph.edges.length;
    final bool showQuickThinChip =
        !isBuilding && rawNodeCount > 300 && _minReposts == 1 && _focusHops == 0;

    final String statsLabel;
    if (isBuilding) {
      statsLabel = '${provider.graphDone.length} / ${provider.graphTotal.length}';
    } else {
      final List<String> parts = <String>[
        '$nodeCount nodes • $edgeCount edges',
      ];
      if (_minReposts > 1) {
        parts.add('≥$_minReposts');
      }
      if (_focusHops > 0 && _selectedChannelId != null) {
        final String dirTag = switch (_filterDirection) {
          GraphFilterDirection.both => '',
          GraphFilterDirection.incoming => ' src',
          GraphFilterDirection.outgoing => ' amp',
        };
        parts.add('$_focusHops-hop$dirTag');
      }
      if (_maxNodes != null) {
        final String cap = _maxNodes! >= 1000
            ? '${(_maxNodes! / 1000).toStringAsFixed(_maxNodes! % 1000 == 0 ? 0 : 1)}K'
            : '$_maxNodes';
        parts.add('≤$cap');
      }
      if (_analytics.communityCount > 0) {
        parts.add('${_analytics.communityCount}c');
      }
      if (_lastLayoutMs != null) {
        parts.add('${_lastLayoutMs}ms');
      }
      statsLabel = parts.join(' • ');
    }

    return Material(
      color: scheme.surfaceContainerHigh,
      elevation: 0,
      shape: StadiumBorder(
        side: BorderSide(
          color: scheme.outlineVariant.withValues(alpha: 0.45),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(
          children: <Widget>[
            if (canPop)
              _HudIconButton(
                icon: Icons.arrow_back_rounded,
                tooltip: provider.dict('main_menu_back'),
                onPressed: () => Navigator.of(context).maybePop(),
              ),

            // Graph stats chip
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Material(
                  color: scheme.secondaryContainer,
                  shape: const StadiumBorder(),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: _toggleInspector,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48.0),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            if (isBuilding)
                              SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: scheme.onSecondaryContainer,
                                ),
                              )
                            else
                              Icon(
                                hasActiveFilter
                                    ? Icons.filter_alt_rounded
                                    : Icons.hub_rounded,
                                size: 18,
                                color: scheme.onSecondaryContainer,
                              ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                statsLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.labelLarge?.copyWith(
                                  color: scheme.onSecondaryContainer,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // 1-tap quick thin-out chip when > 300 nodes are loaded unfiltered
            if (showQuickThinChip)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Tooltip(
                  message: 'Filter edges with at least 2 reposts',
                  child: Material(
                    color: scheme.tertiaryContainer,
                    shape: const StadiumBorder(),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => _setMinReposts(2),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 40.0),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Icon(
                                Icons.filter_list_rounded,
                                size: 16,
                                color: scheme.onTertiaryContainer,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                '≥ 2',
                                style: textTheme.labelLarge?.copyWith(
                                  color: scheme.onTertiaryContainer,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),

            // Instant Channel Search (48x48 touch target)
            if (rawNodeCount > 0)
              _HudIconButton(
                icon: Icons.search_rounded,
                tooltip: 'Search Channels',
                onPressed: () {
                  HapticFeedback.lightImpact();
                  _openChannelSearchSheet(context, provider, filteredGraph);
                },
              ),

            // Fit Bounds / Reset Zoom
            _HudIconButton(
              icon: Icons.center_focus_strong_rounded,
              tooltip: 'Fit to Bounds',
              onPressed: _fitGraphBounds,
            ),

            // Toggle Fullscreen
            _HudIconButton(
              icon: Icons.fullscreen_rounded,
              tooltip: 'Fullscreen',
              onPressed: _toggleFullscreen,
            ),

            // Toggle Inspector with active/selected badge
            _HudIconButton(
              icon: Icons.tune_rounded,
              tooltip: 'Inspector & Filters',
              highlighted:
                  hasSelected || hasActiveFilter || _comparedChannelIds.isNotEmpty,
              showBadge:
                  hasSelected || hasActiveFilter || _comparedChannelIds.isNotEmpty,
              onPressed: _toggleInspector,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFilterControls(BuildContext context, tgProvider provider) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;
    final bool hasActiveFilter = _hasActiveFilter;
    final bool canFocus = _selectedChannelId != null;
    final bool isEgoActive = canFocus && _focusHops > 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Category.settings(title: 'Map Filters', context: context),
            ),
            if (hasActiveFilter)
              Padding(
                padding: const EdgeInsets.only(right: 12, top: 8),
                child: TextButton.icon(
                  onPressed: _resetFilters,
                  icon: const Icon(Icons.restart_alt_rounded, size: 16),
                  label: const Text('Reset'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: scheme.outlineVariant.withValues(alpha: 0.4),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                // Min Reposts
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Text(
                      'Min Reposts',
                      style: textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurface,
                      ),
                    ),
                    Text(
                      _minReposts <= 1 ? 'Showing all' : '≥ $_minReposts reposts',
                      style: textTheme.labelMedium?.copyWith(
                        color: _minReposts > 1
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _minRepostPresets.map((int preset) {
                    final bool selected = _minReposts == preset;
                    return ChoiceChip(
                      label: Text(preset == 1 ? 'All (1+)' : '≥ $preset'),
                      selected: selected,
                      onSelected: (_) => _setMinReposts(preset),
                      visualDensity: VisualDensity.compact,
                    );
                  }).toList(growable: false),
                ),

                const SizedBox(height: 12),
                Divider(
                  height: 1,
                  color: scheme.outlineVariant.withValues(alpha: 0.4),
                ),
                const SizedBox(height: 12),

                // Ego-Network Hops (All | 1-Hop | 2-Hop)
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Text(
                      'Ego-Network',
                      style: textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurface,
                      ),
                    ),
                    Text(
                      canFocus
                          ? (_focusHops == 0 ? 'Full graph' : '$_focusHops-Hop')
                          : 'Select a node first',
                      style: textTheme.labelMedium?.copyWith(
                        color: isEgoActive
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <int>[0, 1, 2].map((int hops) {
                    final String label =
                        hops == 0 ? 'All' : '$hops-Hop';
                    return ChoiceChip(
                      label: Text(label),
                      selected: canFocus ? _focusHops == hops : hops == 0,
                      onSelected: canFocus ? (_) => _setFocusHops(hops) : null,
                      visualDensity: VisualDensity.compact,
                    );
                  }).toList(growable: false),
                ),

                // Direction (Both | Sources | Amplifiers)
                if (isEgoActive) ...<Widget>[
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Text(
                        'Direction',
                        style: textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      Text(
                        switch (_filterDirection) {
                          GraphFilterDirection.both => 'Upstream & downstream',
                          GraphFilterDirection.incoming => 'Upstream sources',
                          GraphFilterDirection.outgoing =>
                            'Downstream amplifiers',
                        },
                        style: textTheme.labelSmall?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <(GraphFilterDirection, String)>[
                      (GraphFilterDirection.both, 'Both'),
                      (GraphFilterDirection.incoming, 'Sources'),
                      (GraphFilterDirection.outgoing, 'Amplifiers'),
                    ].map(((GraphFilterDirection, String) entry) {
                      final (GraphFilterDirection dir, String label) = entry;
                      return ChoiceChip(
                        label: Text(label),
                        selected: _filterDirection == dir,
                        onSelected: (_) => _setFilterDirection(dir),
                        visualDensity: VisualDensity.compact,
                      );
                    }).toList(growable: false),
                  ),
                ],

                const SizedBox(height: 12),
                Divider(
                  height: 1,
                  color: scheme.outlineVariant.withValues(alpha: 0.4),
                ),
                const SizedBox(height: 12),

                // Max Nodes Scale Cap (All | 500 | 1.5K | 3K)
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Text(
                      'Max Nodes',
                      style: textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurface,
                      ),
                    ),
                    Text(
                      _maxNodes == null
                          ? 'Uncapped'
                          : 'Top ${_formatCount(_maxNodes)} nodes',
                      style: textTheme.labelMedium?.copyWith(
                        color: _maxNodes != null
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _maxNodePresets.map((int? cap) {
                    final String label = switch (cap) {
                      null => 'All',
                      500 => '500',
                      1500 => '1.5K',
                      3000 => '3K',
                      _ => '$cap',
                    };
                    return ChoiceChip(
                      label: Text(label),
                      selected: _maxNodes == cap,
                      onSelected: (_) => _setMaxNodes(cap),
                      visualDensity: VisualDensity.compact,
                    );
                  }).toList(growable: false),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDisplayAndForcesControls(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;
    const GraphLayoutConfig defaultConfig = GraphLayoutConfig();
    final bool hasCustomForces = _layoutConfig != defaultConfig;
    final int communityCount = _analytics.communityCount;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // Display section (Community Coloring + Metric Sizing)
        Row(
          children: <Widget>[
            Expanded(
              child: Category.settings(title: 'Display', context: context),
            ),
            if (communityCount > 0)
              Padding(
                padding: const EdgeInsets.only(right: 16, top: 8),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: scheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '$communityCount ${communityCount == 1 ? 'community' : 'communities'}',
                    style: textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: scheme.onSecondaryContainer,
                    ),
                  ),
                ),
              ),
          ],
        ),
        CardGroup(
          children: <Widget>[
            CardContents.turn(
              title: 'Color by Community',
              subtitle: communityCount > 0
                  ? 'Louvain clustering ($communityCount communities)'
                  : 'Tint nodes by detected repost communities',
              value: _colorByCommunity,
              action: () => _setColorByCommunity(!_colorByCommunity),
              switcher: _setColorByCommunity,
            ),
          ],
        ),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: scheme.outlineVariant.withValues(alpha: 0.4),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Text(
                      'Size By',
                      style: textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurface,
                      ),
                    ),
                    Text(
                      _sizeBySubscribers
                          ? 'Subscribers'
                          : switch (_sizeMetric) {
                              GraphSizeMetric.degree => 'Total Degree',
                              GraphSizeMetric.inDegree => 'Authorities (In)',
                              GraphSizeMetric.outDegree => 'Aggregators (Out)',
                              GraphSizeMetric.pageRank => 'PageRank',
                            },
                      style: textTheme.labelMedium?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    ChoiceChip(
                      label: const Text('Subscribers'),
                      selected: _sizeBySubscribers,
                      onSelected: (_) => _setSizeBySubscribers(),
                      visualDensity: VisualDensity.compact,
                    ),
                    ...<(GraphSizeMetric, String)>[
                      (GraphSizeMetric.degree, 'Degree'),
                      (GraphSizeMetric.inDegree, 'Authorities'),
                      (GraphSizeMetric.outDegree, 'Aggregators'),
                      (GraphSizeMetric.pageRank, 'PageRank'),
                    ].map(((GraphSizeMetric, String) entry) {
                      final (GraphSizeMetric metric, String label) = entry;
                      return ChoiceChip(
                        label: Text(label),
                        selected: !_sizeBySubscribers && _sizeMetric == metric,
                        onSelected: (_) => _setSizeMetric(metric),
                        visualDensity: VisualDensity.compact,
                      );
                    }),
                  ],
                ),
                const SizedBox(height: 12),
                Divider(
                  height: 1,
                  color: scheme.outlineVariant.withValues(alpha: 0.4),
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Text(
                      'Icon Scale',
                      style: textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurface,
                      ),
                    ),
                    Text(
                      '${_nodeScale.toStringAsFixed(1)}×',
                      style: textTheme.labelMedium?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                Slider(
                  value: _nodeScale.clamp(0.5, 3.0),
                  min: 0.5,
                  max: 3.0,
                  divisions: 25,
                  label: '${_nodeScale.toStringAsFixed(1)}×',
                  onChanged: _setNodeScale,
                ),
              ],
            ),
          ),
        ),

        // Forces (ForceAtlas2) live physics controls
        Row(
          children: <Widget>[
            Expanded(
              child: Category.settings(
                title: 'Forces (ForceAtlas2)',
                context: context,
              ),
            ),
            if (hasCustomForces)
              Padding(
                padding: const EdgeInsets.only(right: 12, top: 8),
                child: TextButton.icon(
                  onPressed: _resetLayoutConfig,
                  icon: const Icon(Icons.restart_alt_rounded, size: 16),
                  label: const Text('Reset'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ),
          ],
        ),
        CardGroup(
          children: <Widget>[
            CardContents.turn(
              title: 'LinLog Clusters',
              subtitle: 'Logarithmic attraction for tighter communities',
              value: _layoutConfig.linLogMode,
              action: () => _updateLayoutConfig(
                _layoutConfig.copyWith(linLogMode: !_layoutConfig.linLogMode),
              ),
              switcher: (bool v) => _updateLayoutConfig(
                _layoutConfig.copyWith(linLogMode: v),
              ),
            ),
            CardContents.turn(
              title: 'Dissuade Hubs',
              subtitle: 'Push high-degree hubs apart to prevent hairballs',
              value: _layoutConfig.dissuadeHubs,
              action: () => _updateLayoutConfig(
                _layoutConfig.copyWith(
                  dissuadeHubs: !_layoutConfig.dissuadeHubs,
                ),
              ),
              switcher: (bool v) => _updateLayoutConfig(
                _layoutConfig.copyWith(dissuadeHubs: v),
              ),
            ),
            CardContents.turn(
              title: 'Strong Gravity',
              subtitle: 'Distance-proportional pull toward center',
              value: _layoutConfig.strongGravityMode,
              action: () => _updateLayoutConfig(
                _layoutConfig.copyWith(
                  strongGravityMode: !_layoutConfig.strongGravityMode,
                ),
              ),
              switcher: (bool v) => _updateLayoutConfig(
                _layoutConfig.copyWith(strongGravityMode: v),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: scheme.outlineVariant.withValues(alpha: 0.4),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Text(
                      'Scaling Ratio',
                      style: textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurface,
                      ),
                    ),
                    Text(
                      _layoutConfig.scalingRatio.toStringAsFixed(0),
                      style: textTheme.labelMedium?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                Slider(
                  value: _layoutConfig.scalingRatio.clamp(10.0, 500.0),
                  min: 10.0,
                  max: 500.0,
                  divisions: 98,
                  label: _layoutConfig.scalingRatio.toStringAsFixed(0),
                  onChanged: (double value) => _updateLayoutConfig(
                    _layoutConfig.copyWith(scalingRatio: value),
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Text(
                      'Gravity',
                      style: textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurface,
                      ),
                    ),
                    Text(
                      _layoutConfig.gravity.toStringAsFixed(1),
                      style: textTheme.labelMedium?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                Slider(
                  value: _layoutConfig.gravity.clamp(0.1, 5.0),
                  min: 0.1,
                  max: 5.0,
                  divisions: 49,
                  label: _layoutConfig.gravity.toStringAsFixed(1),
                  onChanged: (double value) => _updateLayoutConfig(
                    _layoutConfig.copyWith(gravity: value),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildShortestPathCard(
    BuildContext context,
    tgProvider provider,
  ) {
    final GraphPathResult? path = _highlightedPath;
    if (path == null || !path.isFound) return const SizedBox.shrink();

    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;
    final int hops = path.nodeIds.length - 1;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: scheme.tertiaryContainer.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: scheme.tertiary.withValues(alpha: 0.45),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  Icons.route_rounded,
                  size: 18,
                  color: scheme.tertiary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Shortest Path • $hops ${hops == 1 ? 'hop' : 'hops'}',
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: scheme.onSurface,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: _clearPath,
                  icon: const Icon(Icons.close_rounded, size: 16),
                  label: const Text('Clear Path'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 4,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                for (int i = 0; i < path.nodeIds.length; i++) ...<Widget>[
                  if (i > 0)
                    Icon(
                      Icons.arrow_forward_rounded,
                      size: 14,
                      color: scheme.onSurfaceVariant,
                    ),
                  Builder(
                    builder: (BuildContext ctx) {
                      final String hopId = path.nodeIds[i];
                      final Map<dynamic, dynamic> hopInfo =
                          _resolveChannel(provider, hopId);
                      final String hopTitle =
                          hopInfo['title']?.toString().trim().isNotEmpty == true
                              ? hopInfo['title'].toString()
                              : hopId;
                      final bool isCurrent = hopId == _selectedChannelId;
                      return ActionChip(
                        visualDensity: VisualDensity.compact,
                        avatar: CircleAvatar(
                          radius: 6,
                          backgroundColor: _analytics.nodeCommunity
                                  .containsKey(hopId)
                              ? _analytics.colorForNode(hopId)
                              : scheme.primary,
                        ),
                        label: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 140),
                          child: Text(
                            hopTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.labelMedium?.copyWith(
                              fontWeight: isCurrent
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                        ),
                        backgroundColor: isCurrent
                            ? scheme.primaryContainer
                            : scheme.surface,
                        onPressed: () => _selectChannel(
                          provider,
                          hopId,
                          hopInfo,
                          focusCamera: true,
                          targetScale: 1.35,
                          preservePath: true,
                        ),
                      );
                    },
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildComparisonCard(
    BuildContext context,
    tgProvider provider,
    GraphData filteredGraph,
  ) {
    if (_comparedChannelIds.isEmpty) return const SizedBox.shrink();

    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;
    final bool hasEnoughAnchors = _comparedChannelIds.length >= 2;
    final GraphIntersectionResult? intersection = hasEnoughAnchors
        ? (_highlightedIntersection ??
            findCommonNeighbors(filteredGraph, _comparedChannelIds))
        : null;

    final List<String> sortedCommonIds = intersection != null
        ? (intersection.commonNodeIds.toList(growable: false)
          ..sort((String a, String b) {
            final num wa = intersection.commonCombinedWeights[a] ?? 0;
            final num wb = intersection.commonCombinedWeights[b] ?? 0;
            final int wDiff = wb.compareTo(wa);
            if (wDiff != 0) return wDiff;
            return a.compareTo(b);
          }))
        : const <String>[];

    const int maxPreviewItems = 15;
    final List<String> previewIds =
        sortedCommonIds.take(maxPreviewItems).toList(growable: false);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: scheme.secondaryContainer.withValues(alpha: 0.42),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: scheme.secondary.withValues(alpha: 0.45),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  Icons.join_inner_rounded,
                  size: 18,
                  color: scheme.secondary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Compare Channels (${_comparedChannelIds.length})',
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: scheme.onSurface,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: _clearComparison,
                  icon: const Icon(Icons.close_rounded, size: 16),
                  label: const Text('Clear'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                for (final String anchorId in _comparedChannelIds)
                  Builder(
                    builder: (BuildContext ctx) {
                      final Map<dynamic, dynamic> info =
                          _resolveChannel(provider, anchorId);
                      final String anchorTitle =
                          info['title']?.toString().trim().isNotEmpty == true
                              ? info['title'].toString()
                              : anchorId;
                      final Color dotColor = _analytics.nodeCommunity
                              .containsKey(anchorId)
                          ? _analytics.colorForNode(anchorId)
                          : scheme.primary;
                      return InputChip(
                        visualDensity: VisualDensity.compact,
                        avatar: CircleAvatar(
                          radius: 6,
                          backgroundColor: dotColor,
                        ),
                        label: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 136),
                          child: Text(
                            anchorTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        backgroundColor: scheme.surface,
                        onPressed: () {
                          HapticFeedback.selectionClick();
                          _graphController.focusOnNode(
                            anchorId,
                            targetScale: 1.35,
                            animate: true,
                          );
                        },
                        onDeleted: () =>
                            _removeComparedChannel(filteredGraph, anchorId),
                      );
                    },
                  ),
                ActionChip(
                  visualDensity: VisualDensity.compact,
                  avatar: Icon(
                    Icons.add_rounded,
                    size: 16,
                    color: scheme.primary,
                  ),
                  label: Text(
                    'Add',
                    style: textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: scheme.primary,
                    ),
                  ),
                  backgroundColor: scheme.surface,
                  onPressed: () {
                    HapticFeedback.lightImpact();
                    _openCompareChannelSheet(context, provider, filteredGraph);
                  },
                ),
              ],
            ),
            const SizedBox(height: 10),
            Divider(
              height: 1,
              color: scheme.outlineVariant.withValues(alpha: 0.45),
            ),
            const SizedBox(height: 10),
            if (!hasEnoughAnchors)
              Text(
                'Add 1 more channel to find common nodes',
                style: textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontWeight: FontWeight.w500,
                ),
              )
            else ...<Widget>[
              Text(
                'Common channels (${intersection!.commonNodeIds.length})',
                style: textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: scheme.onSurface,
                ),
              ),
              const SizedBox(height: 8),
              if (previewIds.isEmpty)
                Text(
                  'No shared channels found in the current view.',
                  style: textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                )
              else ...<Widget>[
                for (int i = 0; i < previewIds.length; i++) ...<Widget>[
                  if (i > 0) const SizedBox(height: 6),
                  Builder(
                    builder: (BuildContext itemCtx) {
                      final String commonId = previewIds[i];
                      final Map<dynamic, dynamic> info =
                          _resolveChannel(provider, commonId);
                      final String commonTitle =
                          info['title']?.toString().trim().isNotEmpty == true
                              ? info['title'].toString()
                              : commonId;
                      final String initial = commonTitle.isNotEmpty
                          ? commonTitle[0].toUpperCase()
                          : '?';
                      final int combinedWeight =
                          (intersection.commonCombinedWeights[commonId] ?? 0)
                              .round();
                      final Color accentColor = _analytics.nodeCommunity
                              .containsKey(commonId)
                          ? _analytics.colorForNode(commonId)
                          : scheme.primary;

                      Widget avatarFallback() {
                        return CircleAvatar(
                          radius: 16,
                          backgroundColor: accentColor.withValues(alpha: 0.18),
                          child: Text(
                            initial,
                            style: textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: accentColor,
                            ),
                          ),
                        );
                      }

                      return Material(
                        color: scheme.surface.withValues(alpha: 0.85),
                        borderRadius: BorderRadius.circular(14),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () {
                            HapticFeedback.selectionClick();
                            _graphController.focusOnNode(
                              commonId,
                              animate: true,
                            );
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            child: Row(
                              children: <Widget>[
                                ClipOval(
                                  child: !provider.hasValidPic(info['picfile'])
                                      ? avatarFallback()
                                      : Image.file(
                                          File(info['picfile'].toString()),
                                          width: 32,
                                          height: 32,
                                          fit: BoxFit.cover,
                                          errorBuilder: (
                                            BuildContext context,
                                            Object error,
                                            StackTrace? stackTrace,
                                          ) =>
                                              avatarFallback(),
                                        ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    commonTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.bodyMedium?.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: scheme.onSurface,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: scheme.primaryContainer,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    '$combinedWeight ${combinedWeight == 1 ? 'repost' : 'reposts'}',
                                    style: textTheme.labelSmall?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      color: scheme.onPrimaryContainer,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ],
                if (sortedCommonIds.length > maxPreviewItems)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      '+${sortedCommonIds.length - maxPreviewItems} more common channels',
                      style: textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildInspectorPanel({
    required BuildContext context,
    required tgProvider provider,
    required GraphData filteredGraph,
    required bool isCompact,
  }) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;
    final bool hasSelection =
        _selectedChannelId != null && provider.displayChannel.isNotEmpty;
    final Map<dynamic, dynamic> channel = provider.displayChannel;

    return Material(
      color: scheme.surface,
      elevation: 2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_cardRadius),
        side: BorderSide(
          color: scheme.surfaceContainerHighest,
          width: 1.5,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: <Widget>[
          // Sticky Inspector Header (with downward swipe-to-dismiss on compact)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragStart: isCompact
                ? (_) => _compactDragDelta = 0.0
                : null,
            onVerticalDragUpdate: isCompact
                ? (DragUpdateDetails details) {
                    _compactDragDelta += details.delta.dy;
                  }
                : null,
            onVerticalDragEnd: isCompact
                ? (DragEndDetails details) {
                    final double velocity =
                        details.velocity.pixelsPerSecond.dy;
                    if (velocity > 450.0 || _compactDragDelta > 64.0) {
                      _closeInspector();
                    }
                    _compactDragDelta = 0.0;
                  }
                : null,
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow,
                border: Border(
                  bottom: BorderSide(
                    color: scheme.outlineVariant.withValues(alpha: 0.4),
                  ),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (isCompact)
                    Container(
                      width: 36,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 6),
                      decoration: BoxDecoration(
                        color: scheme.outlineVariant,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  Row(
                    children: <Widget>[
                      Icon(
                        Icons.hub_rounded,
                        size: 20,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          hasSelection
                              ? (channel['title']?.toString() ?? 'Inspector')
                              : 'Map Inspector',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: scheme.onSurface,
                          ),
                        ),
                      ),
                      if (provider.graphModel.nodes.isNotEmpty)
                        _HudIconButton(
                          icon: Icons.search_rounded,
                          tooltip: 'Search Channels',
                          onPressed: () {
                            HapticFeedback.lightImpact();
                            _openChannelSearchSheet(
                              context,
                              provider,
                              filteredGraph,
                            );
                          },
                        ),
                      _HudIconButton(
                        icon: Icons.close_rounded,
                        tooltip: provider.dict('close'),
                        onPressed: _closeInspector,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          // Inspector Body
          Expanded(
            child: hasSelection
                ? _buildChannelInspectorBody(
                    context,
                    provider,
                    filteredGraph,
                    channel,
                  )
                : _buildEmptyInspectorBody(
                    context,
                    provider,
                    filteredGraph,
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyInspectorBody(
    BuildContext context,
    tgProvider provider,
    GraphData filteredGraph,
  ) {
    final int totalNodes = provider.graphModel.nodes.length;
    final int totalEdges = provider.graphModel.edges.length;
    final int visibleNodes = filteredGraph.nodes.length;
    final int visibleEdges = filteredGraph.edges.length;
    final int indexedCount = provider.addedIndexes.length;
    final int knownCount = provider.knownChannels.length;

    return ListView(
      padding: const EdgeInsets.only(bottom: 20),
      children: <Widget>[
        _buildComparisonCard(context, provider, filteredGraph),
        _buildFilterControls(context, provider),
        _buildDisplayAndForcesControls(context),
        const SizedBox(height: 8),
        Category.settings(title: 'Graph Overview', context: context),
        CardGroup(
          children: <Widget>[
            CardContents.staticCard(
              title: 'Visible Graph',
              subtitle: '$visibleNodes nodes • $visibleEdges edges'
                  '${visibleNodes != totalNodes ? ' (of $totalNodes / $totalEdges)' : ''}',
            ),
            if (_analytics.communityCount > 0)
              CardContents.staticCard(
                title: 'Communities (Louvain)',
                subtitle:
                    '${_analytics.communityCount} detected in ${_analytics.computeTime.inMilliseconds}ms',
              ),
            CardContents.staticCard(
              title: provider.dict('indexed_channels'),
              subtitle: '$indexedCount indexed • $knownCount discovered',
            ),
            if (_lastLayoutMs != null)
              CardContents.staticCard(
                title: 'Layout Engine',
                subtitle: 'ForceAtlas2 Barnes-Hut computed in ${_lastLayoutMs}ms',
              ),
          ],
        ),
        const SizedBox(height: 8),
        const EmptyStateView(
          icon: Icons.touch_app_rounded,
          title: 'Select a channel',
          description:
              'Tap any node on the relations map or use Search to inspect its OSINT stats, connections, and shortest paths.',
        ),
      ],
    );
  }

  Widget _buildChannelInspectorBody(
    BuildContext context,
    tgProvider provider,
    GraphData filteredGraph,
    Map<dynamic, dynamic> channel,
  ) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;

    final String channelId = channel['id']?.toString() ?? '';
    final String title = channel['title']?.toString().trim().isNotEmpty == true
        ? channel['title'].toString()
        : 'Unknown Channel';
    final String initial = title.isNotEmpty ? title[0].toUpperCase() : '?';
    final String rawUsername = channel['username']?.toString() ?? '';
    final bool hasUsername =
        rawUsername.isNotEmpty && rawUsername != 'deleted';
    final String usernameDisplay =
        hasUsername ? '@$rawUsername' : provider.dict('no_username');

    final bool isIndexed = provider.addedIndexes.containsKey(channelId);
    final bool isQueued = provider.channelQueue.any(
      (Map<dynamic, dynamic> item) => item['id']?.toString() == channelId,
    );
    final num? donePercent =
        channel['donepercent'] is num ? channel['donepercent'] as num : null;
    final dynamic subsRaw = channel['subs'];
    final int repostCount = channel['reposts'] is int
        ? channel['reposts'] as int
        : int.tryParse(channel['reposts']?.toString() ?? '') ?? 0;

    final int? communityRank = _analytics.nodeCommunity[channelId];
    final Color? communityColor = communityRank != null
        ? _analytics.colorForNode(channelId)
        : null;
    final double? pageRankScore = _analytics.pageRank[channelId];
    final int inReposts = (_analytics.inDegree[channelId] ?? 0.0).round();
    final int outReposts = (_analytics.outDegree[channelId] ?? 0.0).round();

    final List<({String id, int reposts})> connected =
        _connectedChannels(provider, channelId);
    final int relationsMapCount =
        channel['relations'] is Map ? (channel['relations'] as Map).length : 0;
    final int totalConnections = connected.length > relationsMapCount
        ? connected.length
        : relationsMapCount;

    Widget buildAvatarFallback() {
      return Container(
        width: 56,
        height: 56,
        color: scheme.primaryContainer,
        child: Center(
          child: Text(
            initial,
            style: textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: scheme.onPrimaryContainer,
            ),
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.only(bottom: 20),
      children: <Widget>[
        // Selected Channel Profile Summary + OSINT Stats
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: scheme.outlineVariant.withValues(alpha: 0.4),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: !provider.hasValidPic(channel['picfile'])
                          ? buildAvatarFallback()
                          : Image.file(
                              File(channel['picfile'].toString()),
                              width: 56,
                              height: 56,
                              fit: BoxFit.cover,
                              errorBuilder: (
                                BuildContext context,
                                Object error,
                                StackTrace? stackTrace,
                              ) =>
                                  buildAvatarFallback(),
                            ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: scheme.onSurface,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            usernameDisplay,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodyMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: <Widget>[
                    _InfoPill(
                      icon: Icons.people_outline_rounded,
                      label:
                          '${provider.dict('subscribers')}: ${_formatCount(subsRaw)}',
                    ),
                    _InfoPill(
                      icon: Icons.tag_rounded,
                      label: '${provider.dict('id')} $channelId',
                    ),
                    _InfoPill(
                      icon: isIndexed
                          ? Icons.check_circle_outline_rounded
                          : Icons.explore_outlined,
                      label: isIndexed
                          ? 'Indexed'
                          : (isQueued ? 'Queued' : 'Discovered'),
                      highlighted: isIndexed,
                    ),
                  ],
                ),
                if (communityRank != null || pageRankScore != null) ...<Widget>[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: <Widget>[
                      if (communityRank != null && communityColor != null)
                        _InfoPill(
                          icon: Icons.circle,
                          iconColor: communityColor,
                          label: 'Community #${communityRank + 1}',
                        ),
                      if (pageRankScore != null)
                        _InfoPill(
                          icon: Icons.auto_graph_rounded,
                          label: 'PR ${(pageRankScore * 100).toStringAsFixed(1)}%',
                          highlighted: pageRankScore >= 0.5,
                        ),
                      _InfoPill(
                        icon: Icons.south_west_rounded,
                        label: 'In: $inReposts',
                      ),
                      _InfoPill(
                        icon: Icons.north_east_rounded,
                        label: 'Out: $outReposts',
                      ),
                    ],
                  ),
                ],
                if (donePercent != null) ...<Widget>[
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Text(
                        provider.dict('indexed_title'),
                        style: textTheme.labelMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      Text(
                        '${donePercent.clamp(0, 100).toStringAsFixed(0)}%',
                        style: textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: scheme.primary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: (donePercent / 100).clamp(0.0, 1.0).toDouble(),
                      minHeight: 6,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),

        // Active Shortest Path Chain Card (if traced)
        _buildShortestPathCard(context, provider),

        // Multi-Node Common Channels Comparison Card (if active)
        _buildComparisonCard(context, provider, filteredGraph),

        // Action CardGroup (m3x_ui)
        Category.settings(title: 'Actions', context: context),
        CardGroup(
          children: <Widget>[
            CardContents.tapIcon(
              title: 'Focus on Node',
              subtitle: 'Center and fly camera to this channel',
              icon: Icons.my_location_rounded,
              color: scheme.onTertiaryContainer,
              colorBG: scheme.tertiaryContainer,
              trailing: const Icon(Icons.chevron_right_rounded),
              action: () {
                HapticFeedback.lightImpact();
                _graphController.focusOnNode(
                  channelId,
                  targetScale: 1.35,
                  animate: true,
                );
              },
            ),
            CardContents.tapIcon(
              title: 'Trace Path to…',
              subtitle: _highlightedPath != null && _highlightedPath!.isFound
                  ? 'Active path (${_highlightedPath!.nodeIds.length - 1} hops) — tap to trace another'
                  : 'Find shortest repost chain to another channel',
              icon: Icons.route_rounded,
              color: scheme.onPrimaryContainer,
              colorBG: scheme.primaryContainer,
              trailing: const Icon(Icons.chevron_right_rounded),
              action: () {
                HapticFeedback.lightImpact();
                _openPathTargetSheet(context, provider, filteredGraph);
              },
            ),
            CardContents.tapIcon(
              title: 'Compare / Common with…',
              subtitle: _comparedChannelIds.contains(channelId) &&
                      _highlightedIntersection != null
                  ? 'Comparing ${_comparedChannelIds.length} channels • ${_highlightedIntersection!.commonNodeIds.length} common'
                  : 'Find channels shared with another channel',
              icon: Icons.join_inner_rounded,
              color: scheme.onSecondaryContainer,
              colorBG: scheme.secondaryContainer,
              trailing: const Icon(Icons.chevron_right_rounded),
              action: () {
                HapticFeedback.lightImpact();
                _openCompareChannelSheet(
                  context,
                  provider,
                  filteredGraph,
                  seedChannelId: channelId,
                );
              },
            ),
            CardContents.tapIcon(
              title: 'Open Channel Index',
              subtitle: isIndexed
                  ? 'Inspect indexed messages & repost analytics'
                  : 'Add channel and open index view',
              icon: Icons.analytics_rounded,
              color: scheme.onPrimaryFixed,
              colorBG: scheme.primaryFixedDim,
              trailing: const Icon(Icons.chevron_right_rounded),
              action: () => _openChannelIndex(context, provider, channel),
            ),
            CardContents.tapIcon(
              title: 'Enqueue for Indexing',
              subtitle: isQueued
                  ? 'Already waiting in crawler queue'
                  : (isIndexed
                      ? 'Queue to continue or refresh indexing'
                      : 'Add to background crawler queue'),
              icon: Icons.playlist_add_rounded,
              color: scheme.onSecondaryContainer,
              colorBG: scheme.secondaryContainer,
              trailing: Icon(
                isQueued ? Icons.check_circle_rounded : Icons.add_rounded,
              ),
              action: () => _enqueueChannel(context, provider, channel),
            ),
            CardContents.staticCard(
              title: provider.dict('indexed_relations'),
              subtitle: repostCount > 0
                  ? '$totalConnections connected channels • $repostCount reposts'
                  : '$totalConnections connected channels in map',
              trailing: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: scheme.tertiaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  totalConnections.toString(),
                  style: textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: scheme.onTertiaryContainer,
                  ),
                ),
              ),
            ),
          ],
        ),

        // Interactive Map Filters (Min Reposts, Ego-Network, Direction, Max Nodes)
        _buildFilterControls(context, provider),

        // Live Gephi / Obsidian Display & Forces Panel
        _buildDisplayAndForcesControls(context),

        // Connected Channels Quick Jump (sorted by repost weight descending)
        if (connected.isNotEmpty) ...<Widget>[
          Category.settings(title: 'Connected Channels', context: context),
          CardGroup(
            children: connected.take(8).map((({String id, int reposts}) item) {
              final Map<dynamic, dynamic> peer =
                  _resolveChannel(provider, item.id);
              final String peerTitle =
                  peer['title']?.toString().trim().isNotEmpty == true
                      ? peer['title'].toString()
                      : item.id;
              final String peerUser = peer['username']?.toString() ?? '';
              final String handle =
                  peerUser.isNotEmpty && peerUser != 'deleted'
                      ? '@$peerUser'
                      : 'ID: ${item.id}';
              final String peerSub =
                  '$handle • ${item.reposts} ${item.reposts == 1 ? 'repost' : 'reposts'}';
              return CardContents.tap(
                title: peerTitle,
                subtitle: peerSub,
                trailing: const Icon(Icons.chevron_right_rounded),
                action: () => _selectChannel(
                  provider,
                  item.id,
                  peer,
                  focusCamera: true,
                ),
              );
            }).toList(growable: false),
          ),
        ],
      ],
    );
  }
}

class _HudIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool highlighted;
  final bool showBadge;

  const _HudIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.highlighted = false,
    this.showBadge = false,
  });

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;

    return Tooltip(
      message: tooltip,
      child: Material(
        color: highlighted ? scheme.primaryContainer : Colors.transparent,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: 48.0,
            height: 48.0,
            child: Stack(
              alignment: Alignment.center,
              children: <Widget>[
                Icon(
                  icon,
                  size: 22,
                  color: highlighted
                      ? scheme.onPrimaryContainer
                      : scheme.onSurface,
                ),
                if (showBadge)
                  Positioned(
                    top: 10,
                    right: 10,
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: scheme.primary,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: highlighted
                              ? scheme.primaryContainer
                              : scheme.surfaceContainerHigh,
                          width: 1.5,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _InfoPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool highlighted;
  final Color? iconColor;

  const _InfoPill({
    required this.icon,
    required this.label,
    this.highlighted = false,
    this.iconColor,
  });

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Color bgColor = highlighted
        ? scheme.primaryContainer
        : scheme.surfaceContainerHighest;
    final Color fgColor =
        highlighted ? scheme.onPrimaryContainer : scheme.onSurfaceVariant;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 14, color: iconColor ?? fgColor),
          const SizedBox(width: 6),
          Text(
            label,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: fgColor,
                  fontWeight: FontWeight.w500,
                ),
          ),
        ],
      ),
    );
  }
}
