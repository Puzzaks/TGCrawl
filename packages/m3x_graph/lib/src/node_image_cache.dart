import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:ui' as ui;

/// Bounded LRU cache for decoding local node avatar images into [ui.Image]s.
///
/// Images are decoded asynchronously at [targetSize]x[targetSize] to keep GPU
/// texture memory bounded. Concurrent decodes are throttled to avoid disk/codec
/// I/O spikes while panning, and completion notifications are micro-batched so
/// multiple finished images trigger a single repaint. Evicted and disposed
/// entries automatically call [ui.Image.dispose].
class NodeImageCache {
  NodeImageCache({
    this.maxEntries = 1500,
    this.targetSize = 64,
    this.onImageLoaded,
  });

  static const int _maxConcurrentLoads = 6;
  static const Duration _notifyDebounce = Duration(milliseconds: 16);

  /// Maximum number of decoded [ui.Image] instances retained simultaneously.
  final int maxEntries;

  /// Target decode width and height in physical pixels.
  final int targetSize;

  /// Callback invoked on the UI isolate when one or more images finish decoding.
  final ui.VoidCallback? onImageLoaded;

  final LinkedHashMap<String, ui.Image> _cache =
      LinkedHashMap<String, ui.Image>();
  final Set<String> _pinned = <String>{};
  final Set<String> _inFlight = <String>{};
  final LinkedHashSet<String> _pending = LinkedHashSet<String>();
  final Set<String> _failed = <String>{};
  Timer? _notifyTimer;
  bool _disposed = false;

  /// Returns the cached [ui.Image] for [path] if available, or queues an
  /// asynchronous decode (throttled to [_maxConcurrentLoads] concurrent tasks)
  /// and returns `null` until ready.
  ///
  /// When [pin] is `true`, the image is protected from LRU eviction (ideal for
  /// hub avatars on graphs larger than [maxEntries]).
  ui.Image? getImage(String path, {bool pin = false}) {
    if (_disposed || path.isEmpty) return null;
    if (pin) {
      _pinned.add(path);
    }

    final existing = _cache.remove(path);
    if (existing != null) {
      // Refresh LRU position to most-recently-used.
      _cache[path] = existing;
      return existing;
    }

    if (_inFlight.contains(path) ||
        _pending.contains(path) ||
        _failed.contains(path)) {
      return null;
    }

    if (_inFlight.length < _maxConcurrentLoads) {
      _inFlight.add(path);
      _loadAsync(path);
    } else {
      _pending.add(path);
    }
    return null;
  }

  void _drainQueue() {
    while (!_disposed &&
        _inFlight.length < _maxConcurrentLoads &&
        _pending.isNotEmpty) {
      final nextPath = _pending.first;
      _pending.remove(nextPath);
      if (_cache.containsKey(nextPath) ||
          _inFlight.contains(nextPath) ||
          _failed.contains(nextPath)) {
        continue;
      }
      _inFlight.add(nextPath);
      _loadAsync(nextPath);
    }
  }

  void _scheduleNotify() {
    if (_disposed || onImageLoaded == null) return;
    if (_notifyTimer?.isActive ?? false) return;
    _notifyTimer = Timer(_notifyDebounce, () {
      _notifyTimer = null;
      if (!_disposed) {
        onImageLoaded?.call();
      }
    });
  }

  Future<void> _loadAsync(String path) async {
    try {
      final file = File(path);
      if (!await file.exists()) {
        _markFailed(path);
        return;
      }
      if (_disposed) return;

      final bytes = await file.readAsBytes();
      if (_disposed || bytes.isEmpty) {
        return;
      }

      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: targetSize,
        targetHeight: targetSize,
      );
      final frame = await codec.getNextFrame();
      codec.dispose();

      final image = frame.image;
      if (_disposed) {
        image.dispose();
        return;
      }

      final previous = _cache.remove(path);
      previous?.dispose();
      _cache[path] = image;
      _evictIfNeeded();
      _scheduleNotify();
    } catch (_) {
      _markFailed(path);
    } finally {
      _inFlight.remove(path);
      _drainQueue();
    }
  }

  void _markFailed(String path) {
    if (_failed.length > 512) {
      _failed.clear();
    }
    _failed.add(path);
  }

  void _evictIfNeeded() {
    if (_cache.length <= maxEntries) return;
    while (_cache.length > maxEntries && _cache.isNotEmpty) {
      String? evictKey;
      for (final key in _cache.keys) {
        if (!_pinned.contains(key)) {
          evictKey = key;
          break;
        }
      }
      if (evictKey == null) break;
      final oldestImage = _cache.remove(evictKey);
      oldestImage?.dispose();
    }
  }

  /// Disposes all cached [ui.Image] textures and prevents future loads.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _notifyTimer?.cancel();
    _notifyTimer = null;
    for (final image in _cache.values) {
      image.dispose();
    }
    _cache.clear();
    _pinned.clear();
    _inFlight.clear();
    _pending.clear();
    _failed.clear();
  }
}
