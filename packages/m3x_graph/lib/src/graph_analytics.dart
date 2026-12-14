import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'graph_data.dart';

/// Metric used to scale node radii or rank nodes in OSINT graph analysis.
enum GraphSizeMetric {
  /// Total weighted degree (`inDegree + outDegree`).
  degree,

  /// Weighted incoming degree (upstream authorities / heavily reposted sources).
  inDegree,

  /// Weighted outgoing degree (aggregators / active forwarders).
  outDegree,

  /// Normalized PageRank centrality (`0.0..1.0`).
  pageRank,
}

/// Output of [computeGraphAnalytics] containing community assignments,
/// directional weighted degrees, and normalized PageRank scores.
class GraphAnalyticsResult {
  const GraphAnalyticsResult({
    required this.nodeCommunity,
    required this.communityCount,
    required this.communitySizes,
    required this.inDegree,
    required this.outDegree,
    required this.pageRank,
    required this.computeTime,
    double? maxInDegree,
    double? maxOutDegree,
    double? maxTotalDegree,
  })  : _maxInDegree = maxInDegree,
        _maxOutDegree = maxOutDegree,
        _maxTotalDegree = maxTotalDegree;

  /// Empty analytics result for an empty graph.
  static const GraphAnalyticsResult empty = GraphAnalyticsResult(
    nodeCommunity: <String, int>{},
    communityCount: 0,
    communitySizes: <int, int>{},
    inDegree: <String, double>{},
    outDegree: <String, double>{},
    pageRank: <String, double>{},
    computeTime: Duration.zero,
    maxInDegree: 0.0,
    maxOutDegree: 0.0,
    maxTotalDegree: 0.0,
  );

  /// 12 crisp, high-contrast Material 3 / Tableau-inspired community colors
  /// legible on both dark and light surfaces. Communities with rank `>= 12`
  /// fall back to muted slate (`0xFF78909C`).
  static const List<Color> defaultCommunityPalette = <Color>[
    Color(0xFF4C8BF5), // 0: Cobalt Blue
    Color(0xFFF28E2B), // 1: Tangerine Orange
    Color(0xFF59A14F), // 2: Emerald Green
    Color(0xFFE15759), // 3: Coral Red
    Color(0xFF9C6ADE), // 4: Amethyst Purple
    Color(0xFF2EC4B6), // 5: Bright Teal
    Color(0xFFEAB308), // 6: Golden Amber
    Color(0xFFEC4899), // 7: Magenta Rose
    Color(0xFF06B6D4), // 8: Sky Cyan
    Color(0xFF84CC16), // 9: Chartreuse Lime
    Color(0xFFD97706), // 10: Warm Ochre
    Color(0xFF8B5CF6), // 11: Electric Indigo
  ];

  /// Maps each `nodeId` to its Louvain community rank (`0..communityCount - 1`),
  /// sorted by community size descending so community `0` is the largest.
  final Map<String, int> nodeCommunity;

  /// Total number of discovered communities.
  final int communityCount;

  /// Maps each community rank (`0..communityCount - 1`) to its node count.
  final Map<int, int> communitySizes;

  /// Weighted incoming degree per node (authorities / frequently cited sources).
  final Map<String, double> inDegree;

  /// Weighted outgoing degree per node (aggregators / active forwarders).
  final Map<String, double> outDegree;

  /// Normalized PageRank score per node in `[0.0, 1.0]`.
  final Map<String, double> pageRank;

  /// Wall-clock duration spent computing analytics in the background isolate.
  final Duration computeTime;

  final double? _maxInDegree;
  final double? _maxOutDegree;
  final double? _maxTotalDegree;

  /// Returns the community palette color for [nodeId], or [fallback] (muted
  /// slate by default) if [nodeId] is unknown or belongs to a tail community
  /// with rank `>= 12`.
  Color colorForNode(
    String nodeId, {
    Color fallback = const Color(0xFF78909C),
  }) {
    final community = nodeCommunity[nodeId];
    if (community == null ||
        community < 0 ||
        community >= defaultCommunityPalette.length) {
      return fallback;
    }
    return defaultCommunityPalette[community];
  }

  /// Returns the requested [metric] for [nodeId] normalized to `[0.0, 1.0]`.
  double normalizedMetric(String nodeId, GraphSizeMetric metric) {
    switch (metric) {
      case GraphSizeMetric.pageRank:
        final value = pageRank[nodeId] ?? 0.0;
        return value.clamp(0.0, 1.0).toDouble();
      case GraphSizeMetric.inDegree:
        final value = inDegree[nodeId] ?? 0.0;
        final maxVal = _maxInDegree ?? _computeMax(inDegree);
        if (maxVal <= 0.0) return 0.0;
        return (value / maxVal).clamp(0.0, 1.0).toDouble();
      case GraphSizeMetric.outDegree:
        final value = outDegree[nodeId] ?? 0.0;
        final maxVal = _maxOutDegree ?? _computeMax(outDegree);
        if (maxVal <= 0.0) return 0.0;
        return (value / maxVal).clamp(0.0, 1.0).toDouble();
      case GraphSizeMetric.degree:
        final value = (inDegree[nodeId] ?? 0.0) + (outDegree[nodeId] ?? 0.0);
        final maxVal = _maxTotalDegree ?? _computeMaxTotalDegree();
        if (maxVal <= 0.0) return 0.0;
        return (value / maxVal).clamp(0.0, 1.0).toDouble();
    }
  }

  double _computeMax(Map<String, double> values) {
    var maxVal = 0.0;
    for (final v in values.values) {
      if (v > maxVal) maxVal = v;
    }
    return maxVal;
  }

  double _computeMaxTotalDegree() {
    var maxVal = 0.0;
    for (final key in inDegree.keys) {
      final total = (inDegree[key] ?? 0.0) + (outDegree[key] ?? 0.0);
      if (total > maxVal) maxVal = total;
    }
    for (final key in outDegree.keys) {
      if (!inDegree.containsKey(key)) {
        final total = outDegree[key] ?? 0.0;
        if (total > maxVal) maxVal = total;
      }
    }
    return maxVal;
  }
}

/// Shortest-path result between two nodes returned by [findShortestPath].
class GraphPathResult {
  const GraphPathResult({
    required this.nodeIds,
    required this.edgeKeys,
  });

  /// Sentinel result when no path exists between the requested nodes.
  static const GraphPathResult notFound = GraphPathResult(
    nodeIds: <String>[],
    edgeKeys: <String>{},
  );

  /// Ordered sequence of node IDs from `fromId` to `toId` (inclusive).
  final List<String> nodeIds;

  /// Set of `"$sourceId->$targetId"` edge keys along the path for fast
  /// canvas highlighting.
  final Set<String> edgeKeys;

  /// Whether a valid path connecting two distinct nodes was found.
  bool get isFound => nodeIds.length >= 2;
}

/// Multi-node common-neighbor intersection result returned by
/// [findCommonNeighbors].
class GraphIntersectionResult {
  const GraphIntersectionResult({
    required this.anchorIds,
    required this.commonNodeIds,
    required this.edgeKeys,
    required this.commonCombinedWeights,
  });

  /// Sentinel result when fewer than 2 anchor nodes are selected.
  static const GraphIntersectionResult empty = GraphIntersectionResult(
    anchorIds: <String>{},
    commonNodeIds: <String>{},
    edgeKeys: <String>{},
    commonCombinedWeights: <String, double>{},
  );

  /// The 2+ selected/compared anchor node IDs.
  final Set<String> anchorIds;

  /// All nodes adjacent (undirected) to EVERY anchor in [anchorIds], excluding
  /// the anchors themselves.
  final Set<String> commonNodeIds;

  /// Set of `"$sourceId->$targetId"` edge keys connecting any anchor to a
  /// common node, plus any direct edge between two anchors.
  final Set<String> edgeKeys;

  /// Sum of incident edge weights from all anchors to each common node, for
  /// ranking shared neighbors by combined interaction strength.
  final Map<String, double> commonCombinedWeights;

  /// Whether an active multi-node comparison (`>= 2` anchors) is represented.
  bool get isActive => anchorIds.length >= 2;
}

/// Finds all undirected neighbors shared by EVERY anchor node in [anchorIds]
/// (excluding the anchors themselves), along with all connecting edge keys and
/// combined incident edge weights for ranking.
///
/// Returns [GraphIntersectionResult.empty] when [anchorIds] has fewer than 2
/// elements.
GraphIntersectionResult findCommonNeighbors(
  GraphData data,
  Set<String> anchorIds,
) {
  if (anchorIds.length < 2) {
    return GraphIntersectionResult.empty;
  }

  final anchorList = anchorIds.toList(growable: false);
  final anchorNeighborWeights = <String, Map<String, double>>{
    for (final anchorId in anchorList) anchorId: <String, double>{},
  };

  for (final edge in data.edges) {
    final s = edge.sourceId;
    final t = edge.targetId;
    if (s == t) continue;

    final w = edge.weight > 0.0 ? edge.weight : 0.0;
    final sIsAnchor = anchorIds.contains(s);
    final tIsAnchor = anchorIds.contains(t);

    if (sIsAnchor && !tIsAnchor) {
      final weights = anchorNeighborWeights[s]!;
      weights[t] = (weights[t] ?? 0.0) + w;
    } else if (tIsAnchor && !sIsAnchor) {
      final weights = anchorNeighborWeights[t]!;
      weights[s] = (weights[s] ?? 0.0) + w;
    }
  }

  final commonNodeIds = Set<String>.of(
    anchorNeighborWeights[anchorList.first]!.keys,
  );
  for (var i = 1; i < anchorList.length && commonNodeIds.isNotEmpty; i++) {
    commonNodeIds.retainAll(anchorNeighborWeights[anchorList[i]]!.keys);
  }

  final commonCombinedWeights = <String, double>{};
  for (final commonId in commonNodeIds) {
    var combinedWeight = 0.0;
    for (final anchorId in anchorList) {
      combinedWeight += anchorNeighborWeights[anchorId]![commonId] ?? 0.0;
    }
    commonCombinedWeights[commonId] = combinedWeight;
  }

  final edgeKeys = <String>{};
  for (final edge in data.edges) {
    final s = edge.sourceId;
    final t = edge.targetId;
    if (s == t) continue;

    final sIsAnchor = anchorIds.contains(s);
    final tIsAnchor = anchorIds.contains(t);
    if ((sIsAnchor && commonNodeIds.contains(t)) ||
        (tIsAnchor && commonNodeIds.contains(s)) ||
        (sIsAnchor && tIsAnchor)) {
      edgeKeys.add('$s->$t');
    }
  }

  return GraphIntersectionResult(
    anchorIds: Set<String>.unmodifiable(anchorIds),
    commonNodeIds: commonNodeIds,
    edgeKeys: edgeKeys,
    commonCombinedWeights: commonCombinedWeights,
  );
}

/// Computes Louvain communities, PageRank, and weighted in/out-degrees for
/// [data] inside a background [Isolate.run] using primitive typed arrays only.
Future<GraphAnalyticsResult> computeGraphAnalytics(GraphData data) async {
  final n = data.nodes.length;
  if (n == 0) {
    return GraphAnalyticsResult.empty;
  }

  final nodeIds = List<String>.generate(n, (i) => data.nodes[i].id, growable: false);
  final idToIndex = <String, int>{
    for (var i = 0; i < n; i++) nodeIds[i]: i,
  };

  // Count valid positive-weight edges before allocating flat typed arrays.
  var validEdgeCount = 0;
  for (final e in data.edges) {
    if (e.weight > 0.0 &&
        idToIndex.containsKey(e.sourceId) &&
        idToIndex.containsKey(e.targetId)) {
      validEdgeCount++;
    }
  }

  final edgeSources = Int32List(validEdgeCount);
  final edgeTargets = Int32List(validEdgeCount);
  final edgeWeights = Float64List(validEdgeCount);
  var edgeIdx = 0;
  for (final e in data.edges) {
    if (e.weight <= 0.0) continue;
    final src = idToIndex[e.sourceId];
    final dst = idToIndex[e.targetId];
    if (src == null || dst == null) continue;
    edgeSources[edgeIdx] = src;
    edgeTargets[edgeIdx] = dst;
    edgeWeights[edgeIdx] = e.weight;
    edgeIdx++;
  }

  final raw = await Isolate.run(
    () => _computeAnalyticsInIsolate(n, edgeSources, edgeTargets, edgeWeights),
  );

  final (
    communities,
    communitySizesList,
    inDegArr,
    outDegArr,
    pageRankArr,
    maxInDeg,
    maxOutDeg,
    maxTotalDeg,
    elapsedMicros,
  ) = raw;

  final nodeCommunity = <String, int>{};
  final inDegree = <String, double>{};
  final outDegree = <String, double>{};
  final pageRank = <String, double>{};
  for (var i = 0; i < n; i++) {
    final id = nodeIds[i];
    nodeCommunity[id] = communities[i];
    inDegree[id] = inDegArr[i];
    outDegree[id] = outDegArr[i];
    pageRank[id] = pageRankArr[i];
  }

  final communitySizes = <int, int>{
    for (var c = 0; c < communitySizesList.length; c++) c: communitySizesList[c],
  };

  return GraphAnalyticsResult(
    nodeCommunity: nodeCommunity,
    communityCount: communitySizesList.length,
    communitySizes: communitySizes,
    inDegree: inDegree,
    outDegree: outDegree,
    pageRank: pageRank,
    computeTime: Duration(microseconds: elapsedMicros),
    maxInDegree: maxInDeg,
    maxOutDegree: maxOutDeg,
    maxTotalDegree: maxTotalDeg,
  );
}

(
  Int32List,
  Int32List,
  Float64List,
  Float64List,
  Float64List,
  double,
  double,
  double,
  int,
) _computeAnalyticsInIsolate(
  int n,
  Int32List edgeSources,
  Int32List edgeTargets,
  Float64List edgeWeights,
) {
  final sw = Stopwatch()..start();
  final m = edgeSources.length;

  // 1. Weighted In-Degree and Out-Degree.
  final inDeg = Float64List(n);
  final outDeg = Float64List(n);
  for (var e = 0; e < m; e++) {
    final u = edgeSources[e];
    final v = edgeTargets[e];
    final w = edgeWeights[e];
    outDeg[u] += w;
    inDeg[v] += w;
  }

  var maxInDeg = 0.0;
  var maxOutDeg = 0.0;
  var maxTotalDeg = 0.0;
  for (var i = 0; i < n; i++) {
    final ind = inDeg[i];
    final outd = outDeg[i];
    final tot = ind + outd;
    if (ind > maxInDeg) maxInDeg = ind;
    if (outd > maxOutDeg) maxOutDeg = outd;
    if (tot > maxTotalDeg) maxTotalDeg = tot;
  }

  // 2. PageRank (20 power iterations, damping = 0.85, normalized to [0..1]).
  const double damping = 0.85;
  const int pageRankIterations = 20;
  var rank = Float64List(n);
  var nextRank = Float64List(n);
  final invN = 1.0 / n;
  for (var i = 0; i < n; i++) {
    rank[i] = invN;
  }

  final invOutDeg = Float64List(n);
  for (var i = 0; i < n; i++) {
    if (outDeg[i] > 0.0) {
      invOutDeg[i] = 1.0 / outDeg[i];
    }
  }

  final teleport = (1.0 - damping) * invN;
  for (var iter = 0; iter < pageRankIterations; iter++) {
    var danglingSum = 0.0;
    for (var i = 0; i < n; i++) {
      if (outDeg[i] <= 0.0) {
        danglingSum += rank[i];
      }
    }
    final base = teleport + damping * danglingSum * invN;
    for (var i = 0; i < n; i++) {
      nextRank[i] = base;
    }
    for (var e = 0; e < m; e++) {
      final u = edgeSources[e];
      final v = edgeTargets[e];
      final invOut = invOutDeg[u];
      if (invOut > 0.0) {
        nextRank[v] += damping * rank[u] * edgeWeights[e] * invOut;
      }
    }
    final tmp = rank;
    rank = nextRank;
    nextRank = tmp;
  }

  var maxRank = 0.0;
  for (var i = 0; i < n; i++) {
    if (rank[i] > maxRank) maxRank = rank[i];
  }
  if (maxRank > 0.0) {
    final invMaxRank = 1.0 / maxRank;
    for (var i = 0; i < n; i++) {
      rank[i] *= invMaxRank;
    }
  }

  // 3. Louvain Modularity Optimization (undirected, log(1 + weight) weights).
  // Build CSR undirected adjacency list with primitive typed arrays.
  final degCounts = Int32List(n);
  var undirectedEntries = 0;
  for (var e = 0; e < m; e++) {
    final u = edgeSources[e];
    final v = edgeTargets[e];
    if (u == v) continue;
    degCounts[u]++;
    degCounts[v]++;
    undirectedEntries += 2;
  }

  final adjOffsets = Int32List(n + 1);
  for (var i = 0; i < n; i++) {
    adjOffsets[i + 1] = adjOffsets[i] + degCounts[i];
  }

  final adjNeighbors = Int32List(undirectedEntries);
  final adjWeights = Float64List(undirectedEntries);
  final writeCursor = Int32List.fromList(adjOffsets.sublist(0, n));
  final nodeStrength = Float64List(n);
  var totalWeight2m = 0.0;

  for (var e = 0; e < m; e++) {
    final u = edgeSources[e];
    final v = edgeTargets[e];
    if (u == v) continue;
    final w = math.log(1.0 + edgeWeights[e]);
    if (w <= 0.0) continue;

    final pu = writeCursor[u]++;
    adjNeighbors[pu] = v;
    adjWeights[pu] = w;

    final pv = writeCursor[v]++;
    adjNeighbors[pv] = u;
    adjWeights[pv] = w;

    nodeStrength[u] += w;
    nodeStrength[v] += w;
    totalWeight2m += 2.0 * w;
  }

  final community = Int32List(n);
  final commTotWeight = Float64List(n);
  for (var i = 0; i < n; i++) {
    community[i] = i;
    commTotWeight[i] = nodeStrength[i];
  }

  if (totalWeight2m > 0.0) {
    const int maxPasses = 15;
    const double minGain = 1e-4;
    final invM2 = 1.0 / totalWeight2m;
    final neighborCommWeight = Float64List(n);
    final touchedComms = Int32List(n);

    for (var pass = 0; pass < maxPasses; pass++) {
      var passGain = 0.0;
      var movedAny = false;

      for (var i = 0; i < n; i++) {
        final ki = nodeStrength[i];
        if (ki <= 0.0) continue;

        final oldComm = community[i];
        commTotWeight[oldComm] -= ki;

        var touchedCount = 0;
        final start = adjOffsets[i];
        final end = adjOffsets[i + 1];
        for (var p = start; p < end; p++) {
          final nb = adjNeighbors[p];
          final nbComm = community[nb];
          if (neighborCommWeight[nbComm] == 0.0) {
            touchedComms[touchedCount++] = nbComm;
          }
          neighborCommWeight[nbComm] += adjWeights[p];
        }

        final oldScore =
            neighborCommWeight[oldComm] - commTotWeight[oldComm] * ki * invM2;
        var bestComm = oldComm;
        var bestScore = oldScore;

        for (var t = 0; t < touchedCount; t++) {
          final c = touchedComms[t];
          final score = neighborCommWeight[c] - commTotWeight[c] * ki * invM2;
          if (score > bestScore + 1e-12) {
            bestScore = score;
            bestComm = c;
          }
        }

        // Reset only touched entries for O(deg(i)) cleanup.
        for (var t = 0; t < touchedCount; t++) {
          neighborCommWeight[touchedComms[t]] = 0.0;
        }

        community[i] = bestComm;
        commTotWeight[bestComm] += ki;

        if (bestComm != oldComm) {
          movedAny = true;
          passGain += (2.0 * invM2) * (bestScore - oldScore);
        }
      }

      if (!movedAny || passGain < minGain) {
        break;
      }
    }
  }

  // Re-index communities by size descending so community 0 is the largest.
  final rawCounts = Int32List(n);
  for (var i = 0; i < n; i++) {
    rawCounts[community[i]]++;
  }

  final activeRawComms = <int>[];
  for (var c = 0; c < n; c++) {
    if (rawCounts[c] > 0) {
      activeRawComms.add(c);
    }
  }
  activeRawComms.sort((a, b) {
    final diff = rawCounts[b].compareTo(rawCounts[a]);
    return diff != 0 ? diff : a.compareTo(b);
  });

  final remap = Int32List(n);
  final communitySizes = Int32List(activeRawComms.length);
  for (var rankIdx = 0; rankIdx < activeRawComms.length; rankIdx++) {
    final rawId = activeRawComms[rankIdx];
    remap[rawId] = rankIdx;
    communitySizes[rankIdx] = rawCounts[rawId];
  }
  for (var i = 0; i < n; i++) {
    community[i] = remap[community[i]];
  }

  sw.stop();

  return (
    community,
    communitySizes,
    inDeg,
    outDeg,
    rank,
    maxInDeg,
    maxOutDeg,
    maxTotalDeg,
    sw.elapsedMicroseconds,
  );
}

/// Finds the lowest-cost repost chain between [fromId] and [toId] using
/// Dijkstra's algorithm with edge cost `1.0 / (1.0 + log(1 + weight))`.
///
/// When [directed] is `false` (default), edges may be traversed in either
/// direction; when `true`, only forward `sourceId -> targetId` edges (or
/// undirected edges with `edge.directed == false`) are traversed.
///
/// Returns [GraphPathResult.notFound] if either endpoint is missing, identical,
/// or unreachable.
GraphPathResult findShortestPath(
  GraphData data,
  String fromId,
  String toId, {
  bool directed = false,
}) {
  if (fromId == toId || data.nodes.isEmpty || data.edges.isEmpty) {
    return GraphPathResult.notFound;
  }

  final n = data.nodes.length;
  final nodeIds = List<String>.generate(n, (i) => data.nodes[i].id, growable: false);
  final idToIndex = <String, int>{
    for (var i = 0; i < n; i++) nodeIds[i]: i,
  };

  final startIdx = idToIndex[fromId];
  final targetIdx = idToIndex[toId];
  if (startIdx == null || targetIdx == null) {
    return GraphPathResult.notFound;
  }

  final adjacency = List<List<_PathEdge>>.generate(
    n,
    (_) => <_PathEdge>[],
    growable: false,
  );

  for (final e in data.edges) {
    final u = idToIndex[e.sourceId];
    final v = idToIndex[e.targetId];
    if (u == null || v == null || u == v) continue;

    final clampedWeight = e.weight > 0.0 ? e.weight : 0.0;
    final cost = 1.0 / (1.0 + math.log(1.0 + clampedWeight));
    final key = '${e.sourceId}->${e.targetId}';

    adjacency[u].add(_PathEdge(v, cost, key));
    if (!directed || !e.directed) {
      adjacency[v].add(_PathEdge(u, cost, key));
    }
  }

  final dist = Float64List(n)..fillRange(0, n, double.infinity);
  final prevNode = Int32List(n)..fillRange(0, n, -1);
  final prevEdgeKey = List<String?>.filled(n, null);

  dist[startIdx] = 0.0;
  final heap = _MinHeap()..push(startIdx, 0.0);

  while (heap.isNotEmpty) {
    final (u, d) = heap.pop();
    if (d > dist[u]) continue;
    if (u == targetIdx) break;

    final neighbors = adjacency[u];
    for (var i = 0; i < neighbors.length; i++) {
      final edge = neighbors[i];
      final nd = d + edge.cost;
      if (nd < dist[edge.to]) {
        dist[edge.to] = nd;
        prevNode[edge.to] = u;
        prevEdgeKey[edge.to] = edge.edgeKey;
        heap.push(edge.to, nd);
      }
    }
  }

  if (dist[targetIdx].isInfinite) {
    return GraphPathResult.notFound;
  }

  final reversedNodes = <String>[];
  final edgeKeys = <String>{};
  var cursor = targetIdx;
  while (cursor != -1) {
    reversedNodes.add(nodeIds[cursor]);
    final key = prevEdgeKey[cursor];
    if (key != null) {
      edgeKeys.add(key);
    }
    cursor = prevNode[cursor];
  }

  return GraphPathResult(
    nodeIds: reversedNodes.reversed.toList(growable: false),
    edgeKeys: edgeKeys,
  );
}

class _PathEdge {
  const _PathEdge(this.to, this.cost, this.edgeKey);

  final int to;
  final double cost;
  final String edgeKey;
}

class _MinHeap {
  final List<int> _nodes = <int>[];
  final List<double> _dists = <double>[];

  bool get isNotEmpty => _nodes.isNotEmpty;

  void push(int node, double dist) {
    _nodes.add(node);
    _dists.add(dist);
    _siftUp(_nodes.length - 1);
  }

  (int, double) pop() {
    final topNode = _nodes[0];
    final topDist = _dists[0];
    final lastIdx = _nodes.length - 1;
    if (lastIdx == 0) {
      _nodes.removeLast();
      _dists.removeLast();
      return (topNode, topDist);
    }
    _nodes[0] = _nodes.removeLast();
    _dists[0] = _dists.removeLast();
    _siftDown(0);
    return (topNode, topDist);
  }

  void _siftUp(int index) {
    var i = index;
    while (i > 0) {
      final parent = (i - 1) >> 1;
      if (_dists[i] >= _dists[parent]) break;
      _swap(i, parent);
      i = parent;
    }
  }

  void _siftDown(int index) {
    var i = index;
    final len = _nodes.length;
    while (true) {
      final left = (i << 1) + 1;
      final right = left + 1;
      var smallest = i;
      if (left < len && _dists[left] < _dists[smallest]) {
        smallest = left;
      }
      if (right < len && _dists[right] < _dists[smallest]) {
        smallest = right;
      }
      if (smallest == i) break;
      _swap(i, smallest);
      i = smallest;
    }
  }

  void _swap(int a, int b) {
    final tmpN = _nodes[a];
    _nodes[a] = _nodes[b];
    _nodes[b] = tmpN;

    final tmpD = _dists[a];
    _dists[a] = _dists[b];
    _dists[b] = tmpD;
  }
}
