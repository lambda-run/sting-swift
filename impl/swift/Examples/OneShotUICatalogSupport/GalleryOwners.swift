import Foundation
import StingRender

public enum GalleryOwnerID: Sendable, Hashable {
    case dates, diagrams, collaboration, overlays, pages, maps, layout, media
    case data, showcase, containers, forms, composite
}

struct GalleryFrameContext: Sendable {
    let measurement: GalleryMeasureContext
    let canvas: Rect
    let scroll: Double
    let availability: [GalleryOwnerID: Bool]
}

extension UILibrary {
    struct OwnerOverlay: Sendable {
        enum Layer: Sendable { case content, shortcuts, modal, media }
        let layer: Layer
        let draw: @Sendable (GalleryRenderContext, inout DisplayList) -> Void
    }

    static func drawOwnerOverlays(
        _ layer: OwnerOverlay.Layer, context: GalleryRenderContext, into list: inout DisplayList
    ) {
        for owner in preparationOwners {
            for overlay in owner.overlays where overlay.layer == layer {
                overlay.draw(context, &list)
            }
        }
    }
    struct OwnerRegistration: Sendable {
        enum Layer: Sendable { case base, overlay, content, foreground }
        let id: GalleryOwnerID, layer: Layer, feedbackPrefix: String?
        let bodies: @Sendable (Double, Double) -> [Int: Rect]
        let measure: @Sendable (inout UILibraryState, GalleryMeasureContext) -> Void
        let place: @Sendable (inout UILibraryState, GalleryPlacementContext) -> Void
        let heights: @Sendable (UILibraryState) -> [Int: Double]
        let overlays: [OwnerOverlay]

        init<Owner: GalleryOwner>(
            _ path: WritableKeyPath<UILibraryState, Owner> & Sendable, id: GalleryOwnerID,
            layer: Layer = .base, feedbackPrefix: String? = nil,
            bodies: @escaping @Sendable (Double, Double) -> [Int: Rect],
            overlays: [OwnerOverlay] = []
        ) {
            self.id = id
            self.layer = layer
            self.feedbackPrefix = feedbackPrefix
            self.bodies = bodies
            self.overlays = overlays
            measure = { $0[keyPath: path].measure($1) }
            place = { $0[keyPath: path].prepare($1) }
            heights = { $0[keyPath: path].heights }
        }

        func measure(_ state: inout UILibraryState, frame: GalleryFrameContext) {
            var context = frame.measurement
            if layer == .overlay { context.viewport = frame.canvas }
            measure(&state, context)
        }

        func prepare(_ state: inout UILibraryState, frame: GalleryFrameContext) {
            let context = frame.measurement
            let available =
                (frame.availability[id] ?? true) && !state.drawerOpen
                && (layer == .base || layer == .overlay || !state.overlayPorts.hasPresentedModal)
                && (layer != .foreground || !state.mediaPorts.isModal)
            let paused =
                feedbackPrefix.map { prefix in
                    state.focusedValue?.hasPrefix(prefix) == true
                        || state.hoveredValue?.hasPrefix(prefix) == true
                } ?? false
            place(
                &state,
                .init(
                    bodies: bodies(frame.canvas.width, frame.scroll),
                    viewport: layer == .overlay ? frame.canvas : context.viewport,
                    overlayViewport: frame.canvas, at: context.time, available: available,
                    reducedMotion: context.reducedMotion, coarse: context.coarse,
                    feedbackPaused: paused))
        }
    }

    // Modal producers precede owners whose availability depends on them.
    static let preparationOwners: [OwnerRegistration] = [
        .init(
            \.datePorts, id: .dates, bodies: datePortBodies,
            overlays: [
                .init(
                    layer: .content,
                    draw: { context, list in
                        context.state.datePorts.drawPopups(
                            bodies: datePortBodies(width: context.width, scroll: context.scroll),
                            viewport: context.viewport, nativeEditors: context.options.nativeField,
                            focused: context.state.focusedValue,
                            hovered: context.state.hoveredValue, into: &list)
                    })
            ]),
        .init(
            \.diagramPorts, id: .diagrams, bodies: diagramPortBodies,
            overlays: [
                .init(
                    layer: .content,
                    draw: { context, list in
                        context.state.diagramPorts.drawOverlays(
                            viewport: context.viewport, focused: context.state.focusedValue,
                            into: &list)
                    })
            ]),
        .init(
            \.collaborationPorts, id: .collaboration, bodies: collaborationBodies,
            overlays: [
                .init(
                    layer: .content,
                    draw: { context, list in
                        context.state.collaborationPorts.drawOverlays(
                            viewport: context.viewport, focused: context.state.focusedValue,
                            hovered: context.state.hoveredValue, into: &list)
                    })
            ]),
        .init(
            \.overlayPorts, id: .overlays, layer: .overlay, bodies: overlayPortBodies,
            overlays: [
                .init(
                    layer: .modal,
                    draw: { context, list in
                        context.state.overlayPorts.drawOverlays(
                            viewport: context.canvas, nativeInputs: context.options[.overlays],
                            focused: context.state.focusedValue,
                            hovered: context.state.hoveredValue, into: &list)
                    })
            ]),
        .init(
            \.pagePorts, id: .pages, layer: .content, bodies: pagePortBodies,
            overlays: [
                .init(
                    layer: .content,
                    draw: { context, list in
                        context.state.pagePorts.drawOverlays(into: &list)
                    })
            ]),
        .init(
            \.mapRunPorts, id: .maps, layer: .content, bodies: mapRunPortBodies,
            overlays: [
                .init(
                    layer: .content,
                    draw: { context, list in
                        context.state.mapRunPorts.drawOverlays(
                            viewport: context.viewport, into: &list)
                    })
            ]),
        .init(
            \.layoutPorts, id: .layout, layer: .content, feedbackPrefix: "layout.toast.",
            bodies: layoutPortBodies,
            overlays: [
                .init(
                    layer: .content,
                    draw: { context, list in
                        context.state.layoutPorts.drawOverlays(
                            viewport: context.viewport, focused: context.state.focusedValue,
                            hovered: context.state.hoveredValue, into: &list)
                    })
            ]),
        .init(
            \.mediaPorts, id: .media, layer: .content, feedbackPrefix: "media.toast.",
            bodies: mediaPortBodies,
            overlays: [
                .init(
                    layer: .media,
                    draw: { context, list in
                        context.state.mediaPorts.drawOverlays(
                            viewport: context.canvas, focused: context.state.focusedValue,
                            hovered: context.state.hoveredValue, into: &list)
                    })
            ]),
        .init(
            \.dataPorts, id: .data, layer: .foreground, feedbackPrefix: "data.toast.",
            bodies: dataPortBodies,
            overlays: [
                .init(
                    layer: .content,
                    draw: { context, list in
                        context.state.dataPorts.drawOverlays(
                            viewport: context.viewport, nativeInputs: context.options[.data],
                            focused: context.state.focusedValue,
                            hovered: context.state.hoveredValue, into: &list)
                    })
            ]),
        .init(\.showcasePorts, id: .showcase, layer: .foreground, bodies: showcasePortBodies),
        .init(
            \.containerPorts, id: .containers, layer: .foreground, bodies: containerPortBodies,
            overlays: [
                .init(
                    layer: .content,
                    draw: { context, list in
                        context.state.containerPorts.drawOverlays(
                            nativeInputs: context.options[.containers],
                            focused: context.state.focusedValue,
                            hovered: context.state.hoveredValue, into: &list)
                    }),
                .init(
                    layer: .shortcuts,
                    draw: { context, list in
                        context.state.containerPorts.shortcuts.drawOverlays(
                            viewport: context.canvas, focused: context.state.focusedValue,
                            hovered: context.state.hoveredValue, into: &list)
                    }),
            ]),
        .init(
            \.formWorkflows, id: .forms, layer: .foreground, bodies: formWorkflowBodies,
            overlays: [
                .init(
                    layer: .content,
                    draw: { context, list in
                        context.state.formWorkflows.drawOverlays(
                            nativeInputs: context.options[.forms],
                            focused: context.state.focusedValue,
                            hovered: context.state.hoveredValue, into: &list)
                    })
            ]),
        .init(
            \.compositePorts, id: .composite, layer: .foreground, bodies: compositePortBodies,
            overlays: [
                .init(
                    layer: .content,
                    draw: { context, list in
                        context.state.compositePorts.drawOverlays(
                            viewport: context.viewport, nativeInputs: context.options[.composite],
                            focused: context.state.focusedValue,
                            hovered: context.state.hoveredValue, into: &list)
                    })
            ]),
    ]
}
