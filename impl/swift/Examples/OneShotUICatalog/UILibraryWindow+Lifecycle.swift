import StingAppKit
import AppKit
import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    func makeHostLifecycle() -> UILibraryHostLifecycle {
        UILibraryHostLifecycle(entries: [
            .init(
                id: .date,
                synchronize: { [weak self] width, height, now in
                    guard let self else { return }
                    self.dateHost.synchronize(
                        bodies: UILibrary.datePortBodies(width: width, scroll: self.offset),
                        viewport: self.formViewport(width: width, height: height), at: now,
                        available: self.formOwnerAvailable, resolveInk: self.playgroundInkResolver)
                },
                deadline: { [weak self] in
                    guard let self else { return nil }
                    return self.formOwnerAvailable ? self.state.datePorts.nextDeadline : nil
                }),
            .init(
                id: .diagram,
                prepare: { [weak self] in self?.prepareDiagramInputs(width: $0, height: $1, at: $2)
                },
                prepareOrder: 100,
                suspend: { [weak self] in self?.suspendDiagramInputs(at: $0) },
                deadline: { [weak self] in
                    guard let self else { return nil }
                    return self.formOwnerAvailable ? self.state.diagramPorts.nextDeadline : nil
                }),
            // Row synchronization belongs to prepareDiagramInputs, since it
            // changes the availability used by the diagram owner immediately.
            .init(id: .rows),
            .init(
                id: .collaboration,
                measure: { [weak self] in
                    self?.measureCollaborationPorts(width: $0, height: $1, at: $2)
                },
                prepare: { [weak self] in
                    self?.prepareCollaborationInputs(width: $0, height: $1, at: $2)
                },
                prepareOrder: 101,
                synchronize: { [weak self] in
                    self?.synchronizeCollaborationInputs(width: $0, height: $1, at: $2)
                },
                suspend: { [weak self] in self?.suspendCollaborationInputs(at: $0) },
                wakeAvailable: { [weak self] in self?.collaborationOwnerAvailable ?? false },
                deadline: { [weak self] in
                    guard let self else { return nil }
                    return self.state.collaborationPorts.nextDeadline
                },
                suspendedDeadline: { [weak self] in self?.state.collaborationPorts.nextDeadline },
                nativeInputIDs: { [weak self] in self?.collaborationHost?.nativeInputIDs ?? [] }),
            .init(
                id: .overlay,
                measure: { [weak self] width, height, _ in
                    self?.measureOverlayPorts(width: width, height: height)
                },
                prepare: { [weak self] in self?.prepareOverlayInputs(width: $0, height: $1, at: $2)
                },
                synchronize: { [weak self] in
                    self?.synchronizeOverlayInputs(width: $0, height: $1, at: $2)
                },
                suspend: { [weak self] in self?.suspendOverlayInputs(at: $0) },
                wakeAvailable: { [weak self] in self?.overlayOwnerAvailable ?? false },
                deadline: { [weak self] in
                    guard let self else { return nil }
                    return self.state.overlayPorts.nextDeadline
                },
                suspendedDeadline: { [weak self] in self?.state.overlayPorts.nextDeadline },
                nativeInputIDs: { [weak self] in self?.overlayHost?.nativeInputIDs ?? [] }),
            .init(
                id: .pages,
                measure: { [weak self] width, height, _ in
                    self?.measurePagePorts(width: width, height: height)
                },
                prepare: { [weak self] in self?.preparePagePorts(width: $0, height: $1, at: $2) },
                synchronize: { [weak self] in
                    self?.synchronizePageInputs(width: $0, height: $1, at: $2)
                },
                suspend: { [weak self] in self?.suspendPagePorts(at: $0) },
                wakeAvailable: { [weak self] in self?.pageOwnerAvailable ?? false },
                deadline: { [weak self] in
                    guard let self else { return nil }
                    return [self.state.pagePorts.nextDeadline, self.pagesHost.nextDeadline]
                        .compactMap { $0 }.min()
                },
                suspendedDeadline: { [weak self] in self?.state.pagePorts.nextDeadline },
                nativeInputIDs: { [weak self] in self?.pagesHost?.nativeInputIDs ?? [] }),
            .init(
                id: .mapRun,
                measure: { [weak self] width, height, _ in
                    self?.measureMapRunPorts(width: width, height: height)
                },
                prepare: { [weak self] in self?.prepareMapRunPorts(width: $0, height: $1, at: $2) },
                synchronize: { [weak self] in
                    self?.synchronizeMapRunInputs(width: $0, height: $1, at: $2)
                },
                suspend: { [weak self] in self?.suspendMapRunInputs(at: $0) },
                wakeAvailable: { [weak self] in self?.mapRunOwnerAvailable ?? false },
                deadline: { [weak self] in
                    guard let self else { return nil }
                    return self.state.mapRunPorts.isAnimating
                        ? nil : self.state.mapRunPorts.nextDeadline
                },
                suspendedDeadline: { [weak self] in self?.state.mapRunPorts.nextDeadline }),
            .init(
                id: .layout,
                measure: { [weak self] width, height, _ in
                    self?.measureLayoutPorts(width: width, height: height)
                },
                prepare: { [weak self] in self?.prepareLayoutPorts(width: $0, height: $1, at: $2) },
                synchronize: { [weak self] in
                    self?.synchronizeLayoutInputs(width: $0, height: $1, at: $2)
                },
                suspend: { [weak self] in self?.suspendLayoutInputs(at: $0) },
                wakeAvailable: { [weak self] in self?.layoutOwnerAvailable ?? false },
                deadline: { [weak self] in
                    guard let self else { return nil }
                    return self.state.layoutPorts.isAnimating
                        ? nil : self.state.layoutPorts.nextDeadline
                },
                suspendedDeadline: { [weak self] in self?.state.layoutPorts.nextDeadline },
                nativeInputIDs: { [weak self] in self?.layoutHost?.nativeInputIDs ?? [] }),
            .init(
                id: .media,
                measure: { [weak self] width, height, _ in
                    self?.measureMediaPorts(width: width, height: height)
                },
                prepare: { [weak self] in self?.prepareMediaPorts(width: $0, height: $1, at: $2) },
                synchronize: { [weak self] in
                    self?.synchronizeMediaInputs(width: $0, height: $1, at: $2)
                },
                suspend: { [weak self] in self?.suspendMediaInputs(at: $0) },
                wakeAvailable: { [weak self] in self?.mediaOwnerAvailable ?? false },
                deadline: { [weak self] in
                    guard let self else { return nil }
                    return self.state.mediaPorts.isAnimating
                        ? nil : self.state.mediaPorts.nextDeadline
                },
                suspendedDeadline: { [weak self] in self?.state.mediaPorts.nextDeadline }),
            .init(
                id: .data,
                measure: { [weak self] width, height, _ in
                    self?.measureDataPorts(width: width, height: height)
                },
                prepare: { [weak self] in self?.prepareDataPorts(width: $0, height: $1, at: $2) },
                synchronize: { [weak self] in
                    self?.synchronizeDataInputs(width: $0, height: $1, at: $2)
                },
                suspend: { [weak self] in self?.suspendDataInputs(at: $0) },
                wakeAvailable: { [weak self] in self?.dataOwnerAvailable ?? false },
                deadline: { [weak self] in
                    guard let self else { return nil }
                    return self.state.dataPorts.isAnimating
                        ? nil : self.state.dataPorts.nextDeadline
                },
                suspendedDeadline: { [weak self] in self?.state.dataPorts.nextDeadline },
                nativeInputIDs: { [weak self] in self?.dataHost?.nativeInputIDs ?? [] }),
            .init(
                id: .composite,
                measure: { [weak self] width, height, _ in
                    self?.measureCompositePorts(width: width, height: height)
                },
                prepare: { [weak self] in self?.prepareCompositePorts(width: $0, height: $1, at: $2)
                },
                synchronize: { [weak self] in
                    self?.synchronizeCompositeInputs(width: $0, height: $1, at: $2)
                },
                suspend: { [weak self] in self?.suspendCompositeInputs(at: $0) },
                wakeAvailable: { [weak self] in self?.compositeOwnerAvailable ?? false },
                deadline: { [weak self] in
                    guard let self else { return nil }
                    return self.state.compositePorts.isAnimating
                        ? nil : self.state.compositePorts.nextDeadline
                },
                suspendedDeadline: { [weak self] in self?.state.compositePorts.nextDeadline },
                nativeInputIDs: { [weak self] in self?.compositeHost?.nativeInputIDs ?? [] }),
            .init(
                id: .showcase,
                measure: { [weak self] in self?.measureShowcasePorts(width: $0, height: $1, at: $2)
                },
                prepare: { [weak self] in self?.prepareShowcasePorts(width: $0, height: $1, at: $2)
                },
                synchronize: { [weak self] in
                    self?.synchronizeShowcaseInputs(width: $0, height: $1, at: $2)
                },
                suspend: { [weak self] in self?.suspendShowcaseInputs(at: $0) },
                wakeAvailable: { [weak self] in self?.compositeOwnerAvailable ?? false },
                deadline: { [weak self] in
                    guard let self else { return nil }
                    return self.state.showcasePorts.isAnimating
                        ? nil : self.state.showcasePorts.nextDeadline
                },
                suspendedDeadline: { [weak self] in self?.state.showcasePorts.nextDeadline }),
            .init(
                id: .container,
                measure: { [weak self] in self?.measureContainerPorts(width: $0, height: $1, at: $2)
                },
                prepare: { [weak self] in self?.prepareContainerPorts(width: $0, height: $1, at: $2)
                },
                synchronize: { [weak self] in
                    self?.synchronizeContainerInputs(width: $0, height: $1, at: $2)
                },
                suspend: { [weak self] in self?.suspendContainerInputs(at: $0) },
                wakeAvailable: { [weak self] in self?.formWorkflowOwnerAvailable ?? false },
                deadline: { [weak self] in
                    guard let self else { return nil }
                    return self.state.containerPorts.isAnimating
                        ? nil : self.state.containerPorts.nextDeadline
                },
                suspendedDeadline: { [weak self] in self?.state.containerPorts.nextDeadline },
                nativeInputIDs: { [weak self] in self?.containerHost?.nativeInputIDs ?? [] }),
            .init(
                id: .formWorkflow,
                measure: { [weak self] in self?.measureFormWorkflows(width: $0, height: $1, at: $2)
                },
                prepare: { [weak self] in self?.prepareFormWorkflows(width: $0, height: $1, at: $2)
                },
                synchronize: { [weak self] in
                    self?.synchronizeFormWorkflowInputs(width: $0, height: $1, at: $2)
                },
                suspend: { [weak self] in self?.suspendFormWorkflowInputs(at: $0) },
                wakeAvailable: { [weak self] in self?.formWorkflowOwnerAvailable ?? false },
                deadline: { [weak self] in
                    guard let self else { return nil }
                    return self.state.formWorkflows.isAnimating
                        ? nil : self.state.formWorkflows.nextDeadline
                },
                suspendedDeadline: { [weak self] in self?.state.formWorkflows.nextDeadline },
                nativeInputIDs: { [weak self] in self?.formWorkflowHost?.nativeInputIDs ?? [] }),
        ])
    }
}
