import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'barnes_hut.dart';
import 'graph_data.dart';
import 'graph_layout.dart';

/// High-performance mutable typed-array **Gephi ForceAtlas2** physics engine
/// (Jacomy et al., PLOS ONE 2014) with $O(N \log N)$ Barnes-Hut quadtree
/// repulsion.
///
/// Runs the exact same first-order adaptive-speed ForceAtlas2 kernel both
/// off-thread inside [Isolate.run] for initial warm-up and live frame-by-frame
/// on a Flutter [Ticker] at 60+ FPS with zero per-step Dart heap allocations.
class GraphSimulation {
  GraphSimulation._({
    required this.nodeCount,
    required this.nodeIds,
    required this.idToIndex,
    required this.x,
    required this.y,
    required this.radii,
    required this.isHub,
    required this.degree,
    required GraphLayoutConfig config,
    required Int32List edgeSources,
    required Int32List edgeTargets,
    required Float64List edgeWeightFactor,
    required Float64List mass,
    required double meanMass,
    required Int32List adjOffsets,
    required Int32List adjNeighbors,
  })  : _config = config,
        _edgeSources = edgeSources,
        _edgeTargets = edgeTargets,
        _edgeWeightFactor = edgeWeightFactor,
        _mass = mass,
        _meanMass = meanMass,
        _adjOffsets = adjOffsets,
        _adjNeighbors = adjNeighbors,
        _fx = Float64List(nodeCount),
        _fy = Float64List(nodeCount),
        _prevFx = Float64List(nodeCount),
        _prevFy = Float64List(nodeCount),
        _swg = Float64List(nodeCount),
        _pinned = Uint8List(nodeCount),
        _isDragNeighbor = Uint8List(nodeCount),
        _quadtree = BarnesHutQuadtree(
          initialCapacity: nodeCount > 200 ? nodeCount * 3 : 64,
        );

  /// Minimum simulated annealing budget below which the simulation pauses.
  static const double alphaMin = 0.01;

  /// Per-frame exponential decay multiplier for the live wake budget.
  static const double alphaDecay = 0.968;

  /// Node count threshold above which Barnes-Hut $O(N \log N)$ quadtree
  /// repulsion is used instead of exact pairwise $O(N^2)$ repulsion.
  static const int barnesHutThreshold = 200;

  /// Consecutive settled frames (`maxDisp < _settledDispThreshold`) required
  /// before auto-sleeping when no nodes are pinned.
  static const int _settledFramesRequired = 12;

  /// Maximum normalized displacement (world px/frame) considered settled.
  static const double _settledDispThreshold = 0.35;

  /// Maximum per-node displacement cap (`ksMax` in Gephi ForceAtlas2).
  static const double _ksMax = 10.0;

  /// Radius in world pixels around a dragged node that responds smoothly
  /// during local dragging on a settled graph.
  static const double _localDragRadius = 480.0;

  /// Number of nodes in the simulation.
  final int nodeCount;

  /// Dense list of node IDs indexed `[0 .. nodeCount - 1]`.
  final List<String> nodeIds;

  /// Reverse lookup from node ID to dense array index.
  final Map<String, int> idToIndex;

  /// Mutable world-space X coordinates.
  final Float64List x;

  /// Mutable world-space Y coordinates.
  final Float64List y;

  /// Node visual radii in world units.
  final Float64List radii;

  /// Hub flags (`1` = hub, `0` = standard node).
  final Uint8List isHub;

  /// Undirected degree (number of incident edges) per node.
  final Int32List degree;

  /// Current ForceAtlas2 physics configuration.
  GraphLayoutConfig get config => _config;
  GraphLayoutConfig _config;

  /// Current wake/annealing budget (`1.0` = hot, `<= alphaMin` = asleep).
  double alpha = 1.0;

  final Int32List _edgeSources;
  final Int32List _edgeTargets;
  final Float64List _edgeWeightFactor;
  final Float64List _mass;
  final double _meanMass;

  // Undirected CSR adjacency list for O(degree) 1-hop drag neighbor lookup.
  final Int32List _adjOffsets;
  final Int32List _adjNeighbors;

  // Canonical first-order ForceAtlas2 force buffers (no vx/vy inertia!).
  final Float64List _fx;
  final Float64List _fy;
  final Float64List _prevFx;
  final Float64List _prevFy;
  final Float64List _swg;

  // Self-regulating adaptive speed state.
  double _speed = 1.0;
  double _speedEfficiency = 1.0;

  // Auto-sleep convergence & live iteration counter.
  int _settledFrames = 0;
  int _liveSteps = 0;

  // Pinning & smooth local dragging state.
  final Uint8List _pinned;
  final Uint8List _isDragNeighbor;
  int _pinnedCount = 0;
  bool _isLocalDrag = false;
  int _lastDraggedNode = -1;
  double _dragCenterX = 0.0;
  double _dragCenterY = 0.0;

  // Zero-allocation flat arena Barnes-Hut quadtree.
  final BarnesHutQuadtree _quadtree;

  /// Whether the simulation is actively stepping or has a pinned node being
  /// dragged. Returns `false` when converged or cooled so idle CPU is 0%,
  /// unless `config.maxLiveIterations == 0` (continuous live mode).
  bool get isActive =>
      nodeCount > 1 &&
      (_config.maxLiveIterations == 0 ||
          _pinnedCount > 0 ||
          (alpha > alphaMin &&
              _settledFrames < _settledFramesRequired &&
              _liveSteps < _config.maxLiveIterations));

  /// Constructs a ForceAtlas2 simulation from [data], optionally preserving
  /// existing [initialPositions] so incremental graph updates grow organically.
  factory GraphSimulation.fromGraphData(
    GraphData data, {
    GraphLayoutConfig config = const GraphLayoutConfig(),
    Map<String, Offset>? initialPositions,
  }) {
    final nodes = data.nodes;
    final nodeCount = nodes.length;

    final idToIndex = <String, int>{};
    final nodeIds = List<String>.filled(nodeCount, '');
    final isHub = Uint8List(nodeCount);
    final radii = Float64List(nodeCount);

    for (var i = 0; i < nodeCount; i++) {
      final node = nodes[i];
      idToIndex[node.id] = i;
      nodeIds[i] = node.id;
      isHub[i] = node.isHub ? 1 : 0;
      radii[i] = node.radius > 0 ? node.radius : 16.0;
    }

    final rawEdges = data.edges;
    final validSources = <int>[];
    final validTargets = <int>[];
    final validWeights = <double>[];

    for (var i = 0; i < rawEdges.length; i++) {
      final edge = rawEdges[i];
      final s = idToIndex[edge.sourceId];
      final t = idToIndex[edge.targetId];
      if (s != null && t != null && s != t) {
        validSources.add(s);
        validTargets.add(t);
        validWeights.add(edge.weight > 0 ? edge.weight : 1.0);
      }
    }

    final edgeSources = Int32List.fromList(validSources);
    final edgeTargets = Int32List.fromList(validTargets);
    final edgeCount = edgeSources.length;

    final degree = Int32List(nodeCount);
    final edgeWeightFactor = Float64List(edgeCount);
    for (var e = 0; e < edgeCount; e++) {
      degree[edgeSources[e]]++;
      degree[edgeTargets[e]]++;
      edgeWeightFactor[e] = math.log(1.0 + validWeights[e]);
    }

    // Sub-linear mass (1 + sqrt(degree)): keeps high-degree hubs anchored
    // at the center of their own 360° satellite bubbles instead of being
    // ejected to the outer rim like a comet tail.
    final mass = Float64List(nodeCount);
    var totalMass = 0.0;
    for (var i = 0; i < nodeCount; i++) {
      final m = 1.0 + math.sqrt(degree[i]);
      mass[i] = m;
      totalMass += m;
    }
    final meanMass = nodeCount > 0 ? totalMass / nodeCount : 1.0;

    // Build undirected CSR adjacency list for O(degree) 1-hop lookups.
    final adjOffsets = Int32List(nodeCount + 1);
    for (var i = 0; i < nodeCount; i++) {
      adjOffsets[i + 1] = adjOffsets[i] + degree[i];
    }
    final adjNeighbors = Int32List(edgeCount * 2);
    final writeCursor = Int32List.fromList(adjOffsets);
    for (var e = 0; e < edgeCount; e++) {
      final s = edgeSources[e];
      final t = edgeTargets[e];
      adjNeighbors[writeCursor[s]++] = t;
      adjNeighbors[writeCursor[t]++] = s;
    }

    final posX = Float64List(nodeCount);
    final posY = Float64List(nodeCount);

    _initializePositions(
      nodeCount: nodeCount,
      nodeIds: nodeIds,
      isHub: isHub,
      radii: radii,
      degree: degree,
      edgeSources: edgeSources,
      edgeTargets: edgeTargets,
      config: config,
      initialPositions: initialPositions,
      posX: posX,
      posY: posY,
    );

    return GraphSimulation._(
      nodeCount: nodeCount,
      nodeIds: nodeIds,
      idToIndex: idToIndex,
      x: posX,
      y: posY,
      radii: radii,
      isHub: isHub,
      degree: degree,
      config: config,
      edgeSources: edgeSources,
      edgeTargets: edgeTargets,
      edgeWeightFactor: edgeWeightFactor,
      mass: mass,
      meanMass: meanMass,
      adjOffsets: adjOffsets,
      adjNeighbors: adjNeighbors,
    );
  }

  /// Creates a [GraphSimulation] and runs [warmUpIterations] canonical
  /// ForceAtlas2 + Barnes-Hut iterations off-thread in an [Isolate], returning
  /// a ready-to-animate simulation.
  static Future<GraphSimulation> createWarmInIsolate(
    GraphData data, {
    GraphLayoutConfig config = const GraphLayoutConfig(),
    Map<String, Offset>? initialPositions,
    int? warmUpIterations,
    double postWarmUpAlpha = 0.06,
  }) async {
    final sim = GraphSimulation.fromGraphData(
      data,
      config: config,
      initialPositions: initialPositions,
    );

    final iters = warmUpIterations ?? config.iterations;
    if (sim.nodeCount <= 1 || iters <= 0) {
      sim._liveSteps = 0;
      sim.alpha = config.maxLiveIterations == 0 && sim.nodeCount > 1
          ? math.max(postWarmUpAlpha, 0.25)
          : postWarmUpAlpha;
      return sim;
    }

    // Copy primitive typed arrays so nothing non-sendable crosses the isolate.
    final initX = Float64List.fromList(sim.x);
    final initY = Float64List.fromList(sim.y);
    final isHub = Uint8List.fromList(sim.isHub);
    final radii = Float64List.fromList(sim.radii);
    final degree = Int32List.fromList(sim.degree);
    final edgeSources = Int32List.fromList(sim._edgeSources);
    final edgeTargets = Int32List.fromList(sim._edgeTargets);
    final edgeWeightFactor = Float64List.fromList(sim._edgeWeightFactor);
    final mass = Float64List.fromList(sim._mass);
    final meanMass = sim._meanMass;
    final nodeCount = sim.nodeCount;

    final scalingRatio = config.scalingRatio;
    final gravity = config.gravity;
    final strongGravityMode = config.strongGravityMode;
    final linLogMode = config.linLogMode;
    final dissuadeHubs = config.dissuadeHubs;
    final adjustSizes = config.adjustSizes;
    final jitterTolerance = config.jitterTolerance;
    final barnesHutTheta = config.barnesHutTheta;
    final nodePadding = config.nodePadding;

    final packed = await Isolate.run<Float64List>(() {
      return _runWarmUpKernel(
        nodeCount: nodeCount,
        posX: initX,
        posY: initY,
        isHub: isHub,
        radii: radii,
        degree: degree,
        edgeSources: edgeSources,
        edgeTargets: edgeTargets,
        edgeWeightFactor: edgeWeightFactor,
        mass: mass,
        meanMass: meanMass,
        iterations: iters,
        scalingRatio: scalingRatio,
        gravity: gravity,
        strongGravityMode: strongGravityMode,
        linLogMode: linLogMode,
        dissuadeHubs: dissuadeHubs,
        adjustSizes: adjustSizes,
        jitterTolerance: jitterTolerance,
        barnesHutTheta: barnesHutTheta,
        nodePadding: nodePadding,
      );
    });

    for (var i = 0; i < nodeCount; i++) {
      sim.x[i] = packed[i * 2];
      sim.y[i] = packed[i * 2 + 1];
    }
    sim._fx.fillRange(0, nodeCount, 0.0);
    sim._fy.fillRange(0, nodeCount, 0.0);
    sim._prevFx.fillRange(0, nodeCount, 0.0);
    sim._prevFy.fillRange(0, nodeCount, 0.0);
    sim._speed = 1.0;
    sim._speedEfficiency = 1.0;
    sim._settledFrames = 0;
    sim._liveSteps = 0;
    sim.alpha = config.maxLiveIterations == 0 && sim.nodeCount > 1
        ? math.max(postWarmUpAlpha, 0.25)
        : postWarmUpAlpha;
    return sim;
  }

  /// Updates the ForceAtlas2 [config] in-place without resetting node
  /// positions and gently wakes the simulation so live Inspector sliders
  /// smoothly re-layout the graph.
  void updateConfig(GraphLayoutConfig next) {
    _config = next;
    _isLocalDrag = false;
    _settledFrames = 0;
    _liveSteps = 0;
    _speed = 1.0;
    _speedEfficiency = 1.0;
    reheat(0.55);
  }

  /// Wakes the simulation up to at least [targetAlpha].
  void reheat([double targetAlpha = 0.28]) {
    _settledFrames = 0;
    _liveSteps = 0;
    if (targetAlpha > 0.20) {
      _isLocalDrag = false;
    }
    if (targetAlpha > alpha) {
      alpha = targetAlpha.clamp(0.0, 1.0);
    }
  }

  /// Pins node at [index] to [worldPos]. When invoked on a settled simulation,
  /// enters smooth local-drag mode so distant clusters stay 100% frozen while
  /// nodes within `480px` and 1-hop neighbors respond organically.
  void pinNode(int index, Offset worldPos) {
    if (index < 0 || index >= nodeCount) return;
    if (_pinned[index] == 0) {
      if (_pinnedCount == 0 && (!isActive || alpha <= 0.16)) {
        _isLocalDrag = true;
        _isDragNeighbor.fillRange(0, nodeCount, 0);
      }
      _pinned[index] = 1;
      _pinnedCount++;
      _markDragNeighbors(index);
    }
    _lastDraggedNode = index;
    _dragCenterX = worldPos.dx;
    _dragCenterY = worldPos.dy;
    x[index] = worldPos.dx;
    y[index] = worldPos.dy;
    _fx[index] = 0.0;
    _fy[index] = 0.0;
    _prevFx[index] = 0.0;
    _prevFy[index] = 0.0;
    _settledFrames = 0;
    if (alpha < 0.14) {
      alpha = 0.14;
    }
  }

  /// Releases a previously pinned node so ForceAtlas2 physics resumes acting
  /// on it.
  void unpinNode(int index) {
    if (index < 0 || index >= nodeCount) return;
    if (_pinned[index] == 1) {
      _pinned[index] = 0;
      _pinnedCount--;
      _settledFrames = 0;
    }
  }

  void _markDragNeighbors(int nodeIndex) {
    if (_adjOffsets.length <= nodeIndex + 1) return;
    final start = _adjOffsets[nodeIndex];
    final end = _adjOffsets[nodeIndex + 1];
    for (var k = start; k < end; k++) {
      _isDragNeighbor[_adjNeighbors[k]] = 1;
    }
  }

  /// Returns whether node [index] is currently pinned.
  bool isNodePinned(int index) {
    if (index < 0 || index >= nodeCount) return false;
    return _pinned[index] == 1;
  }

  /// Looks up the dense array index for [nodeId], or `null` if not found.
  int? indexOf(String nodeId) => idToIndex[nodeId];

  /// Returns the current world-space [Offset] of node [index].
  Offset positionOf(int index) => Offset(x[index], y[index]);

  /// Returns the current world-space [Offset] of [nodeId], or `null`.
  Offset? positionOfId(String nodeId) {
    final idx = idToIndex[nodeId];
    if (idx == null) return null;
    return Offset(x[idx], y[idx]);
  }

  /// Hit-tests [worldPoint] against all nodes, returning the closest node
  /// index within `radius + slop`, or `null` if no node was hit.
  int? hitTest(Offset worldPoint, {double slop = 10.0}) {
    final wx = worldPoint.dx;
    final wy = worldPoint.dy;
    int? bestIdx;
    var bestDistSq = double.infinity;

    for (var i = 0; i < nodeCount; i++) {
      final dx = x[i] - wx;
      final dy = y[i] - wy;
      final distSq = dx * dx + dy * dy;
      final hitR = radii[i] + slop;
      if (distSq <= hitR * hitR && distSq < bestDistSq) {
        bestDistSq = distSq;
        bestIdx = i;
      }
    }
    return bestIdx;
  }

  /// Advances the ForceAtlas2 simulation by one tick of duration [dt] seconds.
  ///
  /// [dt] is clamped to `[0.001, 0.033]` seconds and normalized against `1/60s`
  /// for frame-rate-independent motion across 60Hz–144Hz displays. Optional
  /// legacy parameters [collisionPasses] and [collisionPushFactor] are accepted
  /// for API compatibility; overlap prevention is handled natively by
  /// ForceAtlas2's `adjustSizes` repulsion.
  void step({
    double dt = 1.0 / 60.0,
    int collisionPasses = 1,
    double? collisionPushFactor,
  }) {
    if (nodeCount <= 1) {
      alpha = 0.0;
      return;
    }

    final clampedDt = dt.clamp(0.001, 0.033);
    final stepScale = clampedDt * 60.0;

    final scalingRatio = _config.scalingRatio;
    final gravity = _config.gravity;
    final strongGravityMode = _config.strongGravityMode;
    final linLogMode = _config.linLogMode;
    final dissuadeHubs = _config.dissuadeHubs;
    final adjustSizes = _config.adjustSizes;
    final jitterTolerance = _config.jitterTolerance;
    final barnesHutTheta = _config.barnesHutTheta;
    final nodePadding = _config.nodePadding;

    // 1. Shift current forces into prevFx/prevFy and zero accumulators.
    for (var i = 0; i < nodeCount; i++) {
      _prevFx[i] = _fx[i];
      _prevFy[i] = _fy[i];
      _fx[i] = 0.0;
      _fy[i] = 0.0;
    }

    // 2. Repulsion: Barnes-Hut O(N log N) when N > 200, exact pairwise when <= 200.
    if (nodeCount > barnesHutThreshold) {
      _quadtree.build(nodeCount, x, y, _mass);
      for (var i = 0; i < nodeCount; i++) {
        _quadtree.applyRepulsion(
          i,
          x[i],
          y[i],
          _mass[i],
          radii[i],
          barnesHutTheta,
          scalingRatio,
          adjustSizes,
          nodePadding,
          radii,
          _fx,
          _fy,
        );
      }
    } else {
      for (var i = 0; i < nodeCount; i++) {
        final xi = x[i];
        final yi = y[i];
        final mi = _mass[i];
        final ri = radii[i];
        final kMi = scalingRatio * mi;

        for (var j = i + 1; j < nodeCount; j++) {
          final dx = xi - x[j];
          final dy = yi - y[j];
          final distSq = dx * dx + dy * dy;
          final mj = _mass[j];

          double rfx;
          double rfy;
          if (adjustSizes) {
            final dist = math.sqrt(distSq);
            final dPrime = dist - (ri + radii[j] + nodePadding);
            if (dPrime > 0.0) {
              final factor = (kMi * mj) / (dPrime * dist);
              rfx = dx * factor;
              rfy = dy * factor;
            } else if (dist < 1e-6) {
              final angle =
                  ((i * 31 + j * 17) & 255) * (2.0 * math.pi / 256.0);
              final mag = 100.0 * kMi * mj;
              rfx = math.cos(angle) * mag;
              rfy = math.sin(angle) * mag;
            } else {
              final factor = (100.0 * kMi * mj) / dist;
              rfx = dx * factor;
              rfy = dy * factor;
            }
          } else {
            if (distSq < 1e-6) {
              final angle =
                  ((i * 31 + j * 17) & 255) * (2.0 * math.pi / 256.0);
              final mag = kMi * mj;
              rfx = math.cos(angle) * mag;
              rfy = math.sin(angle) * mag;
            } else {
              final factor = (kMi * mj) / distSq;
              rfx = dx * factor;
              rfy = dy * factor;
            }
          }

          _fx[i] += rfx;
          _fy[i] += rfy;
          _fx[j] -= rfx;
          _fy[j] -= rfy;
        }
      }
    }

    // 3. Attraction along edges (Linear or LinLog, optional Dissuade Hubs & Adjust Sizes).
    final edgeCount = _edgeSources.length;
    for (var e = 0; e < edgeCount; e++) {
      final s = _edgeSources[e];
      final t = _edgeTargets[e];
      final dx = x[t] - x[s];
      final dy = y[t] - y[s];
      final dist = math.sqrt(dx * dx + dy * dy);
      if (dist < 1e-6) continue;

      var w = _edgeWeightFactor[e];
      if (dissuadeHubs) {
        w *= _meanMass / _mass[s];
      }

      double factor;
      if (adjustSizes) {
        final dPrime = dist - (radii[s] + radii[t] + nodePadding);
        if (dPrime <= 0.0) continue;
        if (linLogMode) {
          factor = (w * math.log(1.0 + dPrime)) / dist;
        } else {
          factor = (w * dPrime) / dist;
        }
      } else {
        if (linLogMode) {
          factor = (w * math.log(1.0 + dist)) / dist;
        } else {
          factor = w;
        }
      }

      final afx = dx * factor;
      final afy = dy * factor;
      _fx[s] += afx;
      _fy[s] += afy;
      _fx[t] -= afx;
      _fy[t] -= afy;
    }

    // 4. Hub-only & isolated gravity: keeps disconnected hubs/components
    // centered without pulling 1-edged leaves away from their parent hubs.
    if (gravity > 0.0) {
      if (strongGravityMode) {
        final strongCoeff = gravity * 0.002;
        for (var i = 0; i < nodeCount; i++) {
          if (isHub[i] == 0 && degree[i] > 0) continue;
          final gFactor = strongCoeff * _mass[i];
          _fx[i] -= x[i] * gFactor;
          _fy[i] -= y[i] * gFactor;
        }
      } else {
        for (var i = 0; i < nodeCount; i++) {
          if (isHub[i] == 0 && degree[i] > 0) continue;
          final px = x[i];
          final py = y[i];
          final d0 = math.sqrt(px * px + py * py);
          if (d0 > 1e-6) {
            final gFactor = (gravity * _mass[i]) / d0;
            _fx[i] -= px * gFactor;
            _fy[i] -= py * gFactor;
          }
        }
      }
    }

    // 5. Self-regulating adaptive speed (Gephi ForceAtlas2).
    const dragRadiusSq = _localDragRadius * _localDragRadius;
    var totalSwinging = 0.0;
    var totalEffectiveTraction = 0.0;

    for (var i = 0; i < nodeCount; i++) {
      if (_pinned[i] == 1) {
        _swg[i] = 0.0;
        continue;
      }

      var localWeight = 1.0;
      if (_isLocalDrag) {
        localWeight = _localDragWeight(i, dragRadiusSq);
        if (localWeight <= 0.0) {
          _swg[i] = 0.0;
          continue;
        }
      }

      final fx = _fx[i];
      final fy = _fy[i];
      final pfx = _prevFx[i];
      final pfy = _prevFy[i];
      final swgX = fx - pfx;
      final swgY = fy - pfy;
      final swg = math.sqrt(swgX * swgX + swgY * swgY);
      _swg[i] = swg;

      final traX = fx + pfx;
      final traY = fy + pfy;
      final tra = 0.5 * math.sqrt(traX * traX + traY * traY);

      final weightedMass = _mass[i] * localWeight;
      totalSwinging += weightedMass * swg;
      totalEffectiveTraction += weightedMass * tra;
    }

    // Gephi scale-adaptive jitter tolerance.
    final scaledOptJt = 0.05 * math.sqrt(nodeCount);
    final jt = jitterTolerance * math.max(0.05, math.min(10.0, scaledOptJt));

    // Speed efficiency brake/accelerator.
    if (totalSwinging / (totalEffectiveTraction + 1e-9) > 2.0) {
      if (_speedEfficiency > 0.05) {
        _speedEfficiency *= 0.5;
      }
    }

    var targetSpeed = totalSwinging > 1e-9
        ? jt * _speedEfficiency * totalEffectiveTraction / totalSwinging
        : _speed * 1.5;

    final isContinuousLive = _config.maxLiveIterations == 0;
    if (totalSwinging > jt * totalEffectiveTraction) {
      if (_speedEfficiency > 0.05) {
        _speedEfficiency *= isContinuousLive ? 0.88 : 0.7;
      }
    } else if (_speed < 1000.0) {
      _speedEfficiency *= isContinuousLive ? 1.08 : 1.3;
    }
    _speedEfficiency = _speedEfficiency.clamp(0.05, 10.0);

    // Cap single-step speed rise (0.25 in continuous live mode, 0.5 otherwise).
    final maxRise = isContinuousLive ? 0.25 : 0.5;
    final maxNextSpeed = _speed * (1.0 + maxRise);
    if (targetSpeed > maxNextSpeed) {
      targetSpeed = maxNextSpeed;
    }
    _speed = targetSpeed.clamp(0.001, 1000.0);

    // 6. Apply first-order per-node ForceAtlas2 displacements.
    final baseSpeed = (adjustSizes ? 0.1 : 1.0) * _speed;
    var maxNormDisp = 0.0;

    for (var i = 0; i < nodeCount; i++) {
      if (_pinned[i] == 1) continue;

      var localWeight = 1.0;
      if (_isLocalDrag) {
        localWeight = _localDragWeight(i, dragRadiusSq);
        if (localWeight <= 0.0) continue;
      }

      final fx = _fx[i];
      final fy = _fy[i];
      final forceMag = math.sqrt(fx * fx + fy * fy);
      if (forceMag <= 1e-9) continue;

      final swg = _swg[i];
      final uncappedFactor = baseSpeed / (1.0 + math.sqrt(_speed * swg));
      final cappedFactor = _ksMax / forceMag;
      final factor =
          uncappedFactor < cappedFactor ? uncappedFactor : cappedFactor;

      final normDispX = fx * factor * localWeight;
      final normDispY = fy * factor * localWeight;
      final normDisp = math.sqrt(normDispX * normDispX + normDispY * normDispY);
      if (normDisp > maxNormDisp) {
        maxNormDisp = normDisp;
      }

      x[i] += normDispX * stepScale;
      y[i] += normDispY * stepScale;
    }

    // 7. Auto-sleep convergence, live iteration cap & gentle wake-budget decay.
    if (_config.maxLiveIterations == 0) {
      _settledFrames = 0;
      alpha = math.max(alpha, 0.25);
      return;
    }

    _liveSteps++;

    if (_pinnedCount == 0) {
      if (maxNormDisp < _settledDispThreshold) {
        _settledFrames++;
      } else {
        _settledFrames = 0;
      }

      final decay = stepScale == 1.0
          ? alphaDecay
          : math.pow(alphaDecay, stepScale).toDouble();
      alpha *= decay;

      if (_liveSteps >= _config.maxLiveIterations ||
          _settledFrames >= _settledFramesRequired ||
          alpha <= alphaMin) {
        alpha = 0.0;
        _isLocalDrag = false;
      }
    } else {
      _settledFrames = 0;
    }
  }

  /// Smooth radial falloff `1 - (d / R)^2` within [_localDragRadius] of the
  /// pinned node, plus 1-hop incident neighbors so connected edges follow
  /// smoothly while distant clusters remain 100% frozen.
  double _localDragWeight(int i, double dragRadiusSq) {
    final ddx = x[i] - _dragCenterX;
    final ddy = y[i] - _dragCenterY;
    final distSq = ddx * ddx + ddy * ddy;
    final isNeighbor = _isDragNeighbor[i] == 1 || i == _lastDraggedNode;

    if (distSq < dragRadiusSq) {
      final radial = 1.0 - distSq / dragRadiusSq;
      if (isNeighbor && radial < 0.35) return 0.35;
      return radial;
    }
    return isNeighbor ? 0.35 : 0.0;
  }

  /// Computes the tight axis-aligned bounding box covering all nodes (including radii).
  Rect computeBounds() {
    if (nodeCount == 0) return Rect.zero;
    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = double.negativeInfinity;
    var maxY = double.negativeInfinity;

    for (var i = 0; i < nodeCount; i++) {
      final px = x[i];
      final py = y[i];
      if (!px.isFinite || !py.isFinite) continue;
      final r = radii[i];
      if (px - r < minX) minX = px - r;
      if (py - r < minY) minY = py - r;
      if (px + r > maxX) maxX = px + r;
      if (py + r > maxY) maxY = py + r;
    }
    if (!minX.isFinite || !minY.isFinite) return Rect.zero;
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }

  /// Snapshots current coordinates into a `Map<String, Offset>`.
  Map<String, Offset> toPositionMap() {
    final map = <String, Offset>{};
    for (var i = 0; i < nodeCount; i++) {
      final px = x[i].isFinite ? x[i] : 0.0;
      final py = y[i].isFinite ? y[i] : 0.0;
      map[nodeIds[i]] = Offset(px, py);
    }
    return map;
  }

  /// Initializes positions either from [initialPositions] (spawning new nodes
  /// near their connected neighbors) or via a wide, non-overlapping inner hub
  /// ring + sector-aligned outer annulus so nodes smoothly collapse inward
  /// into clean clusters with zero initial overlap.
  static void _initializePositions({
    required int nodeCount,
    required List<String> nodeIds,
    required Uint8List isHub,
    required Float64List radii,
    required Int32List degree,
    required Int32List edgeSources,
    required Int32List edgeTargets,
    required GraphLayoutConfig config,
    required Map<String, Offset>? initialPositions,
    required Float64List posX,
    required Float64List posY,
  }) {
    if (nodeCount == 0) return;
    if (nodeCount == 1) {
      final existing = initialPositions?[nodeIds[0]];
      posX[0] = existing?.dx ?? 0.0;
      posY[0] = existing?.dy ?? 0.0;
      return;
    }

    const goldenAngle = 2.399963229728653; // pi * (3 - sqrt(5))
    final hubSpacing = config.hubSpacing;
    final idealEdgeLength = config.idealEdgeLength;

    // Incremental update path: preserve existing nodes & spawn newcomers near neighbors.
    if (initialPositions != null && initialPositions.isNotEmpty) {
      final hasPos = Uint8List(nodeCount);
      var existingCount = 0;
      var sumX = 0.0;
      var sumY = 0.0;
      var maxDistFromCenter = idealEdgeLength;

      for (var i = 0; i < nodeCount; i++) {
        final existing = initialPositions[nodeIds[i]];
        if (existing != null &&
            existing.dx.isFinite &&
            existing.dy.isFinite) {
          posX[i] = existing.dx;
          posY[i] = existing.dy;
          hasPos[i] = 1;
          existingCount++;
          sumX += existing.dx;
          sumY += existing.dy;
        }
      }

      if (existingCount > 0) {
        final centerX = sumX / existingCount;
        final centerY = sumY / existingCount;
        for (var i = 0; i < nodeCount; i++) {
          if (hasPos[i] == 1) {
            final d = math.sqrt(
              (posX[i] - centerX) * (posX[i] - centerX) +
                  (posY[i] - centerY) * (posY[i] - centerY),
            );
            if (d > maxDistFromCenter) maxDistFromCenter = d;
          }
        }

        final neighborSumX = Float64List(nodeCount);
        final neighborSumY = Float64List(nodeCount);
        final neighborCount = Int32List(nodeCount);
        final edgeCount = edgeSources.length;

        for (var e = 0; e < edgeCount; e++) {
          final s = edgeSources[e];
          final t = edgeTargets[e];
          if (hasPos[s] == 1 && hasPos[t] == 0) {
            neighborSumX[t] += posX[s];
            neighborSumY[t] += posY[s];
            neighborCount[t]++;
          } else if (hasPos[t] == 1 && hasPos[s] == 0) {
            neighborSumX[s] += posX[t];
            neighborSumY[s] += posY[t];
            neighborCount[s]++;
          }
        }

        var unplacedIdx = 0;
        for (var i = 0; i < nodeCount; i++) {
          if (hasPos[i] == 1) continue;
          final nc = neighborCount[i];
          if (nc > 0) {
            final cx = neighborSumX[i] / nc;
            final cy = neighborSumY[i] / nc;
            final angle = (i * goldenAngle) % (2.0 * math.pi);
            final spawnDist =
                radii[i] * 2.0 + config.nodePadding + idealEdgeLength * 0.45;
            posX[i] = cx + math.cos(angle) * spawnDist;
            posY[i] = cy + math.sin(angle) * spawnDist;
          } else {
            final angle = (unplacedIdx * goldenAngle) % (2.0 * math.pi);
            final r = maxDistFromCenter +
                idealEdgeLength * (0.8 + 0.25 * (unplacedIdx % 4));
            posX[i] = centerX + math.cos(angle) * r;
            posY[i] = centerY + math.sin(angle) * r;
            unplacedIdx++;
          }
        }
        return;
      }
    }

    // Fresh layout path: Wide, non-overlapping circle/annulus initialization.
    // Hubs sit on a generous inner ring while non-hub nodes start spread out on
    // a spacious outer annulus (grouped in angular sectors near their connected
    // hub(s)) with radial staggering so ZERO nodes overlap at frame 0.
    final hubIndices = <int>[];
    var maxNodeRadius = 0.0;
    for (var i = 0; i < nodeCount; i++) {
      if (isHub[i] == 1) {
        hubIndices.add(i);
      } else if (radii[i] > maxNodeRadius) {
        maxNodeRadius = radii[i];
      }
    }

    final hubCount = hubIndices.length;
    final hubAngles = Float64List(nodeCount);
    final hubRingR = hubCount <= 1
        ? 0.0
        : math.max(hubSpacing * 0.9, hubCount * 160.0 / (2.0 * math.pi));

    if (hubCount == 1) {
      posX[hubIndices[0]] = 0.0;
      posY[hubIndices[0]] = 0.0;
      hubAngles[hubIndices[0]] = 0.0;
    } else if (hubCount > 1) {
      for (var k = 0; k < hubCount; k++) {
        final idx = hubIndices[k];
        final angle = (2.0 * math.pi * k) / hubCount;
        hubAngles[idx] = angle;
        posX[idx] = math.cos(angle) * hubRingR;
        posY[idx] = math.sin(angle) * hubRingR;
      }
    }

    final connectedHubs = List<List<int>?>.filled(nodeCount, null);
    final edgeCount = edgeSources.length;

    for (var e = 0; e < edgeCount; e++) {
      final s = edgeSources[e];
      final t = edgeTargets[e];
      if (isHub[s] == 1 && isHub[t] == 0) {
        final list = connectedHubs[t] ??= <int>[];
        if (!list.contains(s)) list.add(s);
      } else if (isHub[t] == 1 && isHub[s] == 0) {
        final list = connectedHubs[s] ??= <int>[];
        if (!list.contains(t)) list.add(t);
      }
    }

    final hubSatellites = <int, List<int>>{
      for (final h in hubIndices) h: <int>[],
    };
    final bridgeNodes = <int>[];
    final unconnectedNodes = <int>[];

    for (var i = 0; i < nodeCount; i++) {
      if (isHub[i] == 1) continue;
      final hubs = connectedHubs[i];
      if (hubs != null && hubs.length == 1) {
        hubSatellites[hubs[0]]!.add(i);
      } else if (hubs != null && hubs.length >= 2) {
        bridgeNodes.add(i);
      } else {
        unconnectedNodes.add(i);
      }
    }

    final minSpacing =
        maxNodeRadius * 2.0 + math.max(config.nodePadding, 8.0) + 12.0;
    final outerBaseR = math.max(hubRingR + 600.0, math.sqrt(nodeCount) * 85.0);
    var nextRingR = outerBaseR;

    // 1. Place bridge nodes on the innermost band(s) of the outer annulus,
    // aligned with the angular corridor between their connected hubs.
    if (bridgeNodes.isNotEmpty) {
      final bridgeAngles = Float64List(bridgeNodes.length);
      for (var b = 0; b < bridgeNodes.length; b++) {
        final hubs = connectedHubs[bridgeNodes[b]]!;
        var vx = 0.0;
        var vy = 0.0;
        for (var h = 0; h < hubs.length; h++) {
          final a = hubAngles[hubs[h]];
          vx += math.cos(a);
          vy += math.sin(a);
        }
        double angle;
        if (vx * vx + vy * vy > 1e-6) {
          angle = math.atan2(vy, vx);
        } else {
          // Antipodal hubs (e.g., 2 hubs at 0 and pi): alternate top/bottom
          // perpendicular corridors so bridges split cleanly on both sides.
          final sign = b.isEven ? 1.0 : -1.0;
          angle = hubAngles[hubs[0]] + sign * (math.pi * 0.5);
        }
        if (angle < 0) angle += 2.0 * math.pi;
        bridgeAngles[b] = angle;
      }

      var remaining = List<int>.generate(bridgeNodes.length, (i) => i);
      var r = nextRingR;
      var maxUsedBridgeR = nextRingR;

      while (remaining.isNotEmpty) {
        final cap = math.max(
          1,
          (2.0 * math.pi * r / (minSpacing * 1.05)).floor(),
        );
        final used = Uint8List(cap);
        final nextRemaining = <int>[];
        final probeLimit = math.min(cap ~/ 2, 12);

        for (final b in remaining) {
          final desired =
              ((bridgeAngles[b] / (2.0 * math.pi)) * cap).round() % cap;
          var chosen = -1;
          if (used[desired] == 0) {
            chosen = desired;
          } else {
            for (var delta = 1; delta <= probeLimit; delta++) {
              final plus = (desired + delta) % cap;
              if (used[plus] == 0) {
                chosen = plus;
                break;
              }
              final minus = (desired - delta + cap) % cap;
              if (used[minus] == 0) {
                chosen = minus;
                break;
              }
            }
          }
          if (chosen != -1) {
            used[chosen] = 1;
            final angle = (2.0 * math.pi * chosen) / cap;
            final nodeIdx = bridgeNodes[b];
            posX[nodeIdx] = math.cos(angle) * r;
            posY[nodeIdx] = math.sin(angle) * r;
            maxUsedBridgeR = r;
          } else {
            nextRemaining.add(b);
          }
        }
        remaining = nextRemaining;
        r += minSpacing;
      }
      nextRingR = maxUsedBridgeR + minSpacing;
    }

    // 2. Place single-hub satellites in non-overlapping concentric arcs inside
    // their primary hub's angular sector.
    var maxUsedSatelliteR = nextRingR - minSpacing;
    if (hubCount > 0) {
      final sectorSpan = (2.0 * math.pi) / hubCount;
      for (var k = 0; k < hubCount; k++) {
        final hubIdx = hubIndices[k];
        final sats = hubSatellites[hubIdx]!;
        if (sats.isEmpty) continue;

        final hubAngle = hubAngles[hubIdx];
        var placed = 0;
        var layer = 0;

        while (placed < sats.length) {
          final r = nextRingR + layer * minSpacing;
          final rem = sats.length - placed;

          if (hubCount == 1) {
            final cap = math.max(
              1,
              (2.0 * math.pi * r / (minSpacing * 1.05)).floor(),
            );
            final countOnLayer = math.min(rem, cap);
            for (var j = 0; j < countOnLayer; j++) {
              final idx = sats[placed + j];
              final angle = hubAngle + (2.0 * math.pi * j) / countOnLayer;
              posX[idx] = math.cos(angle) * r;
              posY[idx] = math.sin(angle) * r;
            }
            placed += countOnLayer;
          } else {
            final marginAngle = (minSpacing * 1.05) / r;
            final usableSpan = math.max(0.0, sectorSpan - marginAngle);
            final cap = math.max(
              1,
              (usableSpan * r / (minSpacing * 1.05)).floor() + 1,
            );
            final countOnLayer = math.min(rem, cap);
            if (countOnLayer == 1) {
              final idx = sats[placed];
              posX[idx] = math.cos(hubAngle) * r;
              posY[idx] = math.sin(hubAngle) * r;
            } else {
              final startAngle = hubAngle - usableSpan * 0.5;
              final stepAngle = usableSpan / (countOnLayer - 1);
              for (var j = 0; j < countOnLayer; j++) {
                final idx = sats[placed + j];
                final angle = startAngle + j * stepAngle;
                posX[idx] = math.cos(angle) * r;
                posY[idx] = math.sin(angle) * r;
              }
            }
            placed += countOnLayer;
          }

          if (r > maxUsedSatelliteR) maxUsedSatelliteR = r;
          layer++;
        }
      }
    }

    if (maxUsedSatelliteR >= nextRingR) {
      nextRingR = maxUsedSatelliteR + minSpacing;
    }

    // 3. Place remaining unconnected nodes (or all nodes when hubCount == 0)
    // on spacious outer concentric rings with zero overlap.
    if (unconnectedNodes.isNotEmpty) {
      var placed = 0;
      var r = nextRingR;
      while (placed < unconnectedNodes.length) {
        final cap = math.max(
          1,
          (2.0 * math.pi * r / (minSpacing * 1.05)).floor(),
        );
        final rem = unconnectedNodes.length - placed;
        final countOnLayer = math.min(rem, cap);
        for (var j = 0; j < countOnLayer; j++) {
          final idx = unconnectedNodes[placed + j];
          final angle = (2.0 * math.pi * j) / countOnLayer;
          posX[idx] = math.cos(angle) * r;
          posY[idx] = math.sin(angle) * r;
        }
        placed += countOnLayer;
        r += minSpacing;
      }
    }
  }
}

/// Pure-Dart isolate kernel that runs [iterations] canonical ForceAtlas2 +
/// Barnes-Hut steps on primitive typed arrays and returns interleaved
/// `[x0, y0, x1, y1, ...]`.
Float64List _runWarmUpKernel({
  required int nodeCount,
  required Float64List posX,
  required Float64List posY,
  required Uint8List isHub,
  required Float64List radii,
  required Int32List degree,
  required Int32List edgeSources,
  required Int32List edgeTargets,
  required Float64List edgeWeightFactor,
  required Float64List mass,
  required double meanMass,
  required int iterations,
  required double scalingRatio,
  required double gravity,
  required bool strongGravityMode,
  required bool linLogMode,
  required bool dissuadeHubs,
  required bool adjustSizes,
  required double jitterTolerance,
  required double barnesHutTheta,
  required double nodePadding,
}) {
  final sim = GraphSimulation._(
    nodeCount: nodeCount,
    nodeIds: const [],
    idToIndex: const {},
    x: posX,
    y: posY,
    radii: radii,
    isHub: isHub,
    degree: degree,
    config: GraphLayoutConfig(
      scalingRatio: scalingRatio,
      gravity: gravity,
      strongGravityMode: strongGravityMode,
      linLogMode: linLogMode,
      dissuadeHubs: dissuadeHubs,
      adjustSizes: adjustSizes,
      jitterTolerance: jitterTolerance,
      barnesHutTheta: barnesHutTheta,
      nodePadding: nodePadding,
      iterations: iterations,
      maxLiveIterations: iterations > 0 ? iterations : 300,
    ),
    edgeSources: edgeSources,
    edgeTargets: edgeTargets,
    edgeWeightFactor: edgeWeightFactor,
    mass: mass,
    meanMass: meanMass,
    adjOffsets: Int32List(0),
    adjNeighbors: Int32List(0),
  );

  final clamped = iterations < 0 ? 0 : iterations;
  for (var iter = 0; iter < clamped; iter++) {
    sim.step();
    if (!sim.isActive) break;
  }

  final out = Float64List(nodeCount * 2);
  for (var i = 0; i < nodeCount; i++) {
    final px = sim.x[i];
    final py = sim.y[i];
    out[i * 2] = px.isFinite ? px : 0.0;
    out[i * 2 + 1] = py.isFinite ? py : 0.0;
  }
  return out;
}
