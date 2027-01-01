import CoreGraphics
import Foundation
import Testing
@testable import TailDroidCore

@Suite("RadialMenuTests")
struct RadialMenuTests {
    // MARK: - Helpers

    private func makeSegments(count: Int, ringIndex: Int = 0, weight: Double = 1.0) -> [RadialSegment] {
        (0..<count).map { index in
            RadialSegment(
                label: "Item \(index)",
                sfSymbol: "circle",
                action: .home,
                weight: weight,
                ringIndex: ringIndex
            )
        }
    }

    private func makeTempStoreURL() -> (directory: URL, fileURL: URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("RadialMenuTests-\(UUID().uuidString)", isDirectory: true)
        return (dir, dir.appendingPathComponent("radial_menus.json", isDirectory: false))
    }

    // MARK: - 1. Radial Geometry Calculations

    @Test(arguments: [3, 8, 12, 16])
    func layoutComputesContinuousFullCircleForArbitrarySegmentCounts(count: Int) {
        let segments = makeSegments(count: count)
        let appearance = RadialMenuAppearance(outerRadius: 160, innerRadius: 48)
        let layouts = RadialMenuEngine.computeLayout(
            segments: segments,
            appearance: appearance,
            context: .empty
        )

        #expect(layouts.count == count)

        let expectedSpan = (2.0 * .pi) / Double(count)
        for index in 0..<count {
            let layout = layouts[index]
            let span = layout.endAngle - layout.startAngle
            #expect(abs(span - expectedSpan) < 1e-9)
            #expect(abs(layout.midAngle - (layout.startAngle + layout.endAngle) * 0.5) < 1e-9)
            #expect(abs(layout.innerRadius - 48.0) < 1e-9)
            #expect(abs(layout.outerRadius - 160.0) < 1e-9)

            if index + 1 < count {
                #expect(abs(layout.endAngle - layouts[index + 1].startAngle) < 1e-9)
            }
        }

        let totalSpan = layouts.reduce(0.0) { $0 + ($1.endAngle - $1.startAngle) }
        #expect(abs(totalSpan - (2.0 * .pi)) < 1e-9)
    }

    @Test
    func layoutEmptySegmentsReturnsEmptyArray() {
        let layouts = RadialMenuEngine.computeLayout(
            segments: [],
            appearance: RadialMenuAppearance(),
            context: .empty
        )
        #expect(layouts.isEmpty)
    }

    @Test
    func layoutRespectsVariableSegmentWeights() {
        let segments = [
            RadialSegment(label: "Quarter", sfSymbol: "1.circle", action: .home, weight: 1.0),
            RadialSegment(label: "Half", sfSymbol: "2.circle", action: .back, weight: 2.0),
            RadialSegment(label: "Quarter2", sfSymbol: "3.circle", action: .recents, weight: 1.0)
        ]
        let layouts = RadialMenuEngine.computeLayout(
            segments: segments,
            appearance: RadialMenuAppearance(),
            context: .empty
        )

        #expect(layouts.count == 3)
        let span0 = layouts[0].endAngle - layouts[0].startAngle
        let span1 = layouts[1].endAngle - layouts[1].startAngle
        let span2 = layouts[2].endAngle - layouts[2].startAngle

        #expect(abs(span0 - (.pi / 2.0)) < 1e-9)
        #expect(abs(span1 - .pi) < 1e-9)
        #expect(abs(span2 - (.pi / 2.0)) < 1e-9)
    }

    @Test
    func layoutClampsSegmentWeightsToAllowedRange() {
        let tiny = RadialSegment(label: "Tiny", sfSymbol: "circle", weight: 0.01)
        let huge = RadialSegment(label: "Huge", sfSymbol: "circle", weight: 99.0)
        let nanWeight = RadialSegment(label: "NaN", sfSymbol: "circle", weight: .nan)

        #expect(tiny.weight == RadialSegment.weightRange.lowerBound)
        #expect(huge.weight == RadialSegment.weightRange.upperBound)
        #expect(nanWeight.weight == 1.0)
    }

    @Test
    func layoutPartitionsMultiRingRadiiWithoutOverlap() {
        let innerSegments = makeSegments(count: 6, ringIndex: 0)
        let outerSegments = makeSegments(count: 4, ringIndex: 1)
        let appearance = RadialMenuAppearance(outerRadius: 180, innerRadius: 44)

        let layouts = RadialMenuEngine.computeLayout(
            segments: innerSegments + outerSegments,
            appearance: appearance,
            context: .empty
        )

        let ring0Layouts = layouts.filter { $0.segment.ringIndex == 0 }
        let ring1Layouts = layouts.filter { $0.segment.ringIndex == 1 }

        #expect(ring0Layouts.count == 6)
        #expect(ring1Layouts.count == 4)

        let ring0Inner = ring0Layouts[0].innerRadius
        let ring0Outer = ring0Layouts[0].outerRadius
        let ring1Inner = ring1Layouts[0].innerRadius
        let ring1Outer = ring1Layouts[0].outerRadius

        #expect(abs(ring0Inner - 44.0) < 1e-9)
        #expect(abs(ring1Outer - 180.0) < 1e-9)
        #expect(ring0Outer < ring1Inner)
        #expect(ring1Inner - ring0Outer >= 6.0 - 1e-9)

        // Each ring independently covers a full 2π circle
        let ring0Span = ring0Layouts.reduce(0.0) { $0 + ($1.endAngle - $1.startAngle) }
        let ring1Span = ring1Layouts.reduce(0.0) { $0 + ($1.endAngle - $1.startAngle) }
        #expect(abs(ring0Span - (2.0 * .pi)) < 1e-9)
        #expect(abs(ring1Span - (2.0 * .pi)) < 1e-9)

        // Icon and label anchor points lie within their ring's radial bounds
        for layout in layouts {
            let iconDist = hypot(Double(layout.iconPoint.x), Double(layout.iconPoint.y))
            let labelDist = hypot(Double(layout.labelPoint.x), Double(layout.labelPoint.y))
            #expect(iconDist > layout.innerRadius && iconDist < layout.outerRadius)
            #expect(labelDist > iconDist && labelDist < layout.outerRadius)
        }
    }

    // MARK: - 2. Polar Hit-Testing

    @Test
    func hitTestReturnsNilInsideDeadzoneAndOutsideOuterRadius() {
        let segments = makeSegments(count: 4)
        let appearance = RadialMenuAppearance(outerRadius: 160, innerRadius: 44)
        let layouts = RadialMenuEngine.computeLayout(
            segments: segments,
            appearance: appearance,
            context: .empty
        )
        let center = CGPoint(x: 500, y: 400)

        #expect(RadialMenuEngine.hitTest(point: center, center: center, layouts: layouts, deadzoneRadius: 44) == nil)
        #expect(RadialMenuEngine.hitTest(
            point: CGPoint(x: center.x + 25, y: center.y),
            center: center,
            layouts: layouts,
            deadzoneRadius: 44
        ) == nil)
        #expect(RadialMenuEngine.hitTest(
            point: CGPoint(x: center.x + 200, y: center.y),
            center: center,
            layouts: layouts,
            deadzoneRadius: 44
        ) == nil)
    }

    @Test
    func hitTestResolvesExactInnerAndOuterRingSegments() {
        let inner = makeSegments(count: 4, ringIndex: 0)
        let outer = makeSegments(count: 6, ringIndex: 1)
        let appearance = RadialMenuAppearance(outerRadius: 180, innerRadius: 44)
        let layouts = RadialMenuEngine.computeLayout(
            segments: inner + outer,
            appearance: appearance,
            context: .empty
        )
        let center = CGPoint(x: 300, y: 300)

        for expected in layouts {
            let midRadius = (expected.innerRadius + expected.outerRadius) * 0.5
            let probe = CGPoint(
                x: center.x + CGFloat(cos(expected.midAngle) * midRadius),
                y: center.y + CGFloat(sin(expected.midAngle) * midRadius)
            )
            let hit = RadialMenuEngine.hitTest(
                point: probe,
                center: center,
                layouts: layouts,
                deadzoneRadius: appearance.innerRadius
            )
            #expect(hit?.id == expected.id)
        }
    }

    @Test
    func hitTestIgnoresSeparatorsDisabledAndUnavailableSegments() {
        let segments = [
            RadialSegment(label: "Active", sfSymbol: "house", action: .home),
            RadialSegment(label: "Sep", sfSymbol: "minus", isSeparator: true),
            RadialSegment(label: "Disabled", sfSymbol: "xmark", action: .back, isEnabled: false),
            RadialSegment(label: "NeedsConn", sfSymbol: "wifi", action: .rotateScreen, requiredContext: .connected)
        ]
        let appearance = RadialMenuAppearance(outerRadius: 160, innerRadius: 44)
        let layouts = RadialMenuEngine.computeLayout(
            segments: segments,
            appearance: appearance,
            context: .empty // disconnected
        )
        let center = CGPoint(x: 200, y: 200)
        let midRadius = (layouts[0].innerRadius + layouts[0].outerRadius) * 0.5

        func probe(for layout: RadialSegmentLayout) -> RadialSegmentLayout? {
            let pt = CGPoint(
                x: center.x + CGFloat(cos(layout.midAngle) * midRadius),
                y: center.y + CGFloat(sin(layout.midAngle) * midRadius)
            )
            return RadialMenuEngine.hitTest(
                point: pt,
                center: center,
                layouts: layouts,
                deadzoneRadius: appearance.innerRadius
            )
        }

        #expect(probe(for: layouts[0])?.id == layouts[0].id)
        #expect(probe(for: layouts[1]) == nil) // separator
        #expect(probe(for: layouts[2]) == nil) // disabled
        #expect(probe(for: layouts[3]) == nil) // unavailable in disconnected context
    }

    // MARK: - 3. Keyboard Navigation

    @Test
    func nextSelectableIndexSkipsSeparatorsAndDisabledAndWrapsCleanly() {
        let segments = [
            RadialSegment(label: "Sep0", sfSymbol: "minus", isSeparator: true),
            RadialSegment(label: "First", sfSymbol: "1.circle", action: .home),
            RadialSegment(label: "Disabled", sfSymbol: "xmark", action: .back, isEnabled: false),
            RadialSegment(label: "Unavailable", sfSymbol: "wifi", action: .lockScreen, requiredContext: .connected),
            RadialSegment(label: "Second", sfSymbol: "2.circle", action: .recents),
            RadialSegment(label: "SepEnd", sfSymbol: "minus", isSeparator: true)
        ]
        let layouts = RadialMenuEngine.computeLayout(
            segments: segments,
            appearance: RadialMenuAppearance(),
            context: .empty
        )

        // Initial selection from nil
        #expect(RadialMenuEngine.nextSelectableIndex(currentIndex: nil, step: 1, in: layouts) == 1)
        #expect(RadialMenuEngine.nextSelectableIndex(currentIndex: nil, step: -1, in: layouts) == 4)

        // Forward skips indices 2, 3, 5 and wraps to 1
        #expect(RadialMenuEngine.nextSelectableIndex(currentIndex: 1, step: 1, in: layouts) == 4)
        #expect(RadialMenuEngine.nextSelectableIndex(currentIndex: 4, step: 1, in: layouts) == 1)

        // Backward skips indices 5, 3, 2 and wraps to 4
        #expect(RadialMenuEngine.nextSelectableIndex(currentIndex: 4, step: -1, in: layouts) == 1)
        #expect(RadialMenuEngine.nextSelectableIndex(currentIndex: 1, step: -1, in: layouts) == 4)

        // Step 0 keeps valid index or jumps to first selectable if current is non-selectable
        #expect(RadialMenuEngine.nextSelectableIndex(currentIndex: 4, step: 0, in: layouts) == 4)
        #expect(RadialMenuEngine.nextSelectableIndex(currentIndex: 0, step: 0, in: layouts) == 1)
    }

    @Test
    func nextSelectableIndexReturnsNilWhenNoSelectableItemsExist() {
        let nonSelectable = [
            RadialSegment(label: "Sep", sfSymbol: "minus", isSeparator: true),
            RadialSegment(label: "Off", sfSymbol: "xmark", isEnabled: false)
        ]
        let layouts = RadialMenuEngine.computeLayout(
            segments: nonSelectable,
            appearance: RadialMenuAppearance(),
            context: .empty
        )

        #expect(RadialMenuEngine.nextSelectableIndex(currentIndex: nil, step: 1, in: layouts) == nil)
        #expect(RadialMenuEngine.nextSelectableIndex(currentIndex: 0, step: 1, in: layouts) == nil)
        #expect(RadialMenuEngine.nextSelectableIndex(currentIndex: nil, step: 1, in: []) == nil)
    }

    // MARK: - 4. Nested Submenu Navigation

    @Test
    func navigationStatePushPopBreadcrumbsAndMaxDepthSafeguard() {
        let rootSegments = makeSegments(count: 2)
        var state = RadialNavigationState(rootTitle: "Root", segments: rootSegments)

        #expect(state.depth == 1)
        #expect(state.canPop == false)
        #expect(state.breadcrumbs == ["Root"])
        #expect(state.currentTitle == "Root")
        #expect(state.currentSegments == rootSegments)
        #expect(state.pop() == false)

        // Push up to maxSubmenuDepth (8)
        for level in 2...RadialMenuEngine.maxSubmenuDepth {
            let levelSegments = [RadialSegment(label: "L\(level)", sfSymbol: "circle", action: .home)]
            let pushed = state.push(title: "Level \(level)", segments: levelSegments)
            #expect(pushed == true)
            #expect(state.depth == level)
            #expect(state.canPop == true)
            #expect(state.currentTitle == "Level \(level)")
            #expect(state.currentSegments == levelSegments)
        }

        #expect(state.depth == 8)
        #expect(state.breadcrumbs == [
            "Root", "Level 2", "Level 3", "Level 4",
            "Level 5", "Level 6", "Level 7", "Level 8"
        ])

        // Attempting to exceed maxSubmenuDepth = 8 must be rejected
        let overflow = state.push(title: "Level 9", segments: makeSegments(count: 1))
        #expect(overflow == false)
        #expect(state.depth == 8)
        #expect(state.currentTitle == "Level 8")

        // Pop back to root
        #expect(state.pop() == true)
        #expect(state.depth == 7)
        #expect(state.currentTitle == "Level 7")

        // Reset restores single root level
        let newRoot = makeSegments(count: 3)
        state.reset(rootTitle: "Fresh", segments: newRoot)
        #expect(state.depth == 1)
        #expect(state.canPop == false)
        #expect(state.breadcrumbs == ["Fresh"])
        #expect(state.currentSegments == newRoot)
    }

    // MARK: - 5. Context-Aware Visibility

    @Test
    func contextAwareVisibilityFiltersSegmentsAcrossAllContextStates() {
        let segAlways = RadialSegment(label: "Always", sfSymbol: "circle", requiredContext: .always)
        let segConnected = RadialSegment(label: "Connected", sfSymbol: "wifi", requiredContext: .connected)
        let segDisconnected = RadialSegment(label: "Disconnected", sfSymbol: "wifi.slash", requiredContext: .disconnected)
        let segMirroring = RadialSegment(label: "Mirroring", sfSymbol: "rectangle.inset.filled", requiredContext: .mirroringActive)
        let segCall = RadialSegment(label: "Call", sfSymbol: "phone", requiredContext: .callActive)
        let segBubble = RadialSegment(label: "Bubble", sfSymbol: "bubble.left", requiredContext: .bubbleActive)
        let all = [segAlways, segConnected, segDisconnected, segMirroring, segCall, segBubble]

        // Disconnected empty snapshot
        let disconnectedVisible = RadialMenuEngine.visibleSegments(from: all, in: .empty)
        #expect(disconnectedVisible.map(\.label) == ["Always", "Disconnected"])

        // Connected only
        let connectedSnap = RadialContextSnapshot(isConnected: true)
        let connectedVisible = RadialMenuEngine.visibleSegments(from: all, in: connectedSnap)
        #expect(connectedVisible.map(\.label) == ["Always", "Connected"])

        // Mirroring active
        let mirroringSnap = RadialContextSnapshot(isConnected: true, isMirroringActive: true)
        #expect(RadialMenuEngine.isSegmentAvailable(segMirroring, in: mirroringSnap) == true)
        #expect(RadialMenuEngine.isSegmentAvailable(segCall, in: mirroringSnap) == false)

        // Call active (either isCallActive or isRinging satisfies .callActive)
        let activeCallSnap = RadialContextSnapshot(isConnected: true, isCallActive: true)
        let ringingSnap = RadialContextSnapshot(isConnected: true, isRinging: true)
        #expect(RadialMenuEngine.isSegmentAvailable(segCall, in: activeCallSnap) == true)
        #expect(RadialMenuEngine.isSegmentAvailable(segCall, in: ringingSnap) == true)

        // Bubble active
        let bubbleSnap = RadialContextSnapshot(isConnected: true, isBubbleActive: true)
        let bubbleVisible = RadialMenuEngine.visibleSegments(from: all, in: bubbleSnap)
        #expect(bubbleVisible.map(\.label) == ["Always", "Connected", "Bubble"])

        // includeUnavailableAsDisabled preserves all segments
        let preserved = RadialMenuEngine.visibleSegments(
            from: all,
            in: .empty,
            includeUnavailableAsDisabled: true
        )
        #expect(preserved.count == all.count)
    }

    // MARK: - 6. Multi-Monitor Screen Boundary Clamping

    @Test
    func clampedOriginKeepsFullCircleInsidePrimaryAndSecondaryMonitorFrames() {
        let radius = 155.0
        let margin: CGFloat = 12.0
        let inset = CGFloat(radius) + margin

        // Primary display at origin (0, 0)
        let primaryFrame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let topLeftClamp = RadialMenuEngine.clampedOrigin(
            desiredCenter: CGPoint(x: 10, y: 10),
            radius: radius,
            visibleFrame: primaryFrame,
            margin: margin
        )
        #expect(topLeftClamp == CGPoint(x: inset, y: inset))

        let bottomRightClamp = RadialMenuEngine.clampedOrigin(
            desiredCenter: CGPoint(x: 1435, y: 895),
            radius: radius,
            visibleFrame: primaryFrame,
            margin: margin
        )
        #expect(bottomRightClamp == CGPoint(x: 1440 - inset, y: 900 - inset))

        // Secondary display with negative X and non-zero Y offset
        let secondaryFrame = CGRect(x: -1920, y: 120, width: 1920, height: 1080)
        let secondaryClamp = RadialMenuEngine.clampedOrigin(
            desiredCenter: CGPoint(x: -1910, y: 1190),
            radius: radius,
            visibleFrame: secondaryFrame,
            margin: margin
        )
        #expect(secondaryClamp == CGPoint(x: -1920 + inset, y: 120 + 1080 - inset))
        #expect(secondaryClamp.x - CGFloat(radius) >= secondaryFrame.minX + margin)
        #expect(secondaryClamp.y + CGFloat(radius) <= secondaryFrame.maxY - margin)

        // Already inside frame remains untouched
        let centerPoint = CGPoint(x: -960, y: 660)
        let unchanged = RadialMenuEngine.clampedOrigin(
            desiredCenter: centerPoint,
            radius: radius,
            visibleFrame: secondaryFrame,
            margin: margin
        )
        #expect(unchanged == centerPoint)

        // Tiny frame falls back to frame midpoint
        let tinyFrame = CGRect(x: 100, y: 200, width: 100, height: 100)
        let fallback = RadialMenuEngine.clampedOrigin(
            desiredCenter: CGPoint(x: 110, y: 210),
            radius: radius,
            visibleFrame: tinyFrame,
            margin: margin
        )
        #expect(fallback == CGPoint(x: tinyFrame.midX, y: tinyFrame.midY))
    }

    // MARK: - 7. Persistence, Versioning/Migration, JSON Round-Trip & Restore Defaults

    @Test
    func storePersistsLoadsAndRestoresDefaults() throws {
        let (dir, fileURL) = makeTempStoreURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = RadialMenuConfigurationStore(fileURL: fileURL)

        // Initial load without file returns built-in default
        let initial = store.load()
        #expect(initial.version == RadialMenuDefinition.currentVersion)
        #expect(initial.menus.count == 1)
        #expect(initial.activeMenuID == RadialMenuDefinition.defaultMenuID)

        // Save custom menu and reload
        let customID = UUID()
        let customMenu = RadialMenuDefinition(
            id: customID,
            name: "Work Profile",
            hotkeyLabel: "⌃⌥R",
            positionMode: .screenCenter,
            appearance: RadialMenuAppearance(outerRadius: 200, innerRadius: 50, opacity: 0.85, animationSpeed: 1.25, theme: .obsidianTeal),
            segments: [
                RadialSegment(label: "Home", sfSymbol: "house.fill", action: .home),
                RadialSegment(label: "Macro", sfSymbol: "bolt", action: .runMacro(macroID: UUID()))
            ]
        )

        try store.save([customMenu], activeMenuID: customID)
        let reloaded = store.load()
        #expect(reloaded.menus == [customMenu])
        #expect(reloaded.activeMenuID == customID)

        // Restore defaults overwrites disk state with built-in default
        let restored = store.restoreDefaults()
        #expect(restored.count == 1)
        #expect(restored[0].id == RadialMenuDefinition.defaultMenuID)
        #expect(store.load().activeMenuID == RadialMenuDefinition.defaultMenuID)
    }

    @Test
    func storeMigratesLegacyV0SchemaAndSupportsJSONRoundTrip() throws {
        let (dir, fileURL) = makeTempStoreURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // Write a legacy v0 payload with empty hotkeyLabel and missing version on menu
        let legacyJSON = """
        {
          "version": 0,
          "menus": [
            {
              "name": "Legacy Menu",
              "hotkeyLabel": "",
              "segments": [
                { "label": "Wake", "action": { "wakeDevice": {} } }
              ]
            }
          ]
        }
        """
        try Data(legacyJSON.utf8).write(to: fileURL)

        let store = RadialMenuConfigurationStore(fileURL: fileURL)
        let migrated = store.load()

        #expect(migrated.version == RadialMenuDefinition.currentVersion)
        #expect(migrated.menus.count == 1)
        #expect(migrated.menus[0].name == "Legacy Menu")
        #expect(migrated.menus[0].version == 1)
        #expect(migrated.menus[0].hotkeyLabel == "⌥Space")

        // exportJSON / importJSON round-trip preserves full default menu with nested submenus
        let defaultMenu = RadialMenuDefinition.defaultTailDroidMenu()
        let exported = try store.exportJSON([defaultMenu])
        let imported = try store.importJSON(exported)
        #expect(imported == [defaultMenu])

        // Invalid JSON throws RadialMenuStoreError.invalidImportData
        #expect(throws: RadialMenuStoreError.invalidImportData) {
            _ = try store.importJSON(Data("{\"not\":\"a menu\"}".utf8))
        }
    }

    // MARK: - 8. Layout Computation Performance

    @Test
    func layoutComputationPerformance1000IterationsCompletesUnderHalfSecond() {
        let ring0 = makeSegments(count: 8, ringIndex: 0, weight: 1.5)
        let ring1 = makeSegments(count: 8, ringIndex: 1, weight: 1.0)
        let segments = ring0 + ring1
        let appearance = RadialMenuAppearance(outerRadius: 210, innerRadius: 48)
        let context = RadialContextSnapshot(isConnected: true, isMirroringActive: true)

        let clock = ContinuousClock()
        let elapsed = clock.measure {
            for _ in 0..<1000 {
                let layouts = RadialMenuEngine.computeLayout(
                    segments: segments,
                    appearance: appearance,
                    context: context
                )
                precondition(layouts.count == 16)
            }
        }

        #expect(elapsed < .milliseconds(500))
    }
}
