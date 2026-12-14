import 'dart:collection';
import 'dart:ui';

/// A vertex in a [GraphData] graph.
class GraphNode {
  const GraphNode({
    required this.id,
    required this.label,
    this.subtitle,
    this.radius = 16.0,
    this.weight = 1.0,
    this.isHub = false,
    this.color,
    this.imagePath,
    this.metadata,
  });

  /// Unique identifier for this node.
  final String id;

  /// Primary display label for this node.
  final String label;

  /// Optional secondary label or caption.
  final String? subtitle;

  /// Visual radius in logical world pixels.
  final double radius;

  /// Relative importance weight of this node.
  final double weight;

  /// Whether this node acts as a cluster anchor hub during layout and LOD.
  final bool isHub;

  /// Optional override fill color for this node.
  final Color? color;

  /// Optional local filesystem path to an avatar image for this node.
  final String? imagePath;

  /// Optional arbitrary metadata associated with this node.
  final Map<String, dynamic>? metadata;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GraphNode &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          label == other.label &&
          subtitle == other.subtitle &&
          radius == other.radius &&
          weight == other.weight &&
          isHub == other.isHub &&
          color == other.color &&
          imagePath == other.imagePath;

  @override
  int get hashCode => Object.hash(
        id,
        label,
        subtitle,
        radius,
        weight,
        isHub,
        color,
        imagePath,
      );
}

/// An edge connecting [sourceId] to [targetId] in a [GraphData] graph.
class GraphEdge {
  const GraphEdge({
    required this.sourceId,
    required this.targetId,
    this.weight = 1.0,
    this.directed = true,
    this.color,
  });

  /// Identifier of the source [GraphNode].
  final String sourceId;

  /// Identifier of the target [GraphNode].
  final String targetId;

  /// Edge strength/weight used for filtering, layout springs, and stroke styling.
  final double weight;

  /// Whether an arrowhead is drawn toward [targetId].
  final bool directed;

  /// Optional override stroke color for this edge.
  final Color? color;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GraphEdge &&
          runtimeType == other.runtimeType &&
          sourceId == other.sourceId &&
          targetId == other.targetId &&
          weight == other.weight &&
          directed == other.directed &&
          color == other.color;

  @override
  int get hashCode => Object.hash(sourceId, targetId, weight, directed, color);
}

/// Traversal direction when extracting a neighborhood around a focused node.
enum GraphFilterDirection {
  /// Follow edges in both directions (undirected neighborhood).
  both,

  /// Follow incoming edges only (upstream sources feeding into the focus node).
  incoming,

  /// Follow outgoing edges only (downstream amplifiers fed by the focus node).
  outgoing,
}

/// Immutable container holding the nodes and edges of a graph.
class GraphData {
  const GraphData({
    required this.nodes,
    required this.edges,
  });

  /// Empty graph constant.
  static const GraphData empty = GraphData(nodes: [], edges: []);

  /// All nodes in the graph.
  final List<GraphNode> nodes;

  /// All edges in the graph.
  final List<GraphEdge> edges;

  /// Returns a filtered subgraph according to edge weight, BFS neighborhood,
  /// isolated-node pruning, and optional node-count cap criteria.
  ///
  /// 1. Keeps only edges with `weight >= minEdgeWeight` whose endpoints exist in [nodes].
  /// 2. If [focusNodeId] is non-null, runs a BFS up to [maxHops] hops from
  ///    [focusNodeId] over the surviving edges respecting [direction]
  ///    (`incoming` = upstream sources, `outgoing` = downstream amplifiers,
  ///    `both` = undirected) and retains only nodes and edges within that
  ///    neighborhood.
  /// 3. If [pruneIsolated] is `true`, removes nodes with 0 remaining incident
  ///    edges (except hub nodes when [focusNodeId] is `null`).
  /// 4. If [maxNodes] is non-null and the surviving node count exceeds
  ///    [maxNodes], retains all `isHub` nodes first (plus [focusNodeId] when
  ///    present) followed by the top remaining nodes ranked by total incident
  ///    edge weight, and filters edges to the kept nodes.
  GraphData filter({
    double minEdgeWeight = 1.0,
    String? focusNodeId,
    int maxHops = 1,
    bool pruneIsolated = false,
    GraphFilterDirection direction = GraphFilterDirection.both,
    int? maxNodes,
  }) {
    if (nodes.isEmpty) {
      return GraphData.empty;
    }

    final nodeIds = <String>{for (final n in nodes) n.id};

    // 1. Filter edges by minimum weight and valid endpoints.
    var filteredEdges = <GraphEdge>[
      for (final e in edges)
        if (e.weight >= minEdgeWeight &&
            nodeIds.contains(e.sourceId) &&
            nodeIds.contains(e.targetId))
          e,
    ];

    Set<String>? keptNodeIds;

    // 2. BFS neighborhood extraction around focusNodeId.
    if (focusNodeId != null) {
      if (!nodeIds.contains(focusNodeId)) {
        return GraphData.empty;
      }

      final adjacency = <String, List<String>>{};
      for (final e in filteredEdges) {
        switch (direction) {
          case GraphFilterDirection.both:
            adjacency.putIfAbsent(e.sourceId, () => <String>[]).add(e.targetId);
            adjacency.putIfAbsent(e.targetId, () => <String>[]).add(e.sourceId);
          case GraphFilterDirection.incoming:
            // Traverse upstream: target -> source.
            adjacency.putIfAbsent(e.targetId, () => <String>[]).add(e.sourceId);
          case GraphFilterDirection.outgoing:
            // Traverse downstream: source -> target.
            adjacency.putIfAbsent(e.sourceId, () => <String>[]).add(e.targetId);
        }
      }

      final depthByNode = <String, int>{focusNodeId: 0};
      final queue = Queue<String>()..add(focusNodeId);
      final clampedMaxHops = maxHops < 0 ? 0 : maxHops;

      while (queue.isNotEmpty) {
        final current = queue.removeFirst();
        final depth = depthByNode[current]!;
        if (depth >= clampedMaxHops) continue;
        final neighbors = adjacency[current];
        if (neighbors == null) continue;
        for (final neighbor in neighbors) {
          if (!depthByNode.containsKey(neighbor)) {
            depthByNode[neighbor] = depth + 1;
            queue.add(neighbor);
          }
        }
      }

      keptNodeIds = depthByNode.keys.toSet();
      filteredEdges = <GraphEdge>[
        for (final e in filteredEdges)
          if (keptNodeIds.contains(e.sourceId) &&
              keptNodeIds.contains(e.targetId) &&
              switch (direction) {
                GraphFilterDirection.both => true,
                GraphFilterDirection.incoming =>
                  depthByNode[e.targetId]! < clampedMaxHops &&
                      depthByNode[e.sourceId]! >= depthByNode[e.targetId]!,
                GraphFilterDirection.outgoing =>
                  depthByNode[e.sourceId]! < clampedMaxHops &&
                      depthByNode[e.targetId]! >= depthByNode[e.sourceId]!,
              })
            e,
      ];
    }

    // 3. Optional pruning of isolated nodes.
    List<GraphNode> filteredNodes;
    if (pruneIsolated) {
      final connectedIds = <String>{};
      for (final e in filteredEdges) {
        connectedIds.add(e.sourceId);
        connectedIds.add(e.targetId);
      }

      final baseIds = keptNodeIds ?? nodeIds;
      filteredNodes = <GraphNode>[
        for (final n in nodes)
          if (baseIds.contains(n.id) &&
              (connectedIds.contains(n.id) ||
                  (n.isHub && focusNodeId == null)))
            n,
      ];

      final finalIds = <String>{for (final n in filteredNodes) n.id};
      filteredEdges = <GraphEdge>[
        for (final e in filteredEdges)
          if (finalIds.contains(e.sourceId) && finalIds.contains(e.targetId)) e,
      ];
    } else {
      filteredNodes = keptNodeIds == null
          ? List<GraphNode>.of(nodes)
          : <GraphNode>[
              for (final n in nodes)
                if (keptNodeIds.contains(n.id)) n,
            ];
    }

    // 4. Optional scale cap: keep all hubs first + top nodes by incident weight.
    if (maxNodes != null && filteredNodes.length > maxNodes) {
      if (maxNodes <= 0) {
        return GraphData.empty;
      }

      final incidentWeight = <String, double>{};
      for (final e in filteredEdges) {
        incidentWeight[e.sourceId] =
            (incidentWeight[e.sourceId] ?? 0.0) + e.weight;
        if (e.targetId != e.sourceId) {
          incidentWeight[e.targetId] =
              (incidentWeight[e.targetId] ?? 0.0) + e.weight;
        }
      }

      final keptIds = <String>{};
      final nonHubNodes = <GraphNode>[];
      for (final n in filteredNodes) {
        if (n.isHub || (focusNodeId != null && n.id == focusNodeId)) {
          keptIds.add(n.id);
        } else {
          nonHubNodes.add(n);
        }
      }

      final remainingSlots = maxNodes - keptIds.length;
      if (remainingSlots > 0 && nonHubNodes.isNotEmpty) {
        nonHubNodes.sort((a, b) {
          final wDiff =
              (incidentWeight[b.id] ?? 0.0).compareTo(incidentWeight[a.id] ?? 0.0);
          if (wDiff != 0) return wDiff;
          return b.weight.compareTo(a.weight);
        });
        final takeCount =
            remainingSlots < nonHubNodes.length ? remainingSlots : nonHubNodes.length;
        for (var i = 0; i < takeCount; i++) {
          keptIds.add(nonHubNodes[i].id);
        }
      }

      filteredNodes = <GraphNode>[
        for (final n in filteredNodes)
          if (keptIds.contains(n.id)) n,
      ];
      filteredEdges = <GraphEdge>[
        for (final e in filteredEdges)
          if (keptIds.contains(e.sourceId) && keptIds.contains(e.targetId)) e,
      ];
    }

    return GraphData(nodes: filteredNodes, edges: filteredEdges);
  }
}
