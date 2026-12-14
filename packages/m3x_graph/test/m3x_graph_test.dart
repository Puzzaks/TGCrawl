import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:m3x_graph/m3x_graph.dart';

void main() {
  group('GraphData.filter', () {
    test('filters by minEdgeWeight, 1-hop BFS focusNodeId, and pruneIsolated',
        () {
      const data = GraphData(
        nodes: [
          GraphNode(id: 'hub', label: 'Hub', isHub: true),
          GraphNode(id: 'a', label: 'A'),
          GraphNode(id: 'b', label: 'B'),
          GraphNode(id: 'c', label: 'C'),
          GraphNode(id: 'isolated', label: 'Isolated'),
          GraphNode(id: 'lonely-hub', label: 'Lonely Hub', isHub: true),
        ],
        edges: [
          // Strong 1-hop edge from hub -> a
          GraphEdge(sourceId: 'hub', targetId: 'a', weight: 3.0),
          // Weak edge from hub -> b (should be filtered out when minEdgeWeight=2.0)
          GraphEdge(sourceId: 'hub', targetId: 'b', weight: 1.0),
          // Strong 2-hop edge a -> c (outside 1-hop neighborhood of hub)
          GraphEdge(sourceId: 'a', targetId: 'c', weight: 4.0),
        ],
      );

      // 1. minEdgeWeight + 1-hop BFS from 'hub'
      final focusFiltered = data.filter(
        minEdgeWeight: 2.0,
        focusNodeId: 'hub',
        maxHops: 1,
        pruneIsolated: true,
      );

      expect(
        focusFiltered.nodes.map((n) => n.id).toSet(),
        equals({'hub', 'a'}),
      );
      expect(focusFiltered.edges.length, equals(1));
      expect(focusFiltered.edges.first.sourceId, equals('hub'));
      expect(focusFiltered.edges.first.targetId, equals('a'));

      // 2. pruneIsolated without focusNodeId keeps isolated hubs but drops isolated non-hubs
      final pruned = data.filter(
        minEdgeWeight: 2.0,
        pruneIsolated: true,
      );

      expect(
        pruned.nodes.map((n) => n.id).toSet(),
        equals({'hub', 'a', 'c', 'lonely-hub'}),
      );
      expect(pruned.edges.length, equals(2));
    });

    test('filters directed incoming/outgoing neighborhoods and enforces hub-preserving maxNodes cap',
        () {
      const directedChain = GraphData(
        nodes: [
          GraphNode(id: 'up2', label: 'Upstream 2'),
          GraphNode(id: 'up1', label: 'Upstream 1'),
          GraphNode(id: 'focus', label: 'Focus', isHub: true),
          GraphNode(id: 'down1', label: 'Downstream 1'),
          GraphNode(id: 'down2', label: 'Downstream 2'),
        ],
        edges: [
          GraphEdge(sourceId: 'up2', targetId: 'up1', weight: 2.0),
          GraphEdge(sourceId: 'up1', targetId: 'focus', weight: 2.0),
          GraphEdge(sourceId: 'focus', targetId: 'down1', weight: 2.0),
          GraphEdge(sourceId: 'down1', targetId: 'down2', weight: 2.0),
        ],
      );

      final incoming = directedChain.filter(
        focusNodeId: 'focus',
        maxHops: 2,
        direction: GraphFilterDirection.incoming,
      );
      expect(
        incoming.nodes.map((n) => n.id).toSet(),
        equals({'focus', 'up1', 'up2'}),
      );
      expect(
        incoming.edges.map((e) => '${e.sourceId}->${e.targetId}').toSet(),
        equals({'up2->up1', 'up1->focus'}),
      );

      final outgoing = directedChain.filter(
        focusNodeId: 'focus',
        maxHops: 2,
        direction: GraphFilterDirection.outgoing,
      );
      expect(
        outgoing.nodes.map((n) => n.id).toSet(),
        equals({'focus', 'down1', 'down2'}),
      );
      expect(
        outgoing.edges.map((e) => '${e.sourceId}->${e.targetId}').toSet(),
        equals({'focus->down1', 'down1->down2'}),
      );

      // maxNodes retains all hubs first, then fills remaining slots by highest incident edge weight.
      const cappedData = GraphData(
        nodes: [
          GraphNode(id: 'hub1', label: 'Hub 1', isHub: true),
          GraphNode(id: 'hub2', label: 'Hub 2', isHub: true),
          GraphNode(id: 'heavy1', label: 'Heavy 1'),
          GraphNode(id: 'heavy2', label: 'Heavy 2'),
          GraphNode(id: 'light1', label: 'Light 1'),
          GraphNode(id: 'light2', label: 'Light 2'),
        ],
        edges: [
          GraphEdge(sourceId: 'hub1', targetId: 'heavy1', weight: 10.0),
          GraphEdge(sourceId: 'hub1', targetId: 'heavy2', weight: 8.0),
          GraphEdge(sourceId: 'hub1', targetId: 'light1', weight: 2.0),
          GraphEdge(sourceId: 'hub1', targetId: 'light2', weight: 1.0),
        ],
      );

      final capped = cappedData.filter(maxNodes: 4);
      expect(capped.nodes.length, equals(4));
      expect(
        capped.nodes.map((n) => n.id).toSet(),
        equals({'hub1', 'hub2', 'heavy1', 'heavy2'}),
      );
      expect(
        capped.edges.map((e) => '${e.sourceId}->${e.targetId}').toSet(),
        equals({'hub1->heavy1', 'hub1->heavy2'}),
      );
    });
  });

  group('GraphSimulation', () {
    test('steps smoothly, cools to sleep via simulated annealing, and reheats',
        () {
      const data = GraphData(
        nodes: [
          GraphNode(id: 'h', label: 'Hub', isHub: true, radius: 24.0),
          GraphNode(id: 'a', label: 'A', radius: 16.0),
          GraphNode(id: 'b', label: 'B', radius: 16.0),
          GraphNode(id: 'c', label: 'C', radius: 16.0),
        ],
        edges: [
          GraphEdge(sourceId: 'h', targetId: 'a', weight: 2.0),
          GraphEdge(sourceId: 'h', targetId: 'b', weight: 2.0),
          GraphEdge(sourceId: 'h', targetId: 'c', weight: 2.0),
        ],
      );

      final sim = GraphSimulation.fromGraphData(data);
      expect(sim.alpha, equals(1.0));
      expect(sim.isActive, isTrue);

      // Step at 60Hz until simulated annealing cools below alphaMin.
      var steps = 0;
      while (sim.isActive && steps < 600) {
        sim.step(dt: 1.0 / 60.0);
        steps++;
      }

      expect(sim.isActive, isFalse);
      expect(sim.alpha, lessThan(GraphSimulation.alphaMin));
      expect(steps, greaterThanOrEqualTo(12));
      expect(steps, lessThan(500));

      // Reheat wakes the simulation back up.
      sim.reheat(0.55);
      expect(sim.isActive, isTrue);
      expect(sim.alpha, closeTo(0.55, 1e-6));

      // Verify 120Hz dt normalization: 2 steps at 1/120s cools identically to 1 step at 1/60s.
      final sim60 = GraphSimulation.fromGraphData(data)..alpha = 0.8;
      final sim120 = GraphSimulation.fromGraphData(data)..alpha = 0.8;
      sim60.step(dt: 1.0 / 60.0);
      sim120.step(dt: 1.0 / 120.0);
      sim120.step(dt: 1.0 / 120.0);
      expect(sim120.alpha, closeTo(sim60.alpha, 1e-9));
    });

    test('pinNode locks dragged node while pulling connected neighbor elastically',
        () {
      const data = GraphData(
        nodes: [
          GraphNode(id: 'anchor', label: 'Anchor', radius: 20.0),
          GraphNode(id: 'follower', label: 'Follower', radius: 16.0),
        ],
        edges: [
          GraphEdge(sourceId: 'anchor', targetId: 'follower', weight: 4.0),
        ],
      );

      final sim = GraphSimulation.fromGraphData(
        data,
        initialPositions: const {
          'anchor': Offset(0, 0),
          'follower': Offset(180, 0),
        },
      );

      final anchorIdx = sim.indexOf('anchor')!;
      final followerIdx = sim.indexOf('follower')!;

      const dragTarget = Offset(800, 300);
      sim.pinNode(anchorIdx, dragTarget);
      expect(sim.isNodePinned(anchorIdx), isTrue);

      final initialFollowerX = sim.x[followerIdx];
      final initialFollowerY = sim.y[followerIdx];

      for (var i = 0; i < 30; i++) {
        sim.step(dt: 1.0 / 60.0);
      }

      // Pinned node stays fixed at dragTarget with zero displacement.
      expect(sim.x[anchorIdx], equals(dragTarget.dx));
      expect(sim.y[anchorIdx], equals(dragTarget.dy));
      sim.step(dt: 1.0 / 60.0);
      expect(sim.x[anchorIdx], equals(dragTarget.dx));
      expect(sim.y[anchorIdx], equals(dragTarget.dy));

      // Connected follower has been pulled significantly toward dragTarget.
      expect(sim.x[followerIdx], greaterThan(initialFollowerX + 100.0));
      expect(sim.y[followerIdx], greaterThan(initialFollowerY + 40.0));

      // Unpinning releases the node back to physics.
      sim.unpinNode(anchorIdx);
      expect(sim.isNodePinned(anchorIdx), isFalse);
    });

    test('hard circle-circle collision pass separates overlapping nodes cleanly',
        () {
      const config = GraphLayoutConfig(nodePadding: 22.0);
      final nodes = <GraphNode>[
        for (var i = 0; i < 12; i++)
          GraphNode(id: 'n$i', label: 'Node $i', radius: 20.0),
      ];
      // Stack every single node on top of the exact same coordinate!
      final stackedPositions = <String, Offset>{
        for (final n in nodes) n.id: Offset.zero,
      };

      final sim = GraphSimulation.fromGraphData(
        GraphData(nodes: nodes, edges: const []),
        config: config,
        initialPositions: stackedPositions,
      );

      for (var step = 0; step < 80; step++) {
        sim.step(dt: 1.0 / 60.0);
      }

      // Every pair must be separated by at least r1 + r2 + nodePadding.
      const minExpectedDist = 20.0 + 20.0 + 22.0;
      for (var i = 0; i < sim.nodeCount; i++) {
        for (var j = i + 1; j < sim.nodeCount; j++) {
          final dx = sim.x[i] - sim.x[j];
          final dy = sim.y[i] - sim.y[j];
          final dist = math.sqrt(dx * dx + dy * dy);
          expect(
            dist,
            greaterThanOrEqualTo(minExpectedDist - 0.5),
            reason:
                'Nodes $i and $j overlapped: dist=$dist < $minExpectedDist',
          );
        }
      }
    });

    test('preserves existing positions and spawns newcomers near neighbors', () {
      const updatedData = GraphData(
        nodes: [
          GraphNode(id: 'existing', label: 'Existing', radius: 20.0),
          GraphNode(id: 'newcomer', label: 'Newcomer', radius: 16.0),
        ],
        edges: [
          GraphEdge(sourceId: 'existing', targetId: 'newcomer', weight: 2.0),
        ],
      );

      const existingPos = Offset(420.0, -310.0);
      final sim = GraphSimulation.fromGraphData(
        updatedData,
        initialPositions: const {'existing': existingPos},
      );

      expect(sim.positionOfId('existing'), equals(existingPos));
      final newcomerPos = sim.positionOfId('newcomer')!;
      final distFromNeighbor = (newcomerPos - existingPos).distance;
      expect(distFromNeighbor, greaterThan(40.0));
      expect(distFromNeighbor, lessThan(300.0));
    });

    test('settles calmly with zero residual micro-jitter, separated hub bubbles, and in-between bridges',
        () async {
      final nodes = <GraphNode>[
        const GraphNode(id: 'h0', label: 'Hub 0', isHub: true, radius: 24.0),
        const GraphNode(id: 'h1', label: 'Hub 1', isHub: true, radius: 24.0),
        for (var i = 0; i < 20; i++)
          GraphNode(id: 's0_$i', label: 'S0 $i', radius: 14.0),
        for (var i = 0; i < 20; i++)
          GraphNode(id: 's1_$i', label: 'S1 $i', radius: 14.0),
        for (var i = 0; i < 4; i++)
          GraphNode(id: 'bridge_$i', label: 'Bridge $i', radius: 14.0),
      ];
      final edges = <GraphEdge>[
        for (var i = 0; i < 20; i++)
          GraphEdge(sourceId: 'h0', targetId: 's0_$i', weight: 2.0),
        for (var i = 0; i < 20; i++)
          GraphEdge(sourceId: 'h1', targetId: 's1_$i', weight: 2.0),
        for (var i = 0; i < 4; i++) ...[
          GraphEdge(sourceId: 'h0', targetId: 'bridge_$i', weight: 2.0),
          GraphEdge(sourceId: 'h1', targetId: 'bridge_$i', weight: 2.0),
        ],
      ];

      final sim = await GraphSimulation.createWarmInIsolate(
        GraphData(nodes: nodes, edges: edges),
        postWarmUpAlpha: 0.35,
      );

      final prevX = List<double>.filled(sim.nodeCount, 0.0);
      final prevY = List<double>.filled(sim.nodeCount, 0.0);
      var lastStepMaxDisp = double.infinity;

      var steps = 0;
      while (sim.isActive && steps < 300) {
        for (var i = 0; i < sim.nodeCount; i++) {
          prevX[i] = sim.x[i];
          prevY[i] = sim.y[i];
        }
        sim.step(dt: 1.0 / 60.0);
        var stepMaxDisp = 0.0;
        for (var i = 0; i < sim.nodeCount; i++) {
          final dx = sim.x[i] - prevX[i];
          final dy = sim.y[i] - prevY[i];
          final disp = math.sqrt(dx * dx + dy * dy);
          if (disp > stepMaxDisp) stepMaxDisp = disp;
        }
        lastStepMaxDisp = stepMaxDisp;
        steps++;
      }

      // Should settle completely still within ~2 seconds at 60Hz.
      expect(sim.isActive, isFalse);
      expect(steps, lessThan(130));

      // Hubs should remain well-separated rather than collapsing into a ball.
      final h0Pos = sim.positionOfId('h0')!;
      final h1Pos = sim.positionOfId('h1')!;
      final hubDist = (h1Pos - h0Pos).distance;
      expect(hubDist, greaterThan(300.0));

      // Unique satellites stay in their parent hub's bubble.
      for (var i = 0; i < 20; i++) {
        final p0 = sim.positionOfId('s0_$i')!;
        expect((p0 - h0Pos).distance, lessThan((p0 - h1Pos).distance));
        final p1 = sim.positionOfId('s1_$i')!;
        expect((p1 - h1Pos).distance, lessThan((p1 - h0Pos).distance));
      }

      // Shared bridge nodes sit in-between the two hubs.
      final minHubX = math.min(h0Pos.dx, h1Pos.dx);
      final maxHubX = math.max(h0Pos.dx, h1Pos.dx);
      for (var i = 0; i < 4; i++) {
        final pb = sim.positionOfId('bridge_$i')!;
        expect(pb.dx, greaterThan(minHubX));
        expect(pb.dx, lessThan(maxHubX));
      }

      // Final step before sleep should have small, damped per-step displacement
      // well below ForceAtlas2's ksMax cap (10.0).
      expect(lastStepMaxDisp, lessThan(5.0));
    });

    test('keeps 2+ hub bridge nodes between dense satellite bubbles during warm-up',
        () async {
      final nodes = <GraphNode>[
        const GraphNode(id: 'h0', label: 'Hub 0', isHub: true, radius: 24.0),
        const GraphNode(id: 'h1', label: 'Hub 1', isHub: true, radius: 24.0),
        for (var i = 0; i < 60; i++)
          GraphNode(id: 's0_$i', label: 'S0 $i', radius: 14.0),
        for (var i = 0; i < 60; i++)
          GraphNode(id: 's1_$i', label: 'S1 $i', radius: 14.0),
        for (var i = 0; i < 6; i++)
          GraphNode(id: 'bridge_$i', label: 'Bridge $i', radius: 14.0),
      ];
      final edges = <GraphEdge>[
        for (var i = 0; i < 60; i++)
          GraphEdge(sourceId: 'h0', targetId: 's0_$i', weight: 2.0),
        for (var i = 0; i < 60; i++)
          GraphEdge(sourceId: 'h1', targetId: 's1_$i', weight: 2.0),
        for (var i = 0; i < 6; i++) ...[
          GraphEdge(sourceId: 'h0', targetId: 'bridge_$i', weight: 2.0),
          GraphEdge(sourceId: 'h1', targetId: 'bridge_$i', weight: 2.0),
        ],
      ];

      final sim = await GraphSimulation.createWarmInIsolate(
        GraphData(nodes: nodes, edges: edges),
        warmUpIterations: 120,
      );

      final h0 = sim.positionOfId('h0')!;
      final h1 = sim.positionOfId('h1')!;
      final mid = Offset((h0.dx + h1.dx) * 0.5, (h0.dy + h1.dy) * 0.5);
      final halfHubDist = (h1 - h0).distance * 0.5;

      for (var i = 0; i < 6; i++) {
        final pb = sim.positionOfId('bridge_$i')!;
        expect(
          (pb - mid).distance,
          lessThan(halfHubDist),
          reason:
              'Bridge node bridge_$i was pushed outside the hub corridor: '
              'distFromMid=${(pb - mid).distance}, halfHubDist=$halfHubDist',
        );
      }
    });
  });

  group('NodeImageCache', () {
    test('uses dense-graph defaults (1500 entries at 64px)', () {
      final cache = NodeImageCache();
      addTearDown(cache.dispose);
      expect(cache.maxEntries, equals(1500));
      expect(cache.targetSize, equals(64));
    });
  });

  group('computeGraphLayout', () {
    test('lays out a 1,500-node, 1,900-edge hub-and-spoke graph cleanly',
        () async {
      const totalNodes = 1500;
      const hubCount = 15;
      const targetEdges = 1900;

      final nodes = <GraphNode>[
        for (var i = 0; i < totalNodes; i++)
          GraphNode(
            id: 'n$i',
            label: i < hubCount ? 'Hub $i' : 'Node $i',
            radius: i < hubCount ? 24.0 : 12.0,
            isHub: i < hubCount,
          ),
      ];

      final edges = <GraphEdge>[];

      // Connect each non-hub node to a primary hub (1,485 edges).
      for (var i = hubCount; i < totalNodes; i++) {
        final hubIdx = i % hubCount;
        edges.add(
          GraphEdge(
            sourceId: 'n$hubIdx',
            targetId: 'n$i',
            weight: 1.0 + (i % 5),
          ),
        );
      }

      // Add hub-to-hub backbone edges (15 edges -> 1,500 total).
      for (var h = 0; h < hubCount; h++) {
        edges.add(
          GraphEdge(
            sourceId: 'n$h',
            targetId: 'n${(h + 1) % hubCount}',
            weight: 5.0,
          ),
        );
      }

      // Add cross-hub bridge edges up to exactly 1,900 edges.
      var idx = hubCount;
      while (edges.length < targetEdges) {
        final secondHub = (idx + 3) % hubCount;
        edges.add(
          GraphEdge(
            sourceId: 'n$idx',
            targetId: 'n$secondHub',
            weight: 2.0,
          ),
        );
        idx++;
      }

      expect(nodes.length, equals(1500));
      expect(edges.length, equals(1900));

      final data = GraphData(nodes: nodes, edges: edges);
      final result = await computeGraphLayout(data);

      expect(result.positions.length, equals(totalNodes));
      for (final node in nodes) {
        final pos = result.positions[node.id];
        expect(pos, isNotNull, reason: 'Missing position for ${node.id}');
        expect(pos!.dx.isFinite, isTrue, reason: 'Non-finite dx for ${node.id}');
        expect(pos.dy.isFinite, isTrue, reason: 'Non-finite dy for ${node.id}');
      }

      expect(result.bounds.isEmpty, isFalse);
      expect(result.bounds.width, greaterThan(0));
      expect(result.bounds.height, greaterThan(0));
      expect(result.computeTime.inMilliseconds, greaterThanOrEqualTo(0));
    });
  });

  group('GraphAnalytics', () {
    test('detects 2 communities cleanly for two cliques linked by a weak bridge',
        () async {
      final nodes = <GraphNode>[
        for (var i = 0; i < 5; i++) GraphNode(id: 'a$i', label: 'A$i'),
        for (var i = 0; i < 5; i++) GraphNode(id: 'b$i', label: 'B$i'),
      ];
      final edges = <GraphEdge>[
        for (var i = 0; i < 5; i++)
          for (var j = i + 1; j < 5; j++) ...[
            GraphEdge(sourceId: 'a$i', targetId: 'a$j', weight: 5.0),
            GraphEdge(sourceId: 'b$i', targetId: 'b$j', weight: 5.0),
          ],
        const GraphEdge(sourceId: 'a0', targetId: 'b0', weight: 0.5),
      ];

      final analytics = await computeGraphAnalytics(
        GraphData(nodes: nodes, edges: edges),
      );

      expect(analytics.communityCount, equals(2));
      expect(analytics.communitySizes, equals({0: 5, 1: 5}));

      final commA = analytics.nodeCommunity['a0'];
      final commB = analytics.nodeCommunity['b0'];
      expect(commA, isNotNull);
      expect(commB, isNotNull);
      expect(commA, isNot(equals(commB)));

      for (var i = 0; i < 5; i++) {
        expect(analytics.nodeCommunity['a$i'], equals(commA));
        expect(analytics.nodeCommunity['b$i'], equals(commB));
      }
      expect(
        analytics.colorForNode('a0'),
        isNot(equals(analytics.colorForNode('b0'))),
      );
    });

    test('computes highest inDegree and pageRank for a star authority node',
        () async {
      const data = GraphData(
        nodes: [
          GraphNode(id: 'authority', label: 'Authority', isHub: true),
          GraphNode(id: 'f0', label: 'Feeder 0'),
          GraphNode(id: 'f1', label: 'Feeder 1'),
          GraphNode(id: 'f2', label: 'Feeder 2'),
          GraphNode(id: 'f3', label: 'Feeder 3'),
          GraphNode(id: 'f4', label: 'Feeder 4'),
        ],
        edges: [
          GraphEdge(sourceId: 'f0', targetId: 'authority', weight: 2.0),
          GraphEdge(sourceId: 'f1', targetId: 'authority', weight: 2.0),
          GraphEdge(sourceId: 'f2', targetId: 'authority', weight: 2.0),
          GraphEdge(sourceId: 'f3', targetId: 'authority', weight: 2.0),
          GraphEdge(sourceId: 'f4', targetId: 'authority', weight: 2.0),
        ],
      );

      final analytics = await computeGraphAnalytics(data);

      expect(analytics.inDegree['authority'], equals(10.0));
      expect(analytics.outDegree['authority'], equals(0.0));
      expect(analytics.pageRank['authority'], closeTo(1.0, 1e-9));
      expect(
        analytics.normalizedMetric('authority', GraphSizeMetric.inDegree),
        closeTo(1.0, 1e-9),
      );
      expect(
        analytics.normalizedMetric('authority', GraphSizeMetric.pageRank),
        closeTo(1.0, 1e-9),
      );

      for (var i = 0; i < 5; i++) {
        final id = 'f$i';
        expect(analytics.inDegree[id], equals(0.0));
        expect(analytics.outDegree[id], equals(2.0));
        expect(
          analytics.pageRank[id]!,
          lessThan(analytics.pageRank['authority']!),
        );
      }
    });

    test('findShortestPath returns exact A -> B -> C path and notFound for disconnected nodes',
        () {
      const data = GraphData(
        nodes: [
          GraphNode(id: 'A', label: 'A'),
          GraphNode(id: 'B', label: 'B'),
          GraphNode(id: 'C', label: 'C'),
          GraphNode(id: 'D', label: 'D (Disconnected)'),
        ],
        edges: [
          GraphEdge(sourceId: 'A', targetId: 'B', weight: 3.0),
          GraphEdge(sourceId: 'B', targetId: 'C', weight: 3.0),
        ],
      );

      final path = findShortestPath(data, 'A', 'C');
      expect(path.isFound, isTrue);
      expect(path.nodeIds, equals(['A', 'B', 'C']));
      expect(path.edgeKeys, equals({'A->B', 'B->C'}));

      final directedReverse = findShortestPath(data, 'C', 'A', directed: true);
      expect(directedReverse.isFound, isFalse);

      final disconnected = findShortestPath(data, 'A', 'D');
      expect(disconnected.isFound, isFalse);
      expect(disconnected.nodeIds, isEmpty);
      expect(disconnected.edgeKeys, isEmpty);
    });

    test('findCommonNeighbors computes 2-anchor and 3-anchor intersections with edgeKeys and combined weights',
        () {
      const data = GraphData(
        nodes: [
          GraphNode(id: 'a1', label: 'Anchor 1', isHub: true),
          GraphNode(id: 'a2', label: 'Anchor 2', isHub: true),
          GraphNode(id: 'a3', label: 'Anchor 3', isHub: true),
          GraphNode(id: 'shared12', label: 'Shared 1-2'),
          GraphNode(id: 'sharedAll', label: 'Shared All'),
          GraphNode(id: 'only1', label: 'Only 1'),
          GraphNode(id: 'only3', label: 'Only 3'),
        ],
        edges: [
          // Direct edge between anchors a1 and a2
          GraphEdge(sourceId: 'a1', targetId: 'a2', weight: 4.0),
          // shared12 connected to a1 (outgoing + incoming) and a2 (incoming)
          GraphEdge(sourceId: 'a1', targetId: 'shared12', weight: 3.0),
          GraphEdge(sourceId: 'shared12', targetId: 'a1', weight: 1.5),
          GraphEdge(sourceId: 'shared12', targetId: 'a2', weight: 2.5),
          // sharedAll connected to a1, a2, and a3
          GraphEdge(sourceId: 'a1', targetId: 'sharedAll', weight: 5.0),
          GraphEdge(sourceId: 'a2', targetId: 'sharedAll', weight: 6.0),
          GraphEdge(sourceId: 'sharedAll', targetId: 'a3', weight: 7.0),
          // Unique non-shared neighbors
          GraphEdge(sourceId: 'a1', targetId: 'only1', weight: 10.0),
          GraphEdge(sourceId: 'a3', targetId: 'only3', weight: 9.0),
        ],
      );

      // Fewer than 2 anchors -> GraphIntersectionResult.empty
      final singleAnchor = findCommonNeighbors(data, const {'a1'});
      expect(singleAnchor.isActive, isFalse);
      expect(singleAnchor.anchorIds, isEmpty);
      expect(singleAnchor.commonNodeIds, isEmpty);
      expect(singleAnchor.edgeKeys, isEmpty);
      expect(singleAnchor.commonCombinedWeights, isEmpty);

      // 2-anchor intersection: {a1, a2}
      final twoAnchor = findCommonNeighbors(data, const {'a1', 'a2'});
      expect(twoAnchor.isActive, isTrue);
      expect(twoAnchor.anchorIds, equals({'a1', 'a2'}));
      expect(twoAnchor.commonNodeIds, equals({'shared12', 'sharedAll'}));
      expect(
        twoAnchor.edgeKeys,
        equals({
          'a1->a2',
          'a1->shared12',
          'shared12->a1',
          'shared12->a2',
          'a1->sharedAll',
          'a2->sharedAll',
        }),
      );
      expect(
        twoAnchor.commonCombinedWeights['shared12'],
        closeTo(3.0 + 1.5 + 2.5, 1e-9),
      );
      expect(
        twoAnchor.commonCombinedWeights['sharedAll'],
        closeTo(5.0 + 6.0, 1e-9),
      );
      expect(twoAnchor.commonCombinedWeights.containsKey('only1'), isFalse);

      // 3-anchor intersection: {a1, a2, a3}
      final threeAnchor = findCommonNeighbors(data, const {'a1', 'a2', 'a3'});
      expect(threeAnchor.isActive, isTrue);
      expect(threeAnchor.anchorIds, equals({'a1', 'a2', 'a3'}));
      expect(threeAnchor.commonNodeIds, equals({'sharedAll'}));
      expect(
        threeAnchor.edgeKeys,
        equals({
          'a1->a2',
          'a1->sharedAll',
          'a2->sharedAll',
          'sharedAll->a3',
        }),
      );
      expect(
        threeAnchor.commonCombinedWeights,
        equals({'sharedAll': 18.0}),
      );
    });
  });
}
