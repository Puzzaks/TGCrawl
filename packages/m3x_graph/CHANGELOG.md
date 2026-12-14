## 0.1.0

* Initial release of `m3x_graph`.
* Zero-dependency GPU `CustomPainter` force-directed graph visualizer.
* Background `Isolate.run` layout engine with hub-anchored initialization and `O(N)` spatial-hash-grid force refinement.
* Viewport culling, zoom-based Level of Detail (LOD), LRU `ui.Image` avatar sprite cache, and exact center-to-rim directed arrowheads.
* `M3xGraphController` with `fitToBounds()`, `focusOnNode()`, and `resetZoom()`.
* `GraphData.filter()` with minimum edge weight, multi-hop BFS neighborhood extraction, and isolated node pruning.
