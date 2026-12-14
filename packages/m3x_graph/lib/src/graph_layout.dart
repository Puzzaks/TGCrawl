import 'dart:ui';

import 'graph_data.dart';
import 'graph_simulation.dart';

/// Configuration parameters for canonical Gephi ForceAtlas2 layout
/// (Jacomy et al., PLOS ONE 2014) used by [computeGraphLayout] and
/// [GraphSimulation].
class GraphLayoutConfig {
  const GraphLayoutConfig({
    this.scalingRatio = 75.0,
    this.gravity = 1.0,
    this.strongGravityMode = false,
    this.linLogMode = false,
    this.dissuadeHubs = false,
    this.adjustSizes = true,
    this.jitterTolerance = 1.0,
    this.barnesHutTheta = 1.2,
    this.nodePadding = 16.0,
    this.iterations = 120,
    this.maxLiveIterations = 300,
    // Legacy optional fields retained for backwards compatibility.
    this.hubSpacing = 1050.0,
    this.idealEdgeLength = 210.0,
    this.repulsionStrength = 16000.0,
    this.cellSize = 240.0,
  });

  /// Pixel-scale ForceAtlas2 repulsion constant ($k_r$). Higher values spread
  /// clusters further apart.
  final double scalingRatio;

  /// Centering gravity strength pulling components toward the world origin.
  final double gravity;

  /// When `true`, uses distance-proportional strong gravity (`-g * m * p * 0.002`)
  /// instead of standard unit-vector ForceAtlas2 gravity (`-g * m * p / d`).
  final bool strongGravityMode;

  /// When `true`, uses logarithmic attraction (`log(1 + d)`) which yields
  /// tighter, better-separated community clusters.
  final bool linLogMode;

  /// When `true` (Gephi "Outbound Attraction Distribution"), divides edge
  /// attraction by source mass and scales by mean mass to keep high-degree hubs
  /// from collapsing into a single hairball.
  final bool dissuadeHubs;

  /// When `true` (Gephi "Prevent Overlap"), subtracts node radii + [nodePadding]
  /// from pairwise distances and applies $100 \cdot k_r \cdot m_u m_v$
  /// anti-overlap repulsion when nodes overlap.
  final bool adjustSizes;

  /// Adaptive speed jitter tolerance (`jt`). Lower values damp swinging more
  /// aggressively; higher values trade stability for faster convergence.
  final double jitterTolerance;

  /// Barnes-Hut opening angle threshold ($\theta$). Higher values approximate
  /// more aggressively for faster $O(N \log N)$ steps.
  final double barnesHutTheta;

  /// Minimum clear gap enforced between any two node circles when [adjustSizes]
  /// is enabled.
  final double nodePadding;

  /// Number of ForceAtlas2 iterations executed during initial isolate warm-up.
  final int iterations;

  /// Maximum number of live simulation steps before auto-sleeping.
  ///
  /// When `0`, the live ForceAtlas2 simulation runs continuously without
  /// auto-sleeping. When `> 0`, the simulation stops after at most this many
  /// live steps (or earlier if it converges or cools).
  final int maxLiveIterations;

  /// Legacy hub spacing hint used during initial smart hub-anchored placement.
  final double hubSpacing;

  /// Legacy edge length hint used during initial smart hub-anchored placement.
  final double idealEdgeLength;

  /// Legacy repulsion constant retained for source backwards compatibility.
  final double repulsionStrength;

  /// Legacy spatial hash cell size retained for source backwards compatibility.
  final double cellSize;

  /// Returns a copy of this configuration with the given fields replaced.
  GraphLayoutConfig copyWith({
    double? scalingRatio,
    double? gravity,
    bool? strongGravityMode,
    bool? linLogMode,
    bool? dissuadeHubs,
    bool? adjustSizes,
    double? jitterTolerance,
    double? barnesHutTheta,
    double? nodePadding,
    int? iterations,
    int? maxLiveIterations,
    double? hubSpacing,
    double? idealEdgeLength,
    double? repulsionStrength,
    double? cellSize,
  }) {
    return GraphLayoutConfig(
      scalingRatio: scalingRatio ?? this.scalingRatio,
      gravity: gravity ?? this.gravity,
      strongGravityMode: strongGravityMode ?? this.strongGravityMode,
      linLogMode: linLogMode ?? this.linLogMode,
      dissuadeHubs: dissuadeHubs ?? this.dissuadeHubs,
      adjustSizes: adjustSizes ?? this.adjustSizes,
      jitterTolerance: jitterTolerance ?? this.jitterTolerance,
      barnesHutTheta: barnesHutTheta ?? this.barnesHutTheta,
      nodePadding: nodePadding ?? this.nodePadding,
      iterations: iterations ?? this.iterations,
      maxLiveIterations: maxLiveIterations ?? this.maxLiveIterations,
      hubSpacing: hubSpacing ?? this.hubSpacing,
      idealEdgeLength: idealEdgeLength ?? this.idealEdgeLength,
      repulsionStrength: repulsionStrength ?? this.repulsionStrength,
      cellSize: cellSize ?? this.cellSize,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GraphLayoutConfig &&
          runtimeType == other.runtimeType &&
          scalingRatio == other.scalingRatio &&
          gravity == other.gravity &&
          strongGravityMode == other.strongGravityMode &&
          linLogMode == other.linLogMode &&
          dissuadeHubs == other.dissuadeHubs &&
          adjustSizes == other.adjustSizes &&
          jitterTolerance == other.jitterTolerance &&
          barnesHutTheta == other.barnesHutTheta &&
          nodePadding == other.nodePadding &&
          iterations == other.iterations &&
          maxLiveIterations == other.maxLiveIterations &&
          hubSpacing == other.hubSpacing &&
          idealEdgeLength == other.idealEdgeLength &&
          repulsionStrength == other.repulsionStrength &&
          cellSize == other.cellSize;

  @override
  int get hashCode => Object.hash(
        scalingRatio,
        gravity,
        strongGravityMode,
        linLogMode,
        dissuadeHubs,
        adjustSizes,
        jitterTolerance,
        barnesHutTheta,
        nodePadding,
        iterations,
        maxLiveIterations,
        hubSpacing,
        idealEdgeLength,
        repulsionStrength,
        cellSize,
      );
}

/// Output of [computeGraphLayout].
class GraphLayoutResult {
  const GraphLayoutResult({
    required this.positions,
    required this.bounds,
    required this.computeTime,
  });

  /// Empty layout constant.
  static const GraphLayoutResult empty = GraphLayoutResult(
    positions: {},
    bounds: Rect.zero,
    computeTime: Duration.zero,
  );

  /// Computed world-space center position for every node ID.
  final Map<String, Offset> positions;

  /// Axis-aligned bounding box covering all positioned nodes (including radii).
  final Rect bounds;

  /// Wall-clock duration spent computing the layout.
  final Duration computeTime;
}

/// Computes a ForceAtlas2 layout for [data] in a background [Isolate].
///
/// Only primitive typed arrays and scalars cross the isolate boundary, making
/// this safe for any Flutter UI objects attached to [GraphNode] or [GraphEdge].
Future<GraphLayoutResult> computeGraphLayout(
  GraphData data, {
  GraphLayoutConfig config = const GraphLayoutConfig(),
  Map<String, Offset>? initialPositions,
}) async {
  final stopwatch = Stopwatch()..start();

  if (data.nodes.isEmpty) {
    stopwatch.stop();
    return GraphLayoutResult(
      positions: const {},
      bounds: Rect.zero,
      computeTime: stopwatch.elapsed,
    );
  }

  final simulation = await GraphSimulation.createWarmInIsolate(
    data,
    config: config,
    initialPositions: initialPositions,
    warmUpIterations: config.iterations,
  );

  final positions = simulation.toPositionMap();
  final bounds = simulation.computeBounds();
  stopwatch.stop();

  return GraphLayoutResult(
    positions: positions,
    bounds: bounds,
    computeTime: stopwatch.elapsed,
  );
}
