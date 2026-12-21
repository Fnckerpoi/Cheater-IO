#if R3_DASHBOARD_PROVIDER || SWIFT_PACKAGE
import Foundation

/// The trusted native host must obtain these snapshots from independent approval and
/// installation records. They are local references, not secrets or proofs of authenticity.
@objc(TIODashboardInstallations) public final class DashboardInstallations: NSObject {
    let device: UUID
    let connection: UUID
    let agent: UUID?
    let scada: UUID?

    @objc public init(device: UUID, connection: UUID, agent: UUID?, scada: UUID?) {
        self.device = device
        self.connection = connection
        self.agent = agent
        self.scada = scada
        super.init()
    }

    fileprivate var records: [DashboardOwnership.Installation] {
        var rows = [DashboardOwnership.Installation]()
        if let agent { rows.append(.init(device: device, card: .aa, instance: agent)) }
        if let scada { rows.append(.init(device: device, card: .scada, instance: scada)) }
        return rows
    }
}

/// Main-thread contract for an authenticated, exclusive launcher transport. No BLE discovery.
/// A nil grant means unpaired, revoked, updating, unavailable, or outside the approved scope.
@MainActor @objc(TIODashboardProvider) public protocol DashboardProvider: AnyObject {
    func dashboardGrant(backgroundSensorOnly: Bool) -> UUID?
    func approvedInstallations(for grant: UUID) -> DashboardInstallations?
    func observedInstallations(on connection: UUID) -> DashboardInstallations?
    func submitDashboardFrame(_ frame: Data, connection: UUID, grant: UUID, transaction: UUID,
                              reply: @escaping @MainActor (UUID, UUID, Data) -> Void) -> Bool
    func cancelDashboardTransaction(_ transaction: UUID)
}

/// One instance per authorization. A lost or changed grant cannot be revived by a later callback.
@MainActor final class BoundDashboardChannel: DashboardChannel {
    private weak var provider: (any DashboardProvider)?
    private let background: Bool
    private let grant: UUID
    private let evidence: DashboardOwnership
    private var pending: UUID?

    private static func resolve(_ provider: any DashboardProvider, grant: UUID,
                                background: Bool) -> DashboardOwnership? {
        guard let approved = provider.approvedInstallations(for: grant),
              let actual = provider.observedInstallations(on: approved.connection),
              actual.connection == approved.connection, actual.device == approved.device,
              actual.records.count == approved.records.count,
              let proof = DashboardOwnership(device: approved.device, connection: approved.connection,
                  approved: Set(approved.records), observed: actual.records.map {
                      .init(connection: actual.connection, installation: $0)
                  }),
              !background || proof.cards.contains(.scada),
              provider.dashboardGrant(backgroundSensorOnly: background) == grant else { return nil }
        return proof
    }

    init?(_ provider: any DashboardProvider, backgroundSensorOnly: Bool) {
        guard let id = provider.dashboardGrant(backgroundSensorOnly: backgroundSensorOnly),
              let proof = Self.resolve(provider, grant: id, background: backgroundSensorOnly) else { return nil }
        self.provider = provider
        background = backgroundSensorOnly
        grant = id
        evidence = proof
    }

    private func current() -> (any DashboardProvider)? {
        guard let provider, provider.dashboardGrant(backgroundSensorOnly: background) == grant,
              Self.resolve(provider, grant: grant, background: background) == evidence,
              self.provider === provider else { invalidate(); return nil }
        return provider
    }

    var connection: UUID? { current() == nil ? nil : evidence.connection }
    var ownership: DashboardOwnership? { current() == nil ? nil : evidence }
    var updating: Bool { current() == nil }

    deinit {
        if let pending, let provider { dashboardCleanup { provider.cancelDashboardTransaction(pending) } }
    }

    func invalidate() {
        let owner = provider
        provider = nil
        if let id = pending {
            pending = nil
            owner?.cancelDashboardTransaction(id)
        }
    }

    func cancel(_ transaction: UUID) {
        guard pending == transaction else { return }
        pending = nil
        provider?.cancelDashboardTransaction(transaction)
    }

    func exchange(_ data: Data, connection: UUID, transaction: UUID,
                  onReject: @escaping @MainActor () -> Void = {},
                  receive: @escaping @MainActor (UUID, Data) -> Void) throws {
        guard pending == nil, connection == evidence.connection, let owner = current() else {
            throw DashboardBridge.Invalid.frame
        }
        // A provider can reply inline and still return false. Nothing reaches the driver
        // until submission has succeeded and the same grant is still valid.
        let sequence = try DashboardWire.requestSequence(data)
        var submitting = true
        // A stale sequence can precede the actual reply. Bound both frame size and count.
        var early = [Data]()
        defer { early.removeAll() }
        pending = transaction
        let started = owner.submitDashboardFrame(data, connection: connection, grant: grant,
                                                transaction: transaction) { [weak self] source, id, bytes in
            guard let self, source == connection, id == transaction, self.pending == id,
                  bytes.count <= 8192, self.current() != nil else { return }
            if submitting {
                guard early.count < 8, (try? DashboardWire.reply(bytes).sequence) == sequence else { return }
                early.append(bytes)
            } else {
                receive(source, bytes)
            }
        }
        submitting = false
        guard started, pending == transaction, current() != nil else {
            invalidate()
            throw DashboardBridge.Invalid.frame
        }
        for buffered in early {
            guard pending == transaction, current() != nil else { break }
            receive(connection, buffered)
        }
    }
}
#endif
