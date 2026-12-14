# m3x_graph

A high-performance, zero-third-party-dependency GPU Canvas force-directed graph visualizer for Flutter.

## Features

- **Zero Third-Party Dependencies**: Built purely on Flutter's `dart:ui`, `dart:isolate`, and `CustomPainter`.
- **Background Isolate Layout**: Runs hub-anchored initialization and `O(N)` spatial-hash-grid force refinement in `Isolate.run` so the UI stays at 60/120 FPS even with 1,500+ nodes.
- **Viewport Culling & Zoom LOD**: Skips off-screen geometry and dynamically adapts detail across zoom levels (fast dots when zoomed out, directed arrowheads at mid-zoom, circular avatar sprites and pill labels when zoomed in).
- **Exact Center-to-Rim Arrows**: Computes exact node rim intersections so edge lines and arrowheads terminate cleanly at each node's border.
- **Selection Highlighting**: Dims unrelated nodes and edges while highlighting the selected node, incident edges, and direct neighbors.
- **LRU Avatar Cache**: Decodes local node images asynchronously at bounded resolution with automatic `ui.Image.dispose()` eviction.
- **Graph Filtering**: Filter graphs by minimum edge weight, N-hop BFS neighborhood around a focus node, and isolated node pruning.

## Usage

```dart
import 'package:flutter/material.dart';
import 'package:m3x_graph/m3x_graph.dart';

class GraphPage extends StatefulWidget {
  const GraphPage({super.key});

  @override
  State<GraphPage> createState() => _GraphPageState();
}

class _GraphPageState extends State<GraphPage> {
  final _controller = M3xGraphController();
  String? _selectedId;

  final _data = const GraphData(
    nodes: [
      GraphNode(id: 'hub-1', label: 'Core Hub', radius: 24, isHub: true),
      GraphNode(id: 'n-1', label: 'Node A'),
      GraphNode(id: 'n-2', label: 'Node B'),
    ],
    edges: [
      GraphEdge(sourceId: 'hub-1', targetId: 'n-1', weight: 3.0),
      GraphEdge(sourceId: 'hub-1', targetId: 'n-2', weight: 1.5),
    ],
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: M3xGraphView(
        data: _data,
        controller: _controller,
        selectedNodeId: _selectedId,
        onNodeTap: (node) => setState(() => _selectedId = node?.id),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _controller.fitToBounds,
        child: const Icon(Icons.center_focus_strong),
      ),
    );
  }
}
```
