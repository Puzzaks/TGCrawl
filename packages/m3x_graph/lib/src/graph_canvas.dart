import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'graph_analytics.dart';
import 'graph_data.dart';
import 'graph_layout.dart';
import 'graph_painter.dart';
import 'graph_simulation.dart';
import 'node_image_cache.dart';

/// Programmatic viewport and simulation controller for [M3xGraphView].
class M3xGraphController extends ChangeNotifier {
  _M3xGraphViewState? _attachedState;
  double _scale = 1.0;

  /// Current zoom scale of the attached [M3xGraphView].
  double get scale => _scale;

  void _attach(_M3xGraphViewState state) {
    _attachedState = state;
  }

  void _detach(_M3xGraphViewState state) {
    if (_attachedState == state) {
      _attachedState = null;
    }
  }

  void _updateScale(double nextScale) {
    if ((nextScale - _scale).abs() > 1e-4) {
      _scale = nextScale;
      notifyListeners();
    }
  }

  /// Fits the entire computed graph bounds comfortably into the viewport.
  ///
  /// When [animate] is `true` (default), smoothly flies the camera using a
  /// `360ms` `Curves.easeOutCubic` [Matrix4] transition.
  void fitToBounds({bool animate = true}) {
    _attachedState?._fitToBounds(animate: animate);
  }

  /// Centers the viewport on the node with [id] at [targetScale].
  ///
  /// When [animate] is `true` (default), smoothly flies the camera using a
  /// `360ms` `Curves.easeOutCubic` [Matrix4] transition.
  void focusOnNode(
    String id, {
    double targetScale = 1.4,
    bool animate = true,
  }) {
    _attachedState?._focusOnNode(
      id,
      targetScale: targetScale,
      animate: animate,
    );
  }

  /// Resets the viewport zoom and pan to the default identity/fit view.
  void resetZoom({bool animate = true}) {
    _attachedState?._resetZoom(animate: animate);
  }

  /// Wakes the live physics simulation up to [targetAlpha] so nodes settle
  /// smoothly again.
  void reheat([double targetAlpha = 0.28]) {
    _attachedState?._reheat(targetAlpha);
  }
}

/// Interactive GPU-Canvas live force-directed graph widget with real-time
/// physics simulation, `ui.Picture` 120 FPS static layer caching, animated
/// camera fly-to, node dragging, and smooth pan/zoom.
class M3xGraphView extends StatefulWidget {
  const M3xGraphView({
    super.key,
    required this.data,
    this.controller,
    this.selectedNodeId,
    this.onNodeTap,
    this.style,
    this.layoutConfig = const GraphLayoutConfig(),
    this.loadingWidget,
    this.onLayoutComplete,
    this.nodeColors,
    this.highlightedPath,
    this.highlightedIntersection,
    this.followSelectedNode = false,
  });

  /// Graph nodes and edges to lay out and render.
  final GraphData data;

  /// Optional external controller for programmatic zoom/pan/reheat actions.
  final M3xGraphController? controller;

  /// Optional ID of the currently selected node to highlight.
  final String? selectedNodeId;

  /// Callback invoked when the user taps a node (or `null` on empty canvas).
  final ValueChanged<GraphNode?>? onNodeTap;

  /// Optional styling and zoom LOD thresholds.
  final M3xGraphStyle? style;

  /// Layout & physics parameters forwarded to [GraphSimulation].
  final GraphLayoutConfig layoutConfig;

  /// Optional widget shown while the initial warm-up layout is computing.
  final Widget? loadingWidget;

  /// Optional callback fired whenever an initial or updated layout initializes.
  final ValueChanged<GraphLayoutResult>? onLayoutComplete;

  /// Optional per-node community or semantic tint colors (e.g. from Louvain
  /// [GraphAnalyticsResult]).
  final Map<String, Color>? nodeColors;

  /// Optional shortest-path highlight result from [findShortestPath].
  final GraphPathResult? highlightedPath;

  /// Optional multi-node common-neighbors intersection result from
  /// [findCommonNeighbors].
  final GraphIntersectionResult? highlightedIntersection;

  /// When `true` and [selectedNodeId] is non-null, keeps the camera centered
  /// on the selected node while allowing pinch-to-zoom.
  final bool followSelectedNode;

  @override
  State<M3xGraphView> createState() => _M3xGraphViewState();
}

class _M3xGraphViewState extends State<M3xGraphView>
    with TickerProviderStateMixin {
  static const double _minScale = 0.004;
  static const double _maxScale = 24.0;
  static const double _tapSlopPx = 8.0;
  static const Duration _longPressDuration = Duration(milliseconds: 220);
  static const Duration _cameraAnimDuration = Duration(milliseconds: 360);

  // Fixed logical canvas coordinate space covering [-60000, +60000] in world
  // units. Because CustomPaint & ui.PictureRecorder are purely vector/logical,
  // keeping _canvasSize and _canvasOffset immutable guarantees InteractiveViewer
  // never resizes its child or shifts the viewport matrix on incremental updates.
  static const Offset _canvasOffset = Offset(60000, 60000);
  static const Size _canvasSize = Size(120000, 120000);

  late final TransformationController _transformController;
  late final NodeImageCache _imageCache;
  late final Ticker _ticker;
  late final AnimationController _cameraAnimController;
  late final ValueNotifier<int> _paintTick;

  Matrix4Tween? _cameraTween;

  GraphSimulation? _simulation;
  Duration? _lastTickElapsed;
  bool _isComputingLayout = false;
  bool _hasAutoFitted = false;
  int _layoutGeneration = 0;
  int _repaintVersion = 0;
  Size _viewportSize = Size.zero;

  // Settled static-layer ui.Picture cache (per discrete LOD tier).
  ui.Picture? _cachedPicture;
  int? _cachedPictureLodTier;
  int _cachedPictureRepaintVersion = -1;

  // Pointer & interactive long-press node-dragging state.
  final Set<int> _activePointers = <int>{};
  Timer? _longPressTimer;
  int? _pendingNodeIndex;
  String? _pendingNodeId;
  int? _pendingPointerId;
  Offset? _pendingLocalPosition;
  Offset? _pointerDownLocalPosition;
  int? _draggedNodeIndex;
  String? _draggedNodeId;
  int? _dragPointerId;
  Matrix4? _lockedTransform;
  bool _isRevertingTransform = false;
  double _pointerDragDistance = 0.0;
  bool _wasTapCandidate = false;

  @override
  void initState() {
    super.initState();
    _transformController = TransformationController()
      ..addListener(_onTransformChanged);
    _paintTick = ValueNotifier<int>(0);
    _ticker = createTicker(_onTick);
    _cameraAnimController = AnimationController(
      vsync: this,
      duration: _cameraAnimDuration,
    )..addListener(_onCameraAnimTick);
    _imageCache = NodeImageCache(
      maxEntries: 3000,
      onImageLoaded: () {
        if (mounted) {
          _invalidatePictureCache();
          setState(() => _repaintVersion++);
        }
      },
    );
    widget.controller?._attach(this);
    _scheduleLayout();
  }

  void _invalidatePictureCache() {
    _cachedPicture?.dispose();
    _cachedPicture = null;
    _cachedPictureLodTier = null;
  }

  @override
  void didUpdateWidget(covariant M3xGraphView oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?._detach(this);
      widget.controller?._attach(this);
    }

    if (oldWidget.selectedNodeId != widget.selectedNodeId ||
        !identical(oldWidget.highlightedPath, widget.highlightedPath) ||
        !identical(
          oldWidget.highlightedIntersection,
          widget.highlightedIntersection,
        ) ||
        !identical(oldWidget.nodeColors, widget.nodeColors) ||
        oldWidget.style != widget.style) {
      _invalidatePictureCache();
    }

    final dataChanged = !identical(oldWidget.data, widget.data) ||
        oldWidget.data.nodes.length != widget.data.nodes.length ||
        oldWidget.data.edges.length != widget.data.edges.length;

    var rebuiltLayout = false;
    if (dataChanged) {
      if (_hasSameTopology(oldWidget.data, widget.data, _simulation)) {
        // Metadata-only update (e.g. avatar paths, labels, or colors):
        // repaint in-place without rebuilding or reheating the simulation.
        final sim = _simulation;
        if (sim != null) {
          for (final node in widget.data.nodes) {
            final idx = sim.idToIndex[node.id];
            if (idx != null && node.radius > 0) {
              sim.radii[idx] = node.radius;
            }
          }
        }
        _invalidatePictureCache();
        _repaintVersion++;
      } else {
        rebuiltLayout = true;
        _invalidatePictureCache();
        _scheduleLayout();
      }
    }

    if (!rebuiltLayout &&
        widget.layoutConfig != oldWidget.layoutConfig &&
        _simulation != null) {
      // Live ForceAtlas2 config update without resetting node positions!
      _simulation!.updateConfig(widget.layoutConfig);
      _invalidatePictureCache();
      _startTicker();
    } else if (!rebuiltLayout &&
        widget.layoutConfig.maxLiveIterations == 0 &&
        _simulation != null &&
        _simulation!.isActive &&
        !_ticker.isActive) {
      _startTicker();
    }

    if (widget.followSelectedNode &&
        widget.selectedNodeId != null &&
        (widget.selectedNodeId != oldWidget.selectedNodeId ||
            !oldWidget.followSelectedNode)) {
      final sim = _simulation;
      final idx = sim?.indexOf(widget.selectedNodeId!);
      final nodeR =
          (sim != null && idx != null && idx < sim.nodeCount)
              ? sim.radii[idx]
              : 32.0;
      final comfortableScale = (28.0 / math.max(nodeR, 12.0)).clamp(0.08, 0.45);
      _centerOnSelectedNode(animate: true, minScale: comfortableScale);
    }
  }

  bool _hasSameTopology(
    GraphData oldData,
    GraphData newData,
    GraphSimulation? sim,
  ) {
    if (sim == null || sim.nodeCount == 0) return false;
    if (oldData.nodes.length != newData.nodes.length ||
        oldData.edges.length != newData.edges.length ||
        sim.nodeCount != newData.nodes.length) {
      return false;
    }
    for (final node in newData.nodes) {
      if (!sim.idToIndex.containsKey(node.id)) {
        return false;
      }
    }
    return true;
  }

  @override
  void dispose() {
    _invalidatePictureCache();
    _cancelLongPressTimer();
    _stopTicker();
    _ticker.dispose();
    _cameraAnimController.removeListener(_onCameraAnimTick);
    _cameraAnimController.dispose();
    _paintTick.dispose();
    widget.controller?._detach(this);
    _transformController.removeListener(_onTransformChanged);
    _transformController.dispose();
    _imageCache.dispose();
    super.dispose();
  }

  void _startTicker() {
    _invalidatePictureCache();
    if (!_ticker.isActive && mounted) {
      _lastTickElapsed = null;
      _ticker.start();
    }
  }

  void _stopTicker() {
    if (_ticker.isActive) {
      _ticker.stop();
    }
    _lastTickElapsed = null;
  }

  void _onTick(Duration elapsed) {
    final sim = _simulation;
    if (sim == null) {
      _stopTicker();
      return;
    }

    if (_cachedPicture != null) {
      _invalidatePictureCache();
    }

    final dt = _lastTickElapsed == null
        ? (1.0 / 60.0)
        : ((elapsed - _lastTickElapsed!).inMicroseconds / 1e6)
            .clamp(0.001, 0.033);
    _lastTickElapsed = elapsed;

    sim.step(dt: dt);
    if (widget.followSelectedNode &&
        widget.selectedNodeId != null &&
        _draggedNodeIndex == null &&
        _activePointers.isEmpty &&
        !_cameraAnimController.isAnimating) {
      _centerOnSelectedNode(animate: false);
    }
    _paintTick.value++;

    if (!sim.isActive) {
      _stopTicker();
      if (mounted) {
        // Trigger one rebuild so build() records the settled ui.Picture cache.
        setState(() {});
      }
    }
  }

  void _onCameraAnimTick() {
    final tween = _cameraTween;
    if (tween == null) return;
    final t = Curves.easeOutCubic.transform(_cameraAnimController.value);
    _transformController.value = tween.lerp(t);
  }

  void _reheat([double targetAlpha = 0.28]) {
    final sim = _simulation;
    if (sim == null) return;
    _invalidatePictureCache();
    sim.reheat(targetAlpha);
    if (sim.isActive) {
      _startTicker();
    }
  }

  void _onTransformChanged() {
    if (_draggedNodeIndex != null &&
        _activePointers.length == 1 &&
        _lockedTransform != null &&
        !_isRevertingTransform) {
      _isRevertingTransform = true;
      _transformController.value = _lockedTransform!.clone();
      _isRevertingTransform = false;
      return;
    }

    final scale = _transformController.value.getMaxScaleOnAxis();
    widget.controller?._updateScale(scale);
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _scheduleLayout() async {
    final generation = ++_layoutGeneration;
    final existingSim = _simulation;

    // Incremental update path: preserve existing node positions and spawn new
    // nodes near their connected neighbors so the graph grows organically!
    if (existingSim != null &&
        existingSim.nodeCount > 0 &&
        widget.data.nodes.isNotEmpty) {
      final prevPositions = existingSim.toPositionMap();
      _cancelLongPressTimer();
      if (_draggedNodeIndex != null) {
        _cancelNodeDrag();
      }

      final stopwatch = Stopwatch()..start();
      final nextSim = GraphSimulation.fromGraphData(
        widget.data,
        config: widget.layoutConfig,
        initialPositions: prevPositions,
      );
      nextSim.alpha =
          widget.layoutConfig.maxLiveIterations == 0 ? 0.25 : 0.08;
      stopwatch.stop();

      final bounds = nextSim.computeBounds();
      _invalidatePictureCache();

      setState(() {
        _simulation = nextSim;
        _isComputingLayout = false;
        _repaintVersion++;
      });

      if (nextSim.isActive) {
        _startTicker();
      }

      widget.onLayoutComplete?.call(
        GraphLayoutResult(
          positions: nextSim.toPositionMap(),
          bounds: bounds,
          computeTime: stopwatch.elapsed,
        ),
      );
      return;
    }

    // Initial load (or recovering from empty graph): run warm-up off-thread.
    if (mounted) {
      setState(() => _isComputingLayout = true);
    }

    final stopwatch = Stopwatch()..start();
    final sim = await GraphSimulation.createWarmInIsolate(
      widget.data,
      config: widget.layoutConfig,
      warmUpIterations: widget.layoutConfig.iterations,
      postWarmUpAlpha: 0.06,
    );
    stopwatch.stop();

    if (!mounted || generation != _layoutGeneration) return;

    final bounds = sim.computeBounds();
    _invalidatePictureCache();

    setState(() {
      _simulation = sim;
      _isComputingLayout = false;
      _repaintVersion++;
    });

    if (sim.isActive) {
      _startTicker();
    }

    widget.onLayoutComplete?.call(
      GraphLayoutResult(
        positions: sim.toPositionMap(),
        bounds: bounds,
        computeTime: stopwatch.elapsed,
      ),
    );

    if (!_hasAutoFitted) {
      _hasAutoFitted = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _fitToBounds(animate: false);
        }
      });
    }
  }

  void _applyTransform(
    double scale,
    double tx,
    double ty, {
    bool animate = false,
  }) {
    final clampedScale = scale.clamp(_minScale, _maxScale);
    final target = Matrix4.identity()
      ..setEntry(0, 0, clampedScale)
      ..setEntry(1, 1, clampedScale)
      ..setTranslationRaw(tx, ty, 0.0);

    _cameraAnimController.stop();
    if (!animate || !mounted) {
      _cameraTween = null;
      _transformController.value = target;
      return;
    }

    _cameraTween = Matrix4Tween(
      begin: _transformController.value.clone(),
      end: target,
    );
    _cameraAnimController.forward(from: 0.0);
  }

  void _fitToBounds({bool animate = true}) {
    final sim = _simulation;
    if (sim == null || _viewportSize.isEmpty) return;

    final bounds = sim.computeBounds();
    if (bounds.isEmpty || bounds.width <= 0 || bounds.height <= 0) {
      _resetZoom(animate: animate);
      return;
    }

    const margin = 48.0;
    final availW = math.max(_viewportSize.width - margin * 2, 100.0);
    final availH = math.max(_viewportSize.height - margin * 2, 100.0);
    final scale = math
        .min(availW / bounds.width, availH / bounds.height)
        .clamp(_minScale, 2.0);

    final centerChild = bounds.center + _canvasOffset;
    final tx = _viewportSize.width * 0.5 - centerChild.dx * scale;
    final ty = _viewportSize.height * 0.5 - centerChild.dy * scale;
    _applyTransform(scale, tx, ty, animate: animate);
  }

  void _focusOnNode(
    String id, {
    double targetScale = 1.4,
    bool animate = true,
  }) {
    final pos = _simulation?.positionOfId(id);
    if (pos == null || _viewportSize.isEmpty) return;

    final clampedScale = targetScale.clamp(_minScale, _maxScale);
    final childPos = pos + _canvasOffset;
    final tx = _viewportSize.width * 0.5 - childPos.dx * clampedScale;
    final ty = _viewportSize.height * 0.5 - childPos.dy * clampedScale;
    _applyTransform(clampedScale, tx, ty, animate: animate);
  }

  void _centerOnSelectedNode({bool animate = false, double? minScale}) {
    final selectedId = widget.selectedNodeId;
    if (selectedId == null) return;
    final pos = _simulation?.positionOfId(selectedId);
    if (pos == null || _viewportSize.isEmpty) return;

    final currentScale = _transformController.value
        .getMaxScaleOnAxis()
        .clamp(_minScale, _maxScale);
    final targetScale = minScale != null
        ? math.max(currentScale, minScale).clamp(_minScale, _maxScale)
        : currentScale;
    final childPoint = pos + _canvasOffset;
    final tx = _viewportSize.width * 0.5 - childPoint.dx * targetScale;
    final ty = _viewportSize.height * 0.5 - childPoint.dy * targetScale;

    if (animate) {
      _applyTransform(targetScale, tx, ty, animate: true);
    } else {
      final target = Matrix4.identity()
        ..setEntry(0, 0, targetScale)
        ..setEntry(1, 1, targetScale)
        ..setTranslationRaw(tx, ty, 0.0);
      _isRevertingTransform = true;
      _transformController.value = target;
      _isRevertingTransform = false;
    }
  }

  void _resetZoom({bool animate = true}) {
    if (_viewportSize.isEmpty) {
      _cameraAnimController.stop();
      _cameraTween = null;
      _transformController.value = Matrix4.identity();
      return;
    }
    final bounds = _simulation?.computeBounds() ?? Rect.zero;
    final centerChild = bounds.center + _canvasOffset;
    final tx = _viewportSize.width * 0.5 - centerChild.dx;
    final ty = _viewportSize.height * 0.5 - centerChild.dy;
    _applyTransform(1.0, tx, ty, animate: animate);
  }

  Offset? _screenToWorld(Offset localPosition) {
    final matrix = _transformController.value;
    if (matrix.determinant().abs() < 1e-10) return null;
    final inv = Matrix4.inverted(matrix);
    final childPoint = MatrixUtils.transformPoint(inv, localPosition);
    return childPoint - _canvasOffset;
  }

  Rect _computeVisibleWorldRect(Size viewportSize) {
    if (viewportSize.isEmpty) {
      return const Rect.fromLTWH(-1000, -1000, 2000, 2000);
    }
    final matrix = _transformController.value;
    if (matrix.determinant().abs() < 1e-10) {
      return const Rect.fromLTWH(-1000, -1000, 2000, 2000);
    }
    final inv = Matrix4.inverted(matrix);
    final topLeftChild = MatrixUtils.transformPoint(inv, Offset.zero);
    final bottomRightChild = MatrixUtils.transformPoint(
      inv,
      Offset(viewportSize.width, viewportSize.height),
    );
    return Rect.fromPoints(
      topLeftChild - _canvasOffset,
      bottomRightChild - _canvasOffset,
    );
  }

  void _cancelLongPressTimer() {
    _longPressTimer?.cancel();
    _longPressTimer = null;
    _pendingNodeIndex = null;
    _pendingNodeId = null;
    _pendingPointerId = null;
    _pendingLocalPosition = null;
  }

  void _activatePendingNodeDrag() {
    _longPressTimer = null;
    if (!mounted) {
      _cancelLongPressTimer();
      return;
    }

    final idx = _pendingNodeIndex;
    final nodeId = _pendingNodeId;
    final pointerId = _pendingPointerId;
    final localPos = _pendingLocalPosition;
    final sim = _simulation;

    _pendingNodeIndex = null;
    _pendingNodeId = null;
    _pendingPointerId = null;
    _pendingLocalPosition = null;

    if (idx == null ||
        nodeId == null ||
        pointerId == null ||
        localPos == null ||
        sim == null ||
        idx >= sim.nodeCount ||
        _activePointers.length != 1 ||
        !_activePointers.contains(pointerId)) {
      return;
    }

    final worldPos = _screenToWorld(localPos);
    if (worldPos == null) return;

    _wasTapCandidate = false;
    _draggedNodeIndex = idx;
    _draggedNodeId = nodeId;
    _dragPointerId = pointerId;
    _lockedTransform = _transformController.value.clone();
    _invalidatePictureCache();

    HapticFeedback.selectionClick();
    sim.pinNode(idx, worldPos);
    _reheat(0.14);
    setState(() {});
  }

  void _finishNodeDrag({required double reheatAlpha}) {
    final idx = _draggedNodeIndex;
    if (idx != null) {
      _simulation?.unpinNode(idx);
      _reheat(reheatAlpha);
    }
    _draggedNodeIndex = null;
    _draggedNodeId = null;
    _dragPointerId = null;
    _lockedTransform = null;
    if (mounted) {
      setState(() {});
    }
  }

  void _cancelNodeDrag() {
    _finishNodeDrag(reheatAlpha: 0.10);
  }

  GraphNode? _findNodeById(String? id) {
    if (id == null) return null;
    for (final node in widget.data.nodes) {
      if (node.id == id) return node;
    }
    return null;
  }

  void _handlePointerDown(PointerDownEvent event) {
    // Cancel any active camera fly-to so user pan/pinch takes immediate control.
    if (_cameraAnimController.isAnimating) {
      _cameraAnimController.stop();
      _cameraTween = null;
    }

    _activePointers.add(event.pointer);

    // Multi-touch (pinch zoom): cancel any pending long-press and release any
    // active node drag immediately so InteractiveViewer handles pinch-to-zoom.
    if (_activePointers.length > 1) {
      _cancelLongPressTimer();
      _wasTapCandidate = false;
      if (_draggedNodeIndex != null) {
        _cancelNodeDrag();
      }
      return;
    }

    _cancelLongPressTimer();
    _pointerDragDistance = 0.0;
    _pointerDownLocalPosition = event.localPosition;
    _wasTapCandidate = true;

    final sim = _simulation;
    if (sim == null || sim.nodeCount == 0) return;

    final worldPos = _screenToWorld(event.localPosition);
    if (worldPos == null) return;

    final scale = _transformController.value
        .getMaxScaleOnAxis()
        .clamp(_minScale, _maxScale);
    final hitIdx = sim.hitTest(worldPos, slop: 28.0 / scale);

    if (hitIdx != null) {
      _pendingNodeIndex = hitIdx;
      _pendingNodeId = sim.nodeIds[hitIdx];
      _pendingPointerId = event.pointer;
      _pendingLocalPosition = event.localPosition;
      _longPressTimer = Timer(_longPressDuration, _activatePendingNodeDrag);
    }
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (_activePointers.length == 1) {
      _pointerDragDistance += event.delta.distance;
      final distFromDown = _pointerDownLocalPosition != null
          ? (event.localPosition - _pointerDownLocalPosition!).distance
          : _pointerDragDistance;

      if (_pointerDragDistance > _tapSlopPx || distFromDown > _tapSlopPx) {
        _wasTapCandidate = false;
        if (_longPressTimer != null) {
          _cancelLongPressTimer();
        }
      } else if (_pendingPointerId == event.pointer) {
        _pendingLocalPosition = event.localPosition;
      }
    }

    if (_draggedNodeIndex != null &&
        event.pointer == _dragPointerId &&
        _activePointers.length == 1) {
      final worldPos = _screenToWorld(event.localPosition);
      if (worldPos != null) {
        _simulation?.pinNode(_draggedNodeIndex!, worldPos);
        _reheat(0.28);
        _paintTick.value++;
      }
    }
  }

  void _handlePointerUp(PointerUpEvent event) {
    _activePointers.remove(event.pointer);
    final hadPendingNode =
        _pendingPointerId == event.pointer && _pendingNodeId != null;
    final pendingNodeId = _pendingNodeId;
    final isTap = _wasTapCandidate && _pointerDragDistance < _tapSlopPx;

    if (_pendingPointerId == event.pointer) {
      _cancelLongPressTimer();
    }

    if (_draggedNodeIndex != null && event.pointer == _dragPointerId) {
      _finishNodeDrag(reheatAlpha: 0.28);
    } else if (isTap) {
      if (hadPendingNode) {
        widget.onNodeTap?.call(_findNodeById(pendingNodeId));
      } else {
        widget.onNodeTap?.call(null);
      }
    }

    if (_activePointers.isEmpty) {
      _wasTapCandidate = false;
      _pointerDownLocalPosition = null;
      if (!isTap &&
          widget.followSelectedNode &&
          widget.selectedNodeId != null &&
          _draggedNodeIndex == null) {
        _centerOnSelectedNode(animate: true);
      }
    }
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    _activePointers.remove(event.pointer);
    if (_pendingPointerId == event.pointer) {
      _cancelLongPressTimer();
    }
    if (_draggedNodeIndex != null && event.pointer == _dragPointerId) {
      _cancelNodeDrag();
    }
    if (_activePointers.isEmpty) {
      _wasTapCandidate = false;
      _pointerDownLocalPosition = null;
      if (widget.followSelectedNode &&
          widget.selectedNodeId != null &&
          _draggedNodeIndex == null) {
        _centerOnSelectedNode(animate: true);
      }
    }
  }

  ui.Picture? _obtainStaticPicture({
    required GraphSimulation? sim,
    required double scale,
    required Rect visibleWorldRect,
    required M3xGraphStyle resolvedStyle,
    required bool isSettled,
  }) {
    if (!isSettled ||
        sim == null ||
        widget.data.nodes.isEmpty ||
        _canvasSize.isEmpty) {
      if (_cachedPicture != null) {
        _invalidatePictureCache();
      }
      return null;
    }

    final lodTier = M3xGraphPainter.lodTierForScale(scale);
    final needsRecord = _cachedPicture == null ||
        _cachedPictureLodTier != lodTier ||
        _cachedPictureRepaintVersion != _repaintVersion;

    if (needsRecord) {
      _invalidatePictureCache();
      final tierScale = M3xGraphPainter.representativeScaleForLodTier(lodTier);
      final recorderPainter = M3xGraphPainter(
        data: widget.data,
        simulation: sim,
        visibleWorldRect: visibleWorldRect,
        scale: tierScale,
        canvasOffset: _canvasOffset,
        style: resolvedStyle,
        imageCache: _imageCache,
        selectedNodeId: widget.selectedNodeId,
        draggedNodeId: null,
        nodeColors: widget.nodeColors,
        highlightedPath: widget.highlightedPath,
        highlightedIntersection: widget.highlightedIntersection,
        isSettled: true,
        repaintVersion: _repaintVersion,
      );
      _cachedPicture = recorderPainter.recordStaticPicture(
        _canvasSize,
        tierScale,
      );
      _cachedPictureLodTier = lodTier;
      _cachedPictureRepaintVersion = _repaintVersion;
    }

    return _cachedPicture;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final nextSize = constraints.biggest;
        if (nextSize.isFinite && nextSize != _viewportSize) {
          final wasEmpty = _viewportSize.isEmpty;
          _viewportSize = nextSize;
          if (wasEmpty && _simulation != null && !_hasAutoFitted) {
            _hasAutoFitted = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _fitToBounds(animate: false);
            });
          } else if (widget.followSelectedNode &&
              widget.selectedNodeId != null &&
              !_cameraAnimController.isAnimating) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted &&
                  widget.followSelectedNode &&
                  widget.selectedNodeId != null &&
                  !_cameraAnimController.isAnimating) {
                _centerOnSelectedNode(animate: false);
              }
            });
          }
        }

        if (_simulation == null && _isComputingLayout) {
          return widget.loadingWidget ??
              const Center(child: CircularProgressIndicator());
        }

        final scale = _transformController.value
            .getMaxScaleOnAxis()
            .clamp(_minScale, _maxScale);
        final visibleWorldRect = _computeVisibleWorldRect(_viewportSize);
        final resolvedStyle = widget.style ?? const M3xGraphStyle();
        final sim = _simulation;
        final isSettled =
            sim != null && !sim.isActive && _draggedNodeIndex == null;
        final staticPicture = _obtainStaticPicture(
          sim: sim,
          scale: scale,
          visibleWorldRect: visibleWorldRect,
          resolvedStyle: resolvedStyle,
          isSettled: isSettled,
        );

        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _handlePointerDown,
          onPointerMove: _handlePointerMove,
          onPointerUp: _handlePointerUp,
          onPointerCancel: _handlePointerCancel,
          child: InteractiveViewer(
            transformationController: _transformController,
            panEnabled: _draggedNodeIndex == null,
            scaleEnabled: true,
            constrained: false,
            boundaryMargin: const EdgeInsets.all(double.infinity),
            minScale: _minScale,
            maxScale: _maxScale,
            child: RepaintBoundary(
              child: CustomPaint(
                size: _canvasSize,
                painter: M3xGraphPainter(
                  data: widget.data,
                  simulation: sim,
                  visibleWorldRect: visibleWorldRect,
                  scale: scale,
                  canvasOffset: _canvasOffset,
                  style: resolvedStyle,
                  imageCache: _imageCache,
                  selectedNodeId: widget.selectedNodeId,
                  draggedNodeId: _draggedNodeId,
                  nodeColors: widget.nodeColors,
                  highlightedPath: widget.highlightedPath,
                  highlightedIntersection: widget.highlightedIntersection,
                  cachedStaticPicture: staticPicture,
                  isSettled: isSettled,
                  repaintVersion: _repaintVersion,
                  repaint: _paintTick,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
