import 'dart:math' as math;
import 'dart:typed_data';

/// Flat arena-allocated Barnes-Hut Quadtree for $O(N \log N)$ ForceAtlas2
/// repulsion with zero per-step Dart object allocations.
///
/// Each quadtree cell is stored across parallel typed arrays indexed by
/// `[0 .. _cellCount - 1]`. Once the arena grows to accommodate the graph on
/// the first step, subsequent [build] and [applyRepulsion] calls allocate zero
/// heap objects.
class BarnesHutQuadtree {
  BarnesHutQuadtree({int initialCapacity = 256})
      : _capacity = initialCapacity < 64 ? 64 : initialCapacity {
    _minX = Float64List(_capacity);
    _minY = Float64List(_capacity);
    _size = Float64List(_capacity);
    _comX = Float64List(_capacity);
    _comY = Float64List(_capacity);
    _mass = Float64List(_capacity);
    _children = Int32List(_capacity * 4);
    _nodeIdx = Int32List(_capacity);
    _stack = Int32List(256);
  }

  /// Maximum subdivision depth to guard against coincident or near-coincident
  /// node positions.
  static const int maxDepth = 24;

  static const int _emptyLeaf = -1;
  static const int _internalCell = -2;
  static const int _coincidentLeaf = -3;

  int _capacity;
  int _cellCount = 0;

  late Float64List _minX;
  late Float64List _minY;
  late Float64List _size;
  late Float64List _comX;
  late Float64List _comY;
  late Float64List _mass;

  /// Four child cell indices per cell (`NW = 0, NE = 1, SW = 2, SE = 3`),
  /// or `-1` when a quadrant is empty.
  late Int32List _children;

  /// Cell state:
  /// - `>= 0`: single-node leaf storing that node's dense index
  /// - `-1`: empty leaf
  /// - `-2`: internal cell with children in [_children]
  /// - `-3`: max-depth leaf aggregating multiple coincident nodes
  late Int32List _nodeIdx;

  /// Reusable traversal stack for iterative [applyRepulsion].
  late Int32List _stack;

  /// Number of cells currently allocated in the tree.
  int get cellCount => _cellCount;

  /// Rebuilds the quadtree in-place from node coordinates [x], [y] and [mass].
  void build(
    int nodeCount,
    Float64List x,
    Float64List y,
    Float64List mass,
  ) {
    _cellCount = 0;
    if (nodeCount <= 0) return;

    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = double.negativeInfinity;
    var maxY = double.negativeInfinity;

    for (var i = 0; i < nodeCount; i++) {
      final px = x[i];
      final py = y[i];
      if (!px.isFinite || !py.isFinite) continue;
      if (px < minX) minX = px;
      if (py < minY) minY = py;
      if (px > maxX) maxX = px;
      if (py > maxY) maxY = py;
    }

    if (!minX.isFinite || !minY.isFinite) return;

    final spanX = maxX - minX;
    final spanY = maxY - minY;
    var span = spanX > spanY ? spanX : spanY;
    if (span < 1.0) span = 1.0;

    final pad = span * 0.01 + 1.0;
    _allocCell(minX - pad, minY - pad, span + pad * 2.0);

    for (var i = 0; i < nodeCount; i++) {
      final px = x[i];
      final py = y[i];
      if (!px.isFinite || !py.isFinite) continue;
      _insert(i, px, py, mass[i], x, y, mass);
    }

    // Normalize accumulated weighted positions into centers of mass.
    for (var c = 0; c < _cellCount; c++) {
      final m = _mass[c];
      if (m > 0.0) {
        final invM = 1.0 / m;
        _comX[c] *= invM;
        _comY[c] *= invM;
      }
    }
  }

  /// Accumulates ForceAtlas2 repulsion forces on [nodeIdx] into `fx[nodeIdx]`
  /// and `fy[nodeIdx]` via iterative stack-based Barnes-Hut traversal.
  void applyRepulsion(
    int nodeIdx,
    double xi,
    double yi,
    double mi,
    double ri,
    double theta,
    double scalingRatio,
    bool adjustSizes,
    double nodePadding,
    Float64List radii,
    Float64List fx,
    Float64List fy,
  ) {
    if (_cellCount == 0) return;

    final thetaSq = theta * theta;
    final kMi = scalingRatio * mi;
    var accFx = 0.0;
    var accFy = 0.0;

    var sp = 0;
    _stack[sp++] = 0;

    while (sp > 0) {
      final cell = _stack[--sp];
      final state = _nodeIdx[cell];

      if (state == _emptyLeaf) continue;

      if (state >= 0) {
        // Single-node leaf.
        if (state == nodeIdx) continue;
        final dx = xi - _comX[cell];
        final dy = yi - _comY[cell];
        final distSq = dx * dx + dy * dy;
        final mj = _mass[cell];

        if (adjustSizes) {
          final dist = math.sqrt(distSq);
          final dPrime = dist - (ri + radii[state] + nodePadding);
          if (dPrime > 0.0) {
            final factor = (kMi * mj) / (dPrime * dist);
            accFx += dx * factor;
            accFy += dy * factor;
          } else {
            // Canonical ForceAtlas2 anti-overlap repulsion: 100 * kr * m_u * m_v.
            if (dist < 1e-6) {
              final angle =
                  ((nodeIdx * 31 + state * 17) & 255) * (2.0 * math.pi / 256.0);
              final mag = 100.0 * kMi * mj;
              accFx += math.cos(angle) * mag;
              accFy += math.sin(angle) * mag;
            } else {
              final factor = (100.0 * kMi * mj) / dist;
              accFx += dx * factor;
              accFy += dy * factor;
            }
          }
        } else {
          if (distSq < 1e-6) {
            final angle =
                ((nodeIdx * 31 + state * 17) & 255) * (2.0 * math.pi / 256.0);
            final mag = kMi * mj;
            accFx += math.cos(angle) * mag;
            accFy += math.sin(angle) * mag;
          } else {
            final factor = (kMi * mj) / distSq;
            accFx += dx * factor;
            accFy += dy * factor;
          }
        }
        continue;
      }

      if (state == _coincidentLeaf) {
        // Multi-node leaf at maxDepth.
        final dx = xi - _comX[cell];
        final dy = yi - _comY[cell];
        final distSq = dx * dx + dy * dy;
        final mCell = _mass[cell];
        if (distSq < 1e-6) {
          final otherMass = mCell - mi;
          if (otherMass > 0.0) {
            final angle =
                ((nodeIdx * 37 + cell * 17) & 255) * (2.0 * math.pi / 256.0);
            final mag = (adjustSizes ? 100.0 : 1.0) * kMi * otherMass;
            accFx += math.cos(angle) * mag;
            accFy += math.sin(angle) * mag;
          }
        } else {
          final factor = (kMi * mCell) / distSq;
          accFx += dx * factor;
          accFy += dy * factor;
        }
        continue;
      }

      // Internal cell: test Barnes-Hut opening criterion (size / dist < theta).
      final dx = xi - _comX[cell];
      final dy = yi - _comY[cell];
      final distSq = dx * dx + dy * dy;
      final size = _size[cell];

      if (distSq > 1e-12 && size * size < thetaSq * distSq) {
        final factor = (kMi * _mass[cell]) / distSq;
        accFx += dx * factor;
        accFy += dy * factor;
      } else {
        if (sp + 4 > _stack.length) {
          _growStack();
        }
        final base = cell << 2;
        final c0 = _children[base];
        final c1 = _children[base + 1];
        final c2 = _children[base + 2];
        final c3 = _children[base + 3];
        if (c0 != -1) _stack[sp++] = c0;
        if (c1 != -1) _stack[sp++] = c1;
        if (c2 != -1) _stack[sp++] = c2;
        if (c3 != -1) _stack[sp++] = c3;
      }
    }

    fx[nodeIdx] += accFx;
    fy[nodeIdx] += accFy;
  }

  void _insert(
    int nodeIdx,
    double px,
    double py,
    double pm,
    Float64List x,
    Float64List y,
    Float64List mass,
  ) {
    var cell = 0;
    var depth = 0;

    while (true) {
      final state = _nodeIdx[cell];

      if (state == _emptyLeaf) {
        _nodeIdx[cell] = nodeIdx;
        _mass[cell] = pm;
        _comX[cell] = px * pm;
        _comY[cell] = py * pm;
        return;
      }

      _mass[cell] += pm;
      _comX[cell] += px * pm;
      _comY[cell] += py * pm;

      if (depth >= maxDepth || state == _coincidentLeaf) {
        _nodeIdx[cell] = _coincidentLeaf;
        return;
      }

      if (state >= 0) {
        // Subdivide leaf: convert to internal cell and push existing node down.
        _nodeIdx[cell] = _internalCell;
        final ex = x[state];
        final ey = y[state];
        final em = mass[state];
        final exChild = _getOrCreateChild(cell, ex, ey);
        _nodeIdx[exChild] = state;
        _mass[exChild] = em;
        _comX[exChild] = ex * em;
        _comY[exChild] = ey * em;
      }

      cell = _getOrCreateChild(cell, px, py);
      depth++;
    }
  }

  int _getOrCreateChild(int parent, double px, double py) {
    final half = _size[parent] * 0.5;
    final pMinX = _minX[parent];
    final pMinY = _minY[parent];
    final midX = pMinX + half;
    final midY = pMinY + half;

    final east = px >= midX ? 1 : 0;
    final south = py >= midY ? 2 : 0;
    final quad = east | south;
    final slot = (parent << 2) + quad;

    final existing = _children[slot];
    if (existing != -1) return existing;

    final child = _allocCell(
      east == 1 ? midX : pMinX,
      south == 2 ? midY : pMinY,
      half,
    );
    _children[slot] = child;
    return child;
  }

  int _allocCell(double minX, double minY, double size) {
    if (_cellCount >= _capacity) {
      _growArena();
    }
    final idx = _cellCount++;
    _minX[idx] = minX;
    _minY[idx] = minY;
    _size[idx] = size;
    _comX[idx] = 0.0;
    _comY[idx] = 0.0;
    _mass[idx] = 0.0;
    _nodeIdx[idx] = _emptyLeaf;
    final base = idx << 2;
    _children[base] = -1;
    _children[base + 1] = -1;
    _children[base + 2] = -1;
    _children[base + 3] = -1;
    return idx;
  }

  void _growArena() {
    final nextCapacity = _capacity * 2;
    _minX = _copyFloat64(_minX, nextCapacity);
    _minY = _copyFloat64(_minY, nextCapacity);
    _size = _copyFloat64(_size, nextCapacity);
    _comX = _copyFloat64(_comX, nextCapacity);
    _comY = _copyFloat64(_comY, nextCapacity);
    _mass = _copyFloat64(_mass, nextCapacity);
    _children = _copyInt32(_children, nextCapacity * 4);
    _nodeIdx = _copyInt32(_nodeIdx, nextCapacity);
    _capacity = nextCapacity;
  }

  void _growStack() {
    _stack = _copyInt32(_stack, _stack.length * 2);
  }

  static Float64List _copyFloat64(Float64List src, int nextLength) {
    final dst = Float64List(nextLength);
    dst.setRange(0, src.length, src);
    return dst;
  }

  static Int32List _copyInt32(Int32List src, int nextLength) {
    final dst = Int32List(nextLength);
    dst.setRange(0, src.length, src);
    return dst;
  }
}
