import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

import 'graph_analytics.dart';
import 'graph_data.dart';
import 'graph_simulation.dart';
import 'node_image_cache.dart';

/// Visual styling and Level-of-Detail (LOD) thresholds for [M3xGraphPainter].
class M3xGraphStyle {
  const M3xGraphStyle({
    this.edgeColor = const Color(0xFF8892A0),
    this.highlightColor = const Color(0xFF4F8CFF),
    this.nodeFillColor = const Color(0xFF2B3240),
    this.hubFillColor = const Color(0xFF3E5C9A),
    this.labelColor = const Color(0xFFF2F5F9),
    this.labelBackgroundColor = const Color(0xCC161B24),
    this.showArrows = true,
    this.lodAvatarScale = 0.55,
    this.lodHubLabelScale = 0.75,
    this.lodLabelScale = 1.15,
    this.lodArrowScale = 0.65,
    this.incomingEdgeColor = const Color(0xFF4FC3F7),
    this.outgoingEdgeColor = const Color(0xFFFFB74D),
    this.reciprocalEdgeColor = const Color(0xFF81C784),
    this.pathHighlightColor = const Color(0xFFFFD54F),
    this.colorEdgesByCommunity = true,
  });

  /// Default stroke color for undirected and directed edges.
  final Color edgeColor;

  /// Accent color for selected nodes, dragged halos, neighbor rings, and incident edges.
  final Color highlightColor;

  /// Default fill color for standard nodes.
  final Color nodeFillColor;

  /// Default fill color for hub nodes (`GraphNode.isHub == true`).
  final Color hubFillColor;

  /// Text color for node labels and fallback initials.
  final Color labelColor;

  /// Background pill color behind node labels.
  final Color labelBackgroundColor;

  /// Whether arrowheads are drawn on directed edges at mid/high zoom.
  final bool showArrows;

  /// Minimum zoom scale at which circular avatar sprites/initials render.
  final double lodAvatarScale;

  /// Minimum zoom scale at which hub labels (and selected-neighbor labels) render.
  /// Below this scale, only `selectedNodeId`, path nodes, and the actively dragged node show labels.
  final double lodHubLabelScale;

  /// Minimum zoom scale at which regular node labels render (with collision avoidance).
  final double lodLabelScale;

  /// Minimum zoom scale at which arrowheads render.
  final double lodArrowScale;

  /// Stroke color for incoming edges (upstream sources) when a node is selected.
  final Color incomingEdgeColor;

  /// Stroke color for outgoing edges (downstream amplifiers) when a node is selected.
  final Color outgoingEdgeColor;

  /// Stroke color for mutual/reciprocal edges when a node is selected.
  final Color reciprocalEdgeColor;

  /// Glow and stroke color for shortest-path highlighting.
  final Color pathHighlightColor;

  /// Whether unselected edges inherit their source node's community color when
  /// [M3xGraphPainter.nodeColors] is provided.
  final bool colorEdgesByCommunity;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is M3xGraphStyle &&
          runtimeType == other.runtimeType &&
          edgeColor == other.edgeColor &&
          highlightColor == other.highlightColor &&
          nodeFillColor == other.nodeFillColor &&
          hubFillColor == other.hubFillColor &&
          labelColor == other.labelColor &&
          labelBackgroundColor == other.labelBackgroundColor &&
          showArrows == other.showArrows &&
          lodAvatarScale == other.lodAvatarScale &&
          lodHubLabelScale == other.lodHubLabelScale &&
          lodLabelScale == other.lodLabelScale &&
          lodArrowScale == other.lodArrowScale &&
          incomingEdgeColor == other.incomingEdgeColor &&
          outgoingEdgeColor == other.outgoingEdgeColor &&
          reciprocalEdgeColor == other.reciprocalEdgeColor &&
          pathHighlightColor == other.pathHighlightColor &&
          colorEdgesByCommunity == other.colorEdgesByCommunity;

  @override
  int get hashCode => Object.hash(
        edgeColor,
        highlightColor,
        nodeFillColor,
        hubFillColor,
        labelColor,
        labelBackgroundColor,
        showArrows,
        lodAvatarScale,
        lodHubLabelScale,
        lodLabelScale,
        lodArrowScale,
        incomingEdgeColor,
        outgoingEdgeColor,
        reciprocalEdgeColor,
        pathHighlightColor,
        colorEdgesByCommunity,
      );
}

/// Internal per-color weight-bucketed path & raw-point batch for high-FPS GPU
/// edge rendering.
class _ColorEdgeBatch {
  _ColorEdgeBatch(this.color);

  final Color color;
  Path? lightPath;
  Path? mediumPath;
  Path? heavyPath;
  Path? lightArrowPath;
  Path? mediumArrowPath;
  Path? heavyArrowPath;
  List<double>? lightCoords;
  List<double>? mediumCoords;
  List<double>? heavyCoords;
}

/// Internal per-color radius-bucketed point batch for macro-zoom non-hub dots.
class _NodeDotBatch {
  _NodeDotBatch(this.color);

  final Color color;
  List<double>? smallCoords;
  double smallRadiusSum = 0.0;
  List<double>? mediumCoords;
  double mediumRadiusSum = 0.0;
  List<double>? largeCoords;
  double largeRadiusSum = 0.0;
}

/// Selection, shortest-path, and multi-node intersection lookup sets computed
/// once per paint/record pass.
class _HighlightContext {
  _HighlightContext({
    required this.hasSelection,
    required this.incomingNeighbors,
    required this.outgoingNeighbors,
    required this.reciprocalNeighbors,
    required this.hasPath,
    required this.pathNodeIds,
    required this.pathEdgeKeys,
    required this.hasIntersection,
    required this.intersectionAnchorIds,
    required this.intersectionCommonNodeIds,
    required this.intersectionEdgeKeys,
  });

  final bool hasSelection;
  final Set<String> incomingNeighbors;
  final Set<String> outgoingNeighbors;
  final Set<String> reciprocalNeighbors;
  final bool hasPath;
  final Set<String> pathNodeIds;
  final Set<String> pathEdgeKeys;
  final bool hasIntersection;
  final Set<String> intersectionAnchorIds;
  final Set<String> intersectionCommonNodeIds;
  final Set<String> intersectionEdgeKeys;

  bool isNeighbor(String nodeId) =>
      incomingNeighbors.contains(nodeId) ||
      outgoingNeighbors.contains(nodeId) ||
      reciprocalNeighbors.contains(nodeId);
}

/// GPU-accelerated [CustomPainter] for force-directed graphs with viewport
/// culling, `ui.Picture` static layer caching, zoom LOD, LRU-cached labels,
/// screen-space label collision avoidance, community & directional edge
/// coloring, shortest-path glow highlighting, exact center-to-rim arrowheads,
/// dragged-node glow, and selection focus.
class M3xGraphPainter extends CustomPainter {
  M3xGraphPainter({
    required this.data,
    this.positions = const {},
    this.simulation,
    required this.visibleWorldRect,
    required this.scale,
    this.canvasOffset = Offset.zero,
    this.style = const M3xGraphStyle(),
    this.imageCache,
    this.selectedNodeId,
    this.draggedNodeId,
    this.nodeColors,
    this.highlightedPath,
    this.highlightedIntersection,
    this.cachedStaticPicture,
    this.isSettled = false,
    this.repaintVersion = 0,
    super.repaint,
  });

  final GraphData data;
  final Map<String, Offset> positions;
  final GraphSimulation? simulation;
  final Rect visibleWorldRect;
  final double scale;
  final Offset canvasOffset;
  final M3xGraphStyle style;
  final NodeImageCache? imageCache;
  final String? selectedNodeId;
  final String? draggedNodeId;
  final Map<String, Color>? nodeColors;
  final GraphPathResult? highlightedPath;
  final GraphIntersectionResult? highlightedIntersection;
  final ui.Picture? cachedStaticPicture;
  final bool isSettled;
  final int repaintVersion;

  static const double _minAvatarScreenRadius = 10.0;
  static const double _minInitialScreenRadius = 13.0;
  static const double _minRegularLabelScreenRadius = 18.0;
  static const double _minArrowScale = 0.65;
  static const double _minArrowScreenLength = 24.0;
  static const int _maxLabelCacheEntries = 400;

  static final Map<String, TextPainter> _initialPainterCache =
      <String, TextPainter>{};

  static final LinkedHashMap<String, TextPainter> _labelPainterCache =
      LinkedHashMap<String, TextPainter>();

  static final List<List<double>> _coordListPool = <List<double>>[];

  static List<double> _acquireCoordList() =>
      _coordListPool.isNotEmpty ? _coordListPool.removeLast() : <double>[];

  static void _releaseCoordList(List<double> list) {
    list.clear();
    if (_coordListPool.length < 256) {
      _coordListPool.add(list);
    }
  }

  /// Maps a continuous zoom [scale] to a discrete LOD tier for
  /// `ui.Picture` static layer caching:
  /// - `-2`: `< 0.04` (ultra-far overview)
  /// - `-1`: `0.04 .. 0.12` (very far overview)
  /// - `0`: `0.12 .. 0.35` (far overview, anti-aliasing off on edges)
  /// - `1`: `0.35 .. 0.75` (mid-far, smooth edges, avatars on large hubs)
  /// - `2`: `0.75 .. 1.15` (mid-close, arrows & avatars enabled)
  /// - `3`: `>= 1.15` (close-up, full detail)
  static int lodTierForScale(double scale) {
    if (scale < 0.04) return -2;
    if (scale < 0.12) return -1;
    if (scale < 0.35) return 0;
    if (scale < 0.75) return 1;
    if (scale < 1.15) return 2;
    return 3;
  }

  /// Representative zoom scale used when recording a cached `ui.Picture`
  /// for the given discrete [tier].
  static double representativeScaleForLodTier(int tier) {
    switch (tier) {
      case -2:
        return 0.02;
      case -1:
        return 0.07;
      case 0:
        return 0.22;
      case 1:
        return 0.55;
      case 2:
        return 0.95;
      default:
        return 1.35;
    }
  }

  static Color _scaleAlpha(Color color, double factor) {
    return color.withValues(alpha: (color.a * factor).clamp(0.0, 1.0));
  }

  Offset? _positionForId(String id) {
    final sim = simulation;
    if (sim != null) {
      return sim.positionOfId(id);
    }
    return positions[id];
  }

  /// Records the entire world-space static base layer (edges + nodes + avatars +
  /// rings) into a [ui.Picture] for [canvasSize] at [scale] without viewport
  /// culling, so panning and zooming can replay it in a single GPU draw call.
  ui.Picture recordStaticPicture(Size canvasSize, double scale) {
    final recorder = ui.PictureRecorder();
    final recordCanvas = ui.Canvas(recorder, Offset.zero & canvasSize);

    if (data.nodes.isNotEmpty &&
        (simulation != null || positions.isNotEmpty)) {
      final sim = simulation;
      final nodeMap = _buildFallbackNodeMap(sim);
      final ctx = _buildHighlightContext(sim, nodeMap);
      final safeScale = scale.clamp(0.01, 24.0);

      recordCanvas.save();
      recordCanvas.translate(canvasOffset.dx, canvasOffset.dy);
      _paintStaticLayer(
        canvas: recordCanvas,
        sim: sim,
        nodeMap: nodeMap,
        ctx: ctx,
        cullRect: Rect.largest,
        safeScale: safeScale,
      );
      recordCanvas.restore();
    }

    return recorder.endRecording();
  }

  Map<String, GraphNode>? _buildFallbackNodeMap(GraphSimulation? sim) {
    if (sim != null) return null;
    final nodeMap = <String, GraphNode>{};
    for (final node in data.nodes) {
      nodeMap[node.id] = node;
    }
    return nodeMap;
  }

  _HighlightContext _buildHighlightContext(
    GraphSimulation? sim,
    Map<String, GraphNode>? nodeMap,
  ) {
    final hasSelection = selectedNodeId != null &&
        (sim != null
            ? sim.idToIndex.containsKey(selectedNodeId)
            : nodeMap!.containsKey(selectedNodeId));

    final incomingNeighbors = <String>{};
    final outgoingNeighbors = <String>{};
    final reciprocalNeighbors = <String>{};

    if (hasSelection) {
      final selId = selectedNodeId!;
      for (final edge in data.edges) {
        if (edge.sourceId == selId && edge.targetId != selId) {
          if (!edge.directed) {
            reciprocalNeighbors.add(edge.targetId);
          } else {
            outgoingNeighbors.add(edge.targetId);
          }
        } else if (edge.targetId == selId && edge.sourceId != selId) {
          if (!edge.directed) {
            reciprocalNeighbors.add(edge.sourceId);
          } else {
            incomingNeighbors.add(edge.sourceId);
          }
        }
      }
      // Promote any neighbor with both incoming and outgoing edges to reciprocal.
      if (incomingNeighbors.isNotEmpty && outgoingNeighbors.isNotEmpty) {
        for (final id in outgoingNeighbors) {
          if (incomingNeighbors.contains(id)) {
            reciprocalNeighbors.add(id);
          }
        }
      }
    }

    final path = highlightedPath;
    final hasPath = path != null && path.isFound;
    final pathNodeIds = hasPath ? path.nodeIds.toSet() : const <String>{};
    final pathEdgeKeys = hasPath ? path.edgeKeys : const <String>{};

    final intersection = highlightedIntersection;
    final hasIntersection =
        !hasPath && intersection != null && intersection.isActive;
    final intersectionAnchorIds =
        hasIntersection ? intersection.anchorIds : const <String>{};
    final intersectionCommonNodeIds =
        hasIntersection ? intersection.commonNodeIds : const <String>{};
    final intersectionEdgeKeys =
        hasIntersection ? intersection.edgeKeys : const <String>{};

    return _HighlightContext(
      hasSelection: hasSelection,
      incomingNeighbors: incomingNeighbors,
      outgoingNeighbors: outgoingNeighbors,
      reciprocalNeighbors: reciprocalNeighbors,
      hasPath: hasPath,
      pathNodeIds: pathNodeIds,
      pathEdgeKeys: pathEdgeKeys,
      hasIntersection: hasIntersection,
      intersectionAnchorIds: intersectionAnchorIds,
      intersectionCommonNodeIds: intersectionCommonNodeIds,
      intersectionEdgeKeys: intersectionEdgeKeys,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (data.nodes.isEmpty) return;
    final sim = simulation;
    if (sim == null && positions.isEmpty) return;

    final safeScale = scale.clamp(0.01, 24.0);
    final cullMargin = (64.0 / safeScale.clamp(0.2, 2.0)).clamp(32.0, 260.0);
    final cullRect = visibleWorldRect.inflate(cullMargin);

    final nodeMap = _buildFallbackNodeMap(sim);
    final ctx = _buildHighlightContext(sim, nodeMap);

    final cached = cachedStaticPicture;
    if (cached != null) {
      // Fast path: replay the entire settled base layer in ONE GPU call!
      canvas.drawPicture(cached);

      // Always run Pass 3 so hub labels remain legible even on far overviews.
      canvas.save();
      canvas.translate(canvasOffset.dx, canvasOffset.dy);
      _paintLabelsPass(
        canvas: canvas,
        sim: sim,
        ctx: ctx,
        cullRect: cullRect,
        safeScale: safeScale,
      );
      canvas.restore();
      return;
    }

    canvas.save();
    canvas.translate(canvasOffset.dx, canvasOffset.dy);

    _paintStaticLayer(
      canvas: canvas,
      sim: sim,
      nodeMap: nodeMap,
      ctx: ctx,
      cullRect: cullRect,
      safeScale: safeScale,
    );

    _paintLabelsPass(
      canvas: canvas,
      sim: sim,
      ctx: ctx,
      cullRect: cullRect,
      safeScale: safeScale,
    );

    canvas.restore();
  }

  void _paintStaticLayer({
    required Canvas canvas,
    required GraphSimulation? sim,
    required Map<String, GraphNode>? nodeMap,
    required _HighlightContext ctx,
    required Rect cullRect,
    required double safeScale,
  }) {
    final effectiveArrowScale = math.max(style.lodArrowScale, _minArrowScale);
    final showArrowsAtZoom = style.showArrows && safeScale >= effectiveArrowScale;
    final useCommunityEdgeColor =
        nodeColors != null && style.colorEdgesByCommunity;
    final hasDimming = ctx.hasSelection || ctx.hasPath || ctx.hasIntersection;
    final useRawEdgeFastPath = !showArrowsAtZoom && !hasDimming;

    // -------------------------------------------------------------------------
    // Pass 1: Batched Edges (grouped by color & weight bucket, plus incident
    // directional edges, intersection edges, and shortest-path glow edges on top)
    // -------------------------------------------------------------------------
    final edgePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = safeScale >= 0.35;

    final arrowPaint = Paint()
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    final colorBatches = <int, _ColorEdgeBatch>{};
    final highlightedEdges = <GraphEdge>[];
    final customColorEdges = <GraphEdge>[];
    final intersectionEdges = <GraphEdge>[];
    final pathEdges = <GraphEdge>[];

    final arrowLen = (7.0 / safeScale.clamp(0.4, 2.0)).clamp(4.0, 12.0);
    final arrowHalfWidth = arrowLen * 0.44;
    final arrowLineTrim = arrowLen * 0.65;

    final hasFocus = ctx.hasSelection || draggedNodeId != null;

    for (final edge in data.edges) {
      if (ctx.hasPath &&
          ctx.pathEdgeKeys.contains('${edge.sourceId}->${edge.targetId}')) {
        pathEdges.add(edge);
        continue;
      }

      if (ctx.hasIntersection &&
          ctx.intersectionEdgeKeys
              .contains('${edge.sourceId}->${edge.targetId}')) {
        intersectionEdges.add(edge);
        continue;
      }

      if (hasFocus) {
        final isIncident = (!ctx.hasIntersection &&
                ctx.hasSelection &&
                (edge.sourceId == selectedNodeId ||
                    edge.targetId == selectedNodeId)) ||
            (draggedNodeId != null &&
                (edge.sourceId == draggedNodeId ||
                    edge.targetId == draggedNodeId));
        if (isIncident) {
          highlightedEdges.add(edge);
          continue;
        }
      }

      if (edge.color != null) {
        customColorEdges.add(edge);
        continue;
      }

      double x1;
      double y1;
      double r1;
      double x2;
      double y2;
      double r2;

      if (sim != null) {
        final sIdx = sim.idToIndex[edge.sourceId];
        final tIdx = sim.idToIndex[edge.targetId];
        if (sIdx == null || tIdx == null) continue;
        x1 = sim.x[sIdx];
        y1 = sim.y[sIdx];
        r1 = sim.radii[sIdx];
        x2 = sim.x[tIdx];
        y2 = sim.y[tIdx];
        r2 = sim.radii[tIdx];
      } else {
        final p1 = positions[edge.sourceId];
        final p2 = positions[edge.targetId];
        if (p1 == null || p2 == null) continue;
        x1 = p1.dx;
        y1 = p1.dy;
        r1 = nodeMap![edge.sourceId]?.radius ?? 16.0;
        x2 = p2.dx;
        y2 = p2.dy;
        r2 = nodeMap[edge.targetId]?.radius ?? 16.0;
      }

      // Fast AABB viewport cull.
      if (cullRect != Rect.largest) {
        final minX = x1 < x2 ? x1 : x2;
        final maxX = x1 > x2 ? x1 : x2;
        final minY = y1 < y2 ? y1 : y2;
        final maxY = y1 > y2 ? y1 : y2;
        if (maxX < cullRect.left ||
            minX > cullRect.right ||
            maxY < cullRect.top ||
            minY > cullRect.bottom) {
          continue;
        }
      }

      final dx = x2 - x1;
      final dy = y2 - y1;
      final dist = math.sqrt(dx * dx + dy * dy);
      final minGap = r1 + r2 + 2.0;
      if (dist <= minGap) continue;

      final invDist = 1.0 / dist;
      final dirX = dx * invDist;
      final dirY = dy * invDist;
      final startX = x1 + dirX * (r1 + 1.5);
      final startY = y1 + dirY * (r1 + 1.5);
      final endX = x2 - dirX * (r2 + 1.5);
      final endY = y2 - dirY * (r2 + 1.5);
      final visibleEdgeLen = dist - r1 - r2 - 3.0;

      final edgeBaseColor = useCommunityEdgeColor
          ? (nodeColors![edge.sourceId] ?? style.edgeColor)
          : style.edgeColor;
      final colorKey = edgeBaseColor.toARGB32();
      final batch = colorBatches.putIfAbsent(
        colorKey,
        () => _ColorEdgeBatch(edgeBaseColor),
      );

      final w = edge.weight > 0 ? edge.weight : 1.0;
      if (useRawEdgeFastPath) {
        final List<double> targetCoords;
        if (w <= 1.5) {
          targetCoords = batch.lightCoords ??= _acquireCoordList();
        } else if (w <= 4.0) {
          targetCoords = batch.mediumCoords ??= _acquireCoordList();
        } else {
          targetCoords = batch.heavyCoords ??= _acquireCoordList();
        }
        targetCoords
          ..add(startX)
          ..add(startY)
          ..add(endX)
          ..add(endY);
        continue;
      }

      final int bucket;
      final Path targetPath;
      if (w <= 1.5) {
        bucket = 0;
        targetPath = batch.lightPath ??= Path();
      } else if (w <= 4.0) {
        bucket = 1;
        targetPath = batch.mediumPath ??= Path();
      } else {
        bucket = 2;
        targetPath = batch.heavyPath ??= Path();
      }

      final drawArrow = showArrowsAtZoom &&
          edge.directed &&
          (visibleEdgeLen * safeScale) >= _minArrowScreenLength;

      if (drawArrow) {
        final lineEndX = endX - dirX * arrowLineTrim;
        final lineEndY = endY - dirY * arrowLineTrim;
        targetPath
          ..moveTo(startX, startY)
          ..lineTo(lineEndX, lineEndY);

        final perpX = -dirY * arrowHalfWidth;
        final perpY = dirX * arrowHalfWidth;
        final baseX = endX - dirX * arrowLen;
        final baseY = endY - dirY * arrowLen;

        final Path targetArrowPath;
        if (bucket == 0) {
          targetArrowPath = batch.lightArrowPath ??= Path();
        } else if (bucket == 1) {
          targetArrowPath = batch.mediumArrowPath ??= Path();
        } else {
          targetArrowPath = batch.heavyArrowPath ??= Path();
        }
        targetArrowPath
          ..moveTo(endX, endY)
          ..lineTo(baseX + perpX, baseY + perpY)
          ..lineTo(baseX - perpX, baseY - perpY)
          ..close();
      } else {
        targetPath
          ..moveTo(startX, startY)
          ..lineTo(endX, endY);
      }
    }

    // Draw batched edge paths (3 buckets per distinct community color).
    final isZoomedOut = safeScale < effectiveArrowScale;
    final double lightAlpha;
    final double mediumAlpha;
    final double heavyAlpha;
    if (ctx.hasIntersection) {
      lightAlpha = (isZoomedOut ? 0.28 : 0.42) * 0.08;
      mediumAlpha = (isZoomedOut ? 0.38 : 0.54) * 0.08;
      heavyAlpha = (isZoomedOut ? 0.50 : 0.68) * 0.08;
    } else if (hasDimming) {
      lightAlpha = 0.065;
      mediumAlpha = 0.08;
      heavyAlpha = 0.10;
    } else {
      lightAlpha = isZoomedOut ? 0.28 : 0.42;
      mediumAlpha = isZoomedOut ? 0.38 : 0.54;
      heavyAlpha = isZoomedOut ? 0.50 : 0.68;
    }

    if (useRawEdgeFastPath) {
      for (final batch in colorBatches.values) {
        final light = batch.lightCoords;
        if (light != null && light.isNotEmpty) {
          edgePaint
            ..color = _scaleAlpha(batch.color, lightAlpha)
            ..strokeWidth = 1.1;
          canvas.drawRawPoints(
            ui.PointMode.lines,
            Float32List.fromList(light),
            edgePaint,
          );
          _releaseCoordList(light);
        }
        final medium = batch.mediumCoords;
        if (medium != null && medium.isNotEmpty) {
          edgePaint
            ..color = _scaleAlpha(batch.color, mediumAlpha)
            ..strokeWidth = 1.7;
          canvas.drawRawPoints(
            ui.PointMode.lines,
            Float32List.fromList(medium),
            edgePaint,
          );
          _releaseCoordList(medium);
        }
        final heavy = batch.heavyCoords;
        if (heavy != null && heavy.isNotEmpty) {
          edgePaint
            ..color = _scaleAlpha(batch.color, heavyAlpha)
            ..strokeWidth = 2.4;
          canvas.drawRawPoints(
            ui.PointMode.lines,
            Float32List.fromList(heavy),
            edgePaint,
          );
          _releaseCoordList(heavy);
        }
      }
    } else {
      for (final batch in colorBatches.values) {
        if (batch.lightPath != null) {
          final c = _scaleAlpha(batch.color, lightAlpha);
          edgePaint
            ..color = c
            ..strokeWidth = 1.1;
          canvas.drawPath(batch.lightPath!, edgePaint);
          if (batch.lightArrowPath != null) {
            arrowPaint.color = c;
            canvas.drawPath(batch.lightArrowPath!, arrowPaint);
          }
        }
        if (batch.mediumPath != null) {
          final c = _scaleAlpha(batch.color, mediumAlpha);
          edgePaint
            ..color = c
            ..strokeWidth = 1.7;
          canvas.drawPath(batch.mediumPath!, edgePaint);
          if (batch.mediumArrowPath != null) {
            arrowPaint.color = c;
            canvas.drawPath(batch.mediumArrowPath!, arrowPaint);
          }
        }
        if (batch.heavyPath != null) {
          final c = _scaleAlpha(batch.color, heavyAlpha);
          edgePaint
            ..color = c
            ..strokeWidth = 2.4;
          canvas.drawPath(batch.heavyPath!, edgePaint);
          if (batch.heavyArrowPath != null) {
            arrowPaint.color = c;
            canvas.drawPath(batch.heavyArrowPath!, arrowPaint);
          }
        }
      }
    }

    for (final edge in customColorEdges) {
      _paintEdge(
        canvas: canvas,
        edge: edge,
        sim: sim,
        nodeMap: nodeMap,
        cullRect: cullRect,
        safeScale: safeScale,
        showArrows: showArrowsAtZoom,
        dimmed: hasDimming,
        highlighted: false,
        edgePaint: edgePaint,
        arrowPaint: arrowPaint,
      );
    }

    for (final edge in highlightedEdges) {
      final directionalColor = _resolveIncidentEdgeColor(edge, ctx);
      _paintEdge(
        canvas: canvas,
        edge: edge,
        sim: sim,
        nodeMap: nodeMap,
        cullRect: cullRect,
        safeScale: safeScale,
        showArrows: showArrowsAtZoom,
        dimmed: false,
        highlighted: true,
        overrideColor: directionalColor,
        edgePaint: edgePaint,
        arrowPaint: arrowPaint,
      );
    }

    for (final edge in intersectionEdges) {
      final isDirectAnchorEdge =
          ctx.intersectionAnchorIds.contains(edge.sourceId) &&
              ctx.intersectionAnchorIds.contains(edge.targetId);
      _paintIntersectionEdge(
        canvas: canvas,
        edge: edge,
        sim: sim,
        nodeMap: nodeMap,
        cullRect: cullRect,
        safeScale: safeScale,
        showArrows: showArrowsAtZoom,
        color: isDirectAnchorEdge
            ? style.reciprocalEdgeColor
            : style.pathHighlightColor,
        edgePaint: edgePaint,
        arrowPaint: arrowPaint,
      );
    }

    for (final edge in pathEdges) {
      _paintPathEdge(
        canvas: canvas,
        edge: edge,
        sim: sim,
        nodeMap: nodeMap,
        cullRect: cullRect,
        safeScale: safeScale,
        showArrows: showArrowsAtZoom,
        edgePaint: edgePaint,
        arrowPaint: arrowPaint,
      );
    }

    // -------------------------------------------------------------------------
    // Pass 2: Nodes (culled to cullRect; macro-zoom non-hub dots batched via
    // drawRawPoints(PointMode.points), hubs/highlighted/zoomed-in nodes on
    // exact drawCircle + ImageShader path)
    // -------------------------------------------------------------------------
    final nodeFillPaint = Paint()
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    final pointPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;

    final avatarPaint = Paint()
      ..style = PaintingStyle.fill
      ..filterQuality = FilterQuality.low
      ..isAntiAlias = true;

    final shaderMatrix = Float64List(16)
      ..[10] = 1.0
      ..[15] = 1.0;

    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..isAntiAlias = true;

    final nodeList = data.nodes;
    final dotBatches = <int, _NodeDotBatch>{};
    final detailedNodeIndices = <int>[];

    for (var i = 0; i < nodeList.length; i++) {
      final node = nodeList[i];
      final pos = sim != null && i < sim.nodeCount && sim.nodeIds[i] == node.id
          ? Offset(sim.x[i], sim.y[i])
          : _positionForId(node.id);
      if (pos == null) continue;
      final r = node.radius;
      final double minWorldR = (node.isHub ? 10.0 : 2.8) / safeScale;
      final double drawR = math.max(r, minWorldR);

      // Viewport culling check.
      if (cullRect != Rect.largest &&
          (pos.dx + drawR < cullRect.left ||
              pos.dx - drawR > cullRect.right ||
              pos.dy + drawR < cullRect.top ||
              pos.dy - drawR > cullRect.bottom)) {
        continue;
      }

      final double screenRadius = drawR * safeScale;
      final isDragged = draggedNodeId != null && node.id == draggedNodeId;
      final isSelected = ctx.hasSelection && node.id == selectedNodeId;
      final isNeighbor = ctx.hasSelection && ctx.isNeighbor(node.id);
      final isOnPath = ctx.hasPath && ctx.pathNodeIds.contains(node.id);
      final isIntersectionAnchor =
          ctx.hasIntersection && ctx.intersectionAnchorIds.contains(node.id);
      final isIntersectionCommon = ctx.hasIntersection &&
          ctx.intersectionCommonNodeIds.contains(node.id);

      final isPlainMacroDot = !node.isHub &&
          screenRadius < _minAvatarScreenRadius &&
          !isDragged &&
          !isSelected &&
          !isNeighbor &&
          !isOnPath &&
          !isIntersectionAnchor &&
          !isIntersectionCommon;

      if (isPlainMacroDot) {
        final isDimmed = ctx.hasPath || ctx.hasIntersection || ctx.hasSelection;
        final alphaFactor =
            isDimmed ? (ctx.hasIntersection ? 0.14 : 0.16) : 1.0;
        final baseColor =
            node.color ?? nodeColors?[node.id] ?? style.nodeFillColor;
        final resolvedColor = _scaleAlpha(baseColor, alphaFactor);
        final batch = dotBatches.putIfAbsent(
          resolvedColor.toARGB32(),
          () => _NodeDotBatch(resolvedColor),
        );

        // Quantize into 3 clean size tiers (small / medium / large) so
        // subscriber-count sizing is preserved while batching into 1 GPU call.
        if (screenRadius < 4.5) {
          (batch.smallCoords ??= _acquireCoordList())
            ..add(pos.dx)
            ..add(pos.dy);
          batch.smallRadiusSum += drawR;
        } else if (screenRadius < 7.0) {
          (batch.mediumCoords ??= _acquireCoordList())
            ..add(pos.dx)
            ..add(pos.dy);
          batch.mediumRadiusSum += drawR;
        } else {
          (batch.largeCoords ??= _acquireCoordList())
            ..add(pos.dx)
            ..add(pos.dy);
          batch.largeRadiusSum += drawR;
        }
        continue;
      }

      detailedNodeIndices.add(i);
    }

    // Flush batched plain macro-zoom non-hub dots underneath hubs & highlights.
    for (final batch in dotBatches.values) {
      final small = batch.smallCoords;
      if (small != null && small.isNotEmpty) {
        final count = small.length >> 1;
        pointPaint
          ..color = batch.color
          ..strokeWidth = (batch.smallRadiusSum / count) * 2.0;
        canvas.drawRawPoints(
          ui.PointMode.points,
          Float32List.fromList(small),
          pointPaint,
        );
        _releaseCoordList(small);
      }
      final medium = batch.mediumCoords;
      if (medium != null && medium.isNotEmpty) {
        final count = medium.length >> 1;
        pointPaint
          ..color = batch.color
          ..strokeWidth = (batch.mediumRadiusSum / count) * 2.0;
        canvas.drawRawPoints(
          ui.PointMode.points,
          Float32List.fromList(medium),
          pointPaint,
        );
        _releaseCoordList(medium);
      }
      final large = batch.largeCoords;
      if (large != null && large.isNotEmpty) {
        final count = large.length >> 1;
        pointPaint
          ..color = batch.color
          ..strokeWidth = (batch.largeRadiusSum / count) * 2.0;
        canvas.drawRawPoints(
          ui.PointMode.points,
          Float32List.fromList(large),
          pointPaint,
        );
        _releaseCoordList(large);
      }
    }

    // Draw hubs, highlighted/selected/dragged nodes, and zoomed-in avatar nodes
    // on the exact drawCircle / ImageShader path.
    for (var d = 0; d < detailedNodeIndices.length; d++) {
      final i = detailedNodeIndices[d];
      final node = nodeList[i];
      final pos = sim != null && i < sim.nodeCount && sim.nodeIds[i] == node.id
          ? Offset(sim.x[i], sim.y[i])
          : _positionForId(node.id);
      if (pos == null) continue;
      final r = node.radius;
      final double minWorldR = (node.isHub ? 10.0 : 2.8) / safeScale;
      final double drawR = math.max(r, minWorldR);

      final double screenRadius = drawR * safeScale;
      final isDragged = draggedNodeId != null && node.id == draggedNodeId;
      final isSelected = ctx.hasSelection && node.id == selectedNodeId;
      final isNeighbor = ctx.hasSelection && ctx.isNeighbor(node.id);
      final isOnPath = ctx.hasPath && ctx.pathNodeIds.contains(node.id);
      final isIntersectionAnchor =
          ctx.hasIntersection && ctx.intersectionAnchorIds.contains(node.id);
      final isIntersectionCommon = ctx.hasIntersection &&
          ctx.intersectionCommonNodeIds.contains(node.id);

      final bool isDimmed;
      if (ctx.hasPath) {
        isDimmed = !isOnPath && !isSelected && !isDragged;
      } else if (ctx.hasIntersection) {
        isDimmed = !isIntersectionAnchor && !isIntersectionCommon && !isDragged;
      } else if (ctx.hasSelection) {
        isDimmed = !isSelected && !isNeighbor && !isDragged;
      } else {
        isDimmed = false;
      }
      final alphaFactor = isDimmed ? (ctx.hasIntersection ? 0.14 : 0.16) : 1.0;

      // Expressive glowing halo ring for shortest-path or common-neighbor nodes.
      if ((isOnPath || isIntersectionCommon) && !isDragged) {
        final glowPad = (7.0 / safeScale.clamp(0.5, 2.2)).clamp(3.5, 13.0);
        final pathGlowPaint = Paint()
          ..style = PaintingStyle.fill
          ..color = _scaleAlpha(style.pathHighlightColor, 0.24)
          ..isAntiAlias = true;
        canvas.drawCircle(pos, drawR + glowPad, pathGlowPaint);
      } else if (isIntersectionAnchor && !isDragged) {
        final glowPad = (7.5 / safeScale.clamp(0.5, 2.2)).clamp(3.8, 14.0);
        final anchorGlowPaint = Paint()
          ..style = PaintingStyle.fill
          ..color = _scaleAlpha(style.highlightColor, 0.22)
          ..isAntiAlias = true;
        canvas.drawCircle(pos, drawR + glowPad, anchorGlowPaint);
      }

      // Expressive glowing halo ring for the actively dragged node.
      if (isDragged) {
        final glowPad = (10.0 / safeScale.clamp(0.5, 2.2)).clamp(5.0, 18.0);
        final outerGlowPaint = Paint()
          ..style = PaintingStyle.fill
          ..color = _scaleAlpha(style.highlightColor, 0.22)
          ..isAntiAlias = true;
        canvas.drawCircle(pos, drawR + glowPad, outerGlowPaint);

        final midHaloPaint = Paint()
          ..style = PaintingStyle.stroke
          ..color = _scaleAlpha(style.highlightColor, 0.52)
          ..strokeWidth = (4.0 / safeScale.clamp(0.5, 2.2)).clamp(2.2, 6.5)
          ..isAntiAlias = true;
        canvas.drawCircle(pos, drawR + glowPad * 0.55, midHaloPaint);
      }

      final baseColor = node.color ??
          nodeColors?[node.id] ??
          (node.isHub ? style.hubFillColor : style.nodeFillColor);
      nodeFillPaint.color = _scaleAlpha(baseColor, alphaFactor);

      // Draw base node disc.
      canvas.drawCircle(pos, drawR, nodeFillPaint);

      // Zoomed-in LOD: ImageShader circular avatar (zero clipPath, zero cache
      // thrashing) or cached fallback initial letter.
      if (screenRadius >= _minAvatarScreenRadius) {
        ui.Image? avatar;
        final imgPath = node.imagePath;
        if (imgPath != null && imgPath.isNotEmpty && imageCache != null) {
          avatar = imageCache!.getImage(imgPath, pin: node.isHub);
        }

        if (avatar != null) {
          final imgW = avatar.width.toDouble();
          final imgH = avatar.height.toDouble();
          if (imgW > 0 && imgH > 0) {
            final coverScale =
                math.max((2.0 * drawR) / imgW, (2.0 * drawR) / imgH);
            shaderMatrix[0] = coverScale;
            shaderMatrix[5] = coverScale;
            shaderMatrix[12] = pos.dx - imgW * coverScale * 0.5;
            shaderMatrix[13] = pos.dy - imgH * coverScale * 0.5;

            avatarPaint
              ..shader = ui.ImageShader(
                avatar,
                TileMode.clamp,
                TileMode.clamp,
                shaderMatrix,
              )
              ..color = isDimmed
                  ? const Color(0x29FFFFFF)
                  : const Color(0xFFFFFFFF);
            canvas.drawCircle(pos, drawR, avatarPaint);
          }
        } else if (screenRadius >= _minInitialScreenRadius &&
            node.label.isNotEmpty) {
          _paintInitial(
            canvas: canvas,
            center: pos,
            radius: drawR,
            label: node.label,
            alphaFactor: alphaFactor,
          );
        }
      }

      // Crisp border ring for path, intersection, dragged, selected, neighbor,
      // or hub nodes.
      if (isOnPath) {
        ringPaint
          ..color = style.pathHighlightColor
          ..strokeWidth = (3.0 / safeScale.clamp(0.5, 2.0)).clamp(1.8, 5.0);
        canvas.drawCircle(pos, drawR + ringPaint.strokeWidth * 0.6, ringPaint);
      } else if (isIntersectionAnchor) {
        ringPaint
          ..color = style.highlightColor
          ..strokeWidth = (3.2 / safeScale.clamp(0.5, 2.0)).clamp(2.0, 5.2);
        canvas.drawCircle(pos, drawR + ringPaint.strokeWidth * 0.6, ringPaint);
      } else if (isIntersectionCommon) {
        ringPaint
          ..color = style.pathHighlightColor
          ..strokeWidth = (3.0 / safeScale.clamp(0.5, 2.0)).clamp(1.8, 5.0);
        canvas.drawCircle(pos, drawR + ringPaint.strokeWidth * 0.6, ringPaint);
      } else if (isDragged || isSelected) {
        ringPaint
          ..color = style.highlightColor
          ..strokeWidth = (3.0 / safeScale.clamp(0.5, 2.0)).clamp(1.8, 5.0);
        canvas.drawCircle(pos, drawR + ringPaint.strokeWidth * 0.6, ringPaint);
      } else if (isNeighbor && !ctx.hasIntersection) {
        final neighborRingColor = _resolveNeighborRingColor(node.id, ctx);
        ringPaint
          ..color = _scaleAlpha(neighborRingColor, 0.84)
          ..strokeWidth = (1.8 / safeScale.clamp(0.5, 2.0)).clamp(1.2, 3.2);
        canvas.drawCircle(pos, drawR + 1.2, ringPaint);
      } else if (node.isHub && screenRadius >= 6.0) {
        ringPaint
          ..color = _scaleAlpha(style.labelColor, 0.35 * alphaFactor)
          ..strokeWidth = 1.5;
        canvas.drawCircle(pos, drawR, ringPaint);
      }
    }
  }

  /// Pass 3: Zoom-responsive labels with LRU-cached [TextPainter]s, rounded
  /// pill backing, and 2D screen-space collision avoidance.
  void _paintLabelsPass({
    required Canvas canvas,
    required GraphSimulation? sim,
    required _HighlightContext ctx,
    required Rect cullRect,
    required double safeScale,
  }) {
    final showHubLabelsAtZoom = safeScale >= style.lodHubLabelScale;
    final showRegularLabelsAtZoom = safeScale >= style.lodLabelScale;

    final priorityLabels = <GraphNode>[];
    final commonLabels = <GraphNode>[];
    final hubLabels = <GraphNode>[];
    final neighborLabels = <GraphNode>[];
    final regularLabels = <GraphNode>[];

    final nodeList = data.nodes;
    for (var i = 0; i < nodeList.length; i++) {
      final node = nodeList[i];
      if (node.label.isEmpty) continue;

      final pos = sim != null && i < sim.nodeCount && sim.nodeIds[i] == node.id
          ? Offset(sim.x[i], sim.y[i])
          : _positionForId(node.id);
      if (pos == null) continue;
      final r = node.radius;
      final double minWorldR = (node.isHub ? 10.0 : 2.8) / safeScale;
      final double drawR = math.max(r, minWorldR);

      // Viewport culling check.
      if (pos.dx + drawR < cullRect.left ||
          pos.dx - drawR > cullRect.right ||
          pos.dy + drawR < cullRect.top ||
          pos.dy - drawR > cullRect.bottom) {
        continue;
      }

      final screenRadius = drawR * safeScale;
      final isDragged = draggedNodeId != null && node.id == draggedNodeId;
      final isSelected = ctx.hasSelection && node.id == selectedNodeId;
      final isNeighbor = ctx.hasSelection && ctx.isNeighbor(node.id);
      final isOnPath = ctx.hasPath && ctx.pathNodeIds.contains(node.id);
      final isIntersectionAnchor =
          ctx.hasIntersection && ctx.intersectionAnchorIds.contains(node.id);
      final isIntersectionCommon = ctx.hasIntersection &&
          ctx.intersectionCommonNodeIds.contains(node.id);

      final bool isDimmed;
      if (ctx.hasPath) {
        isDimmed = !isOnPath && !isSelected && !isDragged;
      } else if (ctx.hasIntersection) {
        isDimmed = !isIntersectionAnchor && !isIntersectionCommon && !isDragged;
      } else if (ctx.hasSelection) {
        isDimmed = !isSelected && !isNeighbor && !isDragged;
      } else {
        isDimmed = false;
      }

      // Queue labels according to zoom LOD thresholds:
      // - Always: selectedNodeId, path nodes, intersection anchors/common nodes,
      //   dragged node, and non-dimmed hubs (hubs use 2D screen-space collision
      //   avoidance so overview titles stay clean)
      // - lodHubLabelScale <= scale < lodLabelScale: + selected neighbors
      // - scale >= lodLabelScale: + regular visible nodes (with 2D collision avoidance)
      if (isDragged || isSelected || isOnPath || isIntersectionAnchor) {
        priorityLabels.add(node);
      } else if (isIntersectionCommon) {
        commonLabels.add(node);
      } else if (node.isHub && !isDimmed) {
        hubLabels.add(node);
      } else if (showHubLabelsAtZoom) {
        if (isNeighbor && !isDimmed) {
          neighborLabels.add(node);
        } else if (showRegularLabelsAtZoom &&
            !isDimmed &&
            screenRadius >= _minRegularLabelScreenRadius) {
          regularLabels.add(node);
        }
      }
    }

    if (priorityLabels.isEmpty &&
        commonLabels.isEmpty &&
        hubLabels.isEmpty &&
        neighborLabels.isEmpty &&
        regularLabels.isEmpty) {
      return;
    }

    final occupiedScreenRects = <Rect>[];
    const collisionMarginScreen = 4.0;

    void drawLabelBucket(
      List<GraphNode> bucket, {
      required bool allowCollisionSkip,
    }) {
      for (final node in bucket) {
        final pos = _positionForId(node.id);
        if (pos == null) continue;
        final isDragged = draggedNodeId != null && node.id == draggedNodeId;
        final isSelected = ctx.hasSelection && node.id == selectedNodeId;
        final isOnPath = ctx.hasPath && ctx.pathNodeIds.contains(node.id);
        final isIntersectionAnchor =
            ctx.hasIntersection && ctx.intersectionAnchorIds.contains(node.id);
        final isIntersectionCommon = ctx.hasIntersection &&
            ctx.intersectionCommonNodeIds.contains(node.id);
        final double minWorldR = (node.isHub ? 10.0 : 2.8) / safeScale;
        final double drawR = math.max(node.radius, minWorldR);
        _paintLabel(
          canvas: canvas,
          nodeId: node.id,
          center: pos,
          radius: drawR,
          label: node.label,
          isHub: node.isHub,
          isHighlighted: isSelected || isDragged || isIntersectionAnchor,
          isOnPath: isOnPath || isIntersectionCommon,
          safeScale: safeScale,
          occupiedScreenRects: occupiedScreenRects,
          collisionMarginScreen: collisionMarginScreen,
          skipOnCollision: allowCollisionSkip,
        );
      }
    }

    drawLabelBucket(priorityLabels, allowCollisionSkip: false);
    drawLabelBucket(commonLabels, allowCollisionSkip: true);
    drawLabelBucket(hubLabels, allowCollisionSkip: true);
    drawLabelBucket(neighborLabels, allowCollisionSkip: true);
    drawLabelBucket(regularLabels, allowCollisionSkip: true);
  }

  Color _resolveIncidentEdgeColor(GraphEdge edge, _HighlightContext ctx) {
    if (ctx.hasSelection && selectedNodeId != null) {
      final selId = selectedNodeId!;
      if (edge.sourceId == selId) {
        if (!edge.directed || ctx.reciprocalNeighbors.contains(edge.targetId)) {
          return style.reciprocalEdgeColor;
        }
        return style.outgoingEdgeColor;
      }
      if (edge.targetId == selId) {
        if (!edge.directed || ctx.reciprocalNeighbors.contains(edge.sourceId)) {
          return style.reciprocalEdgeColor;
        }
        return style.incomingEdgeColor;
      }
    }
    return style.highlightColor;
  }

  Color _resolveNeighborRingColor(String nodeId, _HighlightContext ctx) {
    if (ctx.reciprocalNeighbors.contains(nodeId)) {
      return style.reciprocalEdgeColor;
    }
    if (ctx.outgoingNeighbors.contains(nodeId)) {
      return style.outgoingEdgeColor;
    }
    if (ctx.incomingNeighbors.contains(nodeId)) {
      return style.incomingEdgeColor;
    }
    return style.highlightColor;
  }

  void _paintEdge({
    required Canvas canvas,
    required GraphEdge edge,
    required GraphSimulation? sim,
    required Map<String, GraphNode>? nodeMap,
    required Rect cullRect,
    required double safeScale,
    required bool showArrows,
    required bool dimmed,
    required bool highlighted,
    Color? overrideColor,
    required Paint edgePaint,
    required Paint arrowPaint,
  }) {
    final Offset? p1;
    final Offset? p2;
    final double r1;
    final double r2;

    if (sim != null) {
      final sIdx = sim.idToIndex[edge.sourceId];
      final tIdx = sim.idToIndex[edge.targetId];
      if (sIdx == null || tIdx == null) return;
      p1 = Offset(sim.x[sIdx], sim.y[sIdx]);
      p2 = Offset(sim.x[tIdx], sim.y[tIdx]);
      r1 = sim.radii[sIdx];
      r2 = sim.radii[tIdx];
    } else {
      p1 = positions[edge.sourceId];
      p2 = positions[edge.targetId];
      if (p1 == null || p2 == null) return;
      r1 = nodeMap?[edge.sourceId]?.radius ?? 16.0;
      r2 = nodeMap?[edge.targetId]?.radius ?? 16.0;
    }

    // Fast AABB viewport cull.
    if (cullRect != Rect.largest) {
      final minX = p1.dx < p2.dx ? p1.dx : p2.dx;
      final maxX = p1.dx > p2.dx ? p1.dx : p2.dx;
      final minY = p1.dy < p2.dy ? p1.dy : p2.dy;
      final maxY = p1.dy > p2.dy ? p1.dy : p2.dy;
      if (maxX < cullRect.left ||
          minX > cullRect.right ||
          maxY < cullRect.top ||
          minY > cullRect.bottom) {
        return;
      }
    }

    // Exact center-to-rim geometry.
    final delta = p2 - p1;
    final dist = delta.distance;
    if (dist <= r1 + r2 + 2.0) return;

    final dir = delta / dist;
    final start = p1 + dir * (r1 + 1.5);
    final end = p2 - dir * (r2 + 1.5);
    final visibleEdgeLen = dist - r1 - r2 - 3.0;

    // Weight-driven stroke width & alpha for clear overview legibility.
    final logWeight = math.log(1.0 + (edge.weight > 0 ? edge.weight : 1.0));
    final baseWidth = (0.9 + logWeight * 0.45).clamp(0.9, 2.6);
    final strokeWidth = highlighted ? baseWidth + 0.9 : baseWidth;

    double alpha;
    if (highlighted) {
      alpha = 0.92;
    } else if (dimmed) {
      alpha = 0.42 * 0.16;
    } else if (safeScale < style.lodArrowScale) {
      alpha = (0.22 + logWeight * 0.12).clamp(0.22, 0.58);
    } else {
      alpha = (0.36 + logWeight * 0.12).clamp(0.34, 0.74);
    }

    final baseColor = overrideColor ??
        (highlighted ? style.highlightColor : (edge.color ?? style.edgeColor));
    final resolvedColor = _scaleAlpha(baseColor, alpha);

    edgePaint
      ..color = resolvedColor
      ..strokeWidth = strokeWidth;

    if (showArrows &&
        edge.directed &&
        (visibleEdgeLen * safeScale) >= _minArrowScreenLength) {
      final arrowLen = (7.0 / safeScale.clamp(0.4, 2.0)).clamp(4.0, 12.0);
      final lineEnd = end - dir * (arrowLen * 0.65);
      canvas.drawLine(start, lineEnd, edgePaint);

      final halfWidth = arrowLen * 0.44;
      final perp = Offset(-dir.dy, dir.dx);
      final baseCenter = end - dir * arrowLen;
      final leftWing = baseCenter + perp * halfWidth;
      final rightWing = baseCenter - perp * halfWidth;

      final arrowPath = Path()
        ..moveTo(end.dx, end.dy)
        ..lineTo(leftWing.dx, leftWing.dy)
        ..lineTo(rightWing.dx, rightWing.dy)
        ..close();

      arrowPaint.color = resolvedColor;
      canvas.drawPath(arrowPath, arrowPaint);
    } else {
      canvas.drawLine(start, end, edgePaint);
    }
  }

  void _paintIntersectionEdge({
    required Canvas canvas,
    required GraphEdge edge,
    required GraphSimulation? sim,
    required Map<String, GraphNode>? nodeMap,
    required Rect cullRect,
    required double safeScale,
    required bool showArrows,
    required Color color,
    required Paint edgePaint,
    required Paint arrowPaint,
  }) {
    final Offset? p1;
    final Offset? p2;
    final double r1;
    final double r2;

    if (sim != null) {
      final sIdx = sim.idToIndex[edge.sourceId];
      final tIdx = sim.idToIndex[edge.targetId];
      if (sIdx == null || tIdx == null) return;
      p1 = Offset(sim.x[sIdx], sim.y[sIdx]);
      p2 = Offset(sim.x[tIdx], sim.y[tIdx]);
      r1 = sim.radii[sIdx];
      r2 = sim.radii[tIdx];
    } else {
      p1 = positions[edge.sourceId];
      p2 = positions[edge.targetId];
      if (p1 == null || p2 == null) return;
      r1 = nodeMap?[edge.sourceId]?.radius ?? 16.0;
      r2 = nodeMap?[edge.targetId]?.radius ?? 16.0;
    }

    if (cullRect != Rect.largest) {
      final minX = p1.dx < p2.dx ? p1.dx : p2.dx;
      final maxX = p1.dx > p2.dx ? p1.dx : p2.dx;
      final minY = p1.dy < p2.dy ? p1.dy : p2.dy;
      final maxY = p1.dy > p2.dy ? p1.dy : p2.dy;
      if (maxX < cullRect.left ||
          minX > cullRect.right ||
          maxY < cullRect.top ||
          minY > cullRect.bottom) {
        return;
      }
    }

    final delta = p2 - p1;
    final dist = delta.distance;
    if (dist <= r1 + r2 + 2.0) return;

    final dir = delta / dist;
    final start = p1 + dir * (r1 + 1.5);
    final end = p2 - dir * (r2 + 1.5);
    final visibleEdgeLen = dist - r1 - r2 - 3.0;

    final logWeight = math.log(1.0 + (edge.weight > 0 ? edge.weight : 1.0));
    final coreWidth = (2.4 + logWeight * 0.4).clamp(2.4, 4.0);
    final glowWidth =
        coreWidth + (4.5 / safeScale.clamp(0.45, 2.0)).clamp(2.5, 7.5);

    final drawArrow = showArrows &&
        edge.directed &&
        (visibleEdgeLen * safeScale) >= _minArrowScreenLength;
    final arrowLen = (8.0 / safeScale.clamp(0.4, 2.0)).clamp(5.0, 13.0);
    final lineEnd = drawArrow ? end - dir * (arrowLen * 0.65) : end;

    // Soft outer luminous glow stroke.
    edgePaint
      ..color = _scaleAlpha(color, 0.24)
      ..strokeWidth = glowWidth
      ..isAntiAlias = true;
    canvas.drawLine(start, lineEnd, edgePaint);

    // Bright high-contrast core stroke.
    final coreColor = _scaleAlpha(color, 0.94);
    edgePaint
      ..color = coreColor
      ..strokeWidth = coreWidth;
    canvas.drawLine(start, lineEnd, edgePaint);

    if (drawArrow) {
      final halfWidth = arrowLen * 0.45;
      final perp = Offset(-dir.dy, dir.dx);
      final baseCenter = end - dir * arrowLen;
      final leftWing = baseCenter + perp * halfWidth;
      final rightWing = baseCenter - perp * halfWidth;

      final arrowPath = Path()
        ..moveTo(end.dx, end.dy)
        ..lineTo(leftWing.dx, leftWing.dy)
        ..lineTo(rightWing.dx, rightWing.dy)
        ..close();

      arrowPaint.color = coreColor;
      canvas.drawPath(arrowPath, arrowPaint);
    }
  }

  void _paintPathEdge({
    required Canvas canvas,
    required GraphEdge edge,
    required GraphSimulation? sim,
    required Map<String, GraphNode>? nodeMap,
    required Rect cullRect,
    required double safeScale,
    required bool showArrows,
    required Paint edgePaint,
    required Paint arrowPaint,
  }) {
    final Offset? p1;
    final Offset? p2;
    final double r1;
    final double r2;

    if (sim != null) {
      final sIdx = sim.idToIndex[edge.sourceId];
      final tIdx = sim.idToIndex[edge.targetId];
      if (sIdx == null || tIdx == null) return;
      p1 = Offset(sim.x[sIdx], sim.y[sIdx]);
      p2 = Offset(sim.x[tIdx], sim.y[tIdx]);
      r1 = sim.radii[sIdx];
      r2 = sim.radii[tIdx];
    } else {
      p1 = positions[edge.sourceId];
      p2 = positions[edge.targetId];
      if (p1 == null || p2 == null) return;
      r1 = nodeMap?[edge.sourceId]?.radius ?? 16.0;
      r2 = nodeMap?[edge.targetId]?.radius ?? 16.0;
    }

    if (cullRect != Rect.largest) {
      final minX = p1.dx < p2.dx ? p1.dx : p2.dx;
      final maxX = p1.dx > p2.dx ? p1.dx : p2.dx;
      final minY = p1.dy < p2.dy ? p1.dy : p2.dy;
      final maxY = p1.dy > p2.dy ? p1.dy : p2.dy;
      if (maxX < cullRect.left ||
          minX > cullRect.right ||
          maxY < cullRect.top ||
          minY > cullRect.bottom) {
        return;
      }
    }

    final delta = p2 - p1;
    final dist = delta.distance;
    if (dist <= r1 + r2 + 2.0) return;

    final dir = delta / dist;
    final start = p1 + dir * (r1 + 1.5);
    final end = p2 - dir * (r2 + 1.5);
    final visibleEdgeLen = dist - r1 - r2 - 3.0;

    final logWeight = math.log(1.0 + (edge.weight > 0 ? edge.weight : 1.0));
    final coreWidth = (2.4 + logWeight * 0.45).clamp(2.4, 4.2);
    final glowWidth = coreWidth + (5.5 / safeScale.clamp(0.45, 2.0)).clamp(3.0, 9.0);

    final drawArrow = showArrows &&
        edge.directed &&
        (visibleEdgeLen * safeScale) >= _minArrowScreenLength;
    final arrowLen = (8.5 / safeScale.clamp(0.4, 2.0)).clamp(5.0, 14.0);
    final lineEnd = drawArrow ? end - dir * (arrowLen * 0.65) : end;

    // Outer luminous glow stroke.
    edgePaint
      ..color = _scaleAlpha(style.pathHighlightColor, 0.30)
      ..strokeWidth = glowWidth
      ..isAntiAlias = true;
    canvas.drawLine(start, lineEnd, edgePaint);

    // Crisp bright core stroke.
    final coreColor = _scaleAlpha(style.pathHighlightColor, 0.96);
    edgePaint
      ..color = coreColor
      ..strokeWidth = coreWidth;
    canvas.drawLine(start, lineEnd, edgePaint);

    if (drawArrow) {
      final halfWidth = arrowLen * 0.46;
      final perp = Offset(-dir.dy, dir.dx);
      final baseCenter = end - dir * arrowLen;
      final leftWing = baseCenter + perp * halfWidth;
      final rightWing = baseCenter - perp * halfWidth;

      final arrowPath = Path()
        ..moveTo(end.dx, end.dy)
        ..lineTo(leftWing.dx, leftWing.dy)
        ..lineTo(rightWing.dx, rightWing.dy)
        ..close();

      arrowPaint.color = coreColor;
      canvas.drawPath(arrowPath, arrowPaint);
    }
  }

  void _paintInitial({
    required Canvas canvas,
    required Offset center,
    required double radius,
    required String label,
    required double alphaFactor,
  }) {
    final trimmed = label.trim();
    if (trimmed.isEmpty) return;
    final initial = String.fromCharCode(trimmed.runes.first).toUpperCase();
    final fontSizeBucket = ((radius * 0.85).clamp(8.0, 24.0) * 2.0).round() / 2.0;
    final textColor = _scaleAlpha(style.labelColor, alphaFactor);
    final cacheKey = '$initial|$fontSizeBucket|${textColor.toARGB32()}';

    var painter = _initialPainterCache[cacheKey];
    if (painter == null) {
      if (_initialPainterCache.length > 512) {
        _initialPainterCache.clear();
      }
      painter = TextPainter(
        text: TextSpan(
          text: initial,
          style: TextStyle(
            color: textColor,
            fontSize: fontSizeBucket,
            fontWeight: FontWeight.w600,
            height: 1.0,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      _initialPainterCache[cacheKey] = painter;
    }

    painter.paint(
      canvas,
      Offset(
        center.dx - painter.width * 0.5,
        center.dy - painter.height * 0.5,
      ),
    );
  }

  static TextPainter _getOrCreateLabelPainter({
    required String nodeId,
    required String displayText,
    required double fontSizeBucket,
    required bool isBold,
    required Color textColor,
  }) {
    final key =
        '$nodeId|$fontSizeBucket|${isBold ? 1 : 0}|${textColor.toARGB32()}|${displayText.hashCode}';
    final cached = _labelPainterCache.remove(key);
    if (cached != null) {
      // Touch as most-recently-used.
      _labelPainterCache[key] = cached;
      return cached;
    }

    if (_labelPainterCache.length >= _maxLabelCacheEntries) {
      final oldestKey = _labelPainterCache.keys.first;
      _labelPainterCache.remove(oldestKey)?.dispose();
    }

    final painter = TextPainter(
      text: TextSpan(
        text: displayText,
        style: TextStyle(
          color: textColor,
          fontSize: fontSizeBucket,
          fontWeight: isBold ? FontWeight.w600 : FontWeight.w500,
          height: 1.15,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();

    _labelPainterCache[key] = painter;
    return painter;
  }

  void _paintLabel({
    required Canvas canvas,
    required String nodeId,
    required Offset center,
    required double radius,
    required String label,
    required bool isHub,
    required bool isHighlighted,
    required bool isOnPath,
    required double safeScale,
    required List<Rect> occupiedScreenRects,
    required double collisionMarginScreen,
    required bool skipOnCollision,
  }) {
    final displayText =
        label.length > 24 ? '${label.substring(0, 23)}…' : label;
    final isBold = isHub || isHighlighted || isOnPath;
    // Render labels in crisp screen-space pixels so hub titles remain legible
    // even on ultra-zoomed-out overviews (scale down to 0.01) without thrashing
    // the TextPainter LRU cache during pinch-to-zoom.
    final fontSizeBucket = isBold ? 12.5 : 11.0;

    final painter = _getOrCreateLabelPainter(
      nodeId: nodeId,
      displayText: displayText,
      fontSizeBucket: fontSizeBucket,
      isBold: isBold,
      textColor: style.labelColor,
    );

    final padX = fontSizeBucket * 0.45;
    final padY = fontSizeBucket * 0.22;
    final pillWidthScreen = painter.width + padX * 2;
    final pillHeightScreen = painter.height + padY * 2;
    const verticalGapScreen = 4.0;

    final anchorWorldY = center.dy + radius + (verticalGapScreen / safeScale);
    final anchorScreenX = center.dx * safeScale;
    final anchorScreenY = anchorWorldY * safeScale;

    // 2D screen-space bounding box collision check.
    final screenRect = Rect.fromLTRB(
      anchorScreenX - pillWidthScreen * 0.5 - collisionMarginScreen,
      anchorScreenY - collisionMarginScreen,
      anchorScreenX + pillWidthScreen * 0.5 + collisionMarginScreen,
      anchorScreenY + pillHeightScreen + collisionMarginScreen,
    );

    if (skipOnCollision) {
      for (var i = 0; i < occupiedScreenRects.length; i++) {
        if (occupiedScreenRects[i].overlaps(screenRect)) {
          return;
        }
      }
    }
    occupiedScreenRects.add(screenRect);

    final invScale = 1.0 / safeScale;
    final pillRect = Rect.fromLTWH(
      -pillWidthScreen * 0.5,
      0.0,
      pillWidthScreen,
      pillHeightScreen,
    );
    final rRect = RRect.fromRectAndRadius(
      pillRect,
      Radius.circular(fontSizeBucket * 0.45),
    );

    final bgPaint = Paint()
      ..color = isHighlighted
          ? _scaleAlpha(style.highlightColor, 0.90)
          : style.labelBackgroundColor
      ..style = PaintingStyle.fill;

    canvas.save();
    canvas.translate(center.dx, anchorWorldY);
    canvas.scale(invScale);

    canvas.drawRRect(rRect, bgPaint);

    if (isOnPath && !isHighlighted) {
      final borderPaint = Paint()
        ..color = _scaleAlpha(style.pathHighlightColor, 0.90)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4;
      canvas.drawRRect(rRect, borderPaint);
    }

    painter.paint(
      canvas,
      Offset(pillRect.left + padX, pillRect.top + padY),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant M3xGraphPainter oldDelegate) {
    return !identical(oldDelegate.data, data) ||
        !identical(oldDelegate.simulation, simulation) ||
        !identical(oldDelegate.positions, positions) ||
        !identical(oldDelegate.nodeColors, nodeColors) ||
        !identical(oldDelegate.highlightedPath, highlightedPath) ||
        !identical(
          oldDelegate.highlightedIntersection,
          highlightedIntersection,
        ) ||
        !identical(oldDelegate.cachedStaticPicture, cachedStaticPicture) ||
        oldDelegate.isSettled != isSettled ||
        oldDelegate.visibleWorldRect != visibleWorldRect ||
        oldDelegate.scale != scale ||
        oldDelegate.canvasOffset != canvasOffset ||
        oldDelegate.style != style ||
        oldDelegate.selectedNodeId != selectedNodeId ||
        oldDelegate.draggedNodeId != draggedNodeId ||
        oldDelegate.repaintVersion != repaintVersion;
  }
}
