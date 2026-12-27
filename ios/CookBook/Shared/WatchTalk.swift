import Foundation
import WatchConnectivity

/// Carries the glance to the watch, and water from the watch to the phone. Both wait until the other device is near.
final class WatchTalk: NSObject, WCSessionDelegate, Sendable {
    private let received: @Sendable (Glance) -> Void
    private let waiting: @Sendable (Waiting) -> Void
    private let ready: @Sendable () -> Void

    init(received: @escaping @Sendable (Glance) -> Void = { _ in }, waiting: @escaping @Sendable (Waiting) -> Void = { _ in }, ready: @escaping @Sendable () -> Void = {}) {
        (self.received, self.waiting, self.ready) = (received, waiting, ready)
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    #if os(iOS)
    /// Signing out sends nil, which empties the watch.
    func send(_ glance: Glance?) {
        let session = WCSession.default
        guard WCSession.isSupported(), session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        let message: [String: Any] = ["glance": glance.flatMap { try? LogCoding.encoder().encode($0) } ?? Data()]
        try? session.updateApplicationContext(message)
        // Wakes the watch so its face is right. Apple allows a limited number a day.
        if session.isComplicationEnabled, session.remainingComplicationUserInfoTransfers > 0 { session.transferCurrentComplicationUserInfo(message) }
    }
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    func sessionWatchStateDidChange(_ session: WCSession) { ready() }
    #else
    /// Sends each change once; the system keeps it until the phone has it.
    func send(_ all: [Waiting]) {
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        let onTheWay = Set(session.outstandingUserInfoTransfers.compactMap { $0.userInfo["name"] as? String })
        var sent = Set(UserDefaults.standard.stringArray(forKey: "sent") ?? [])
        for one in all where !sent.contains(one.name) && !onTheWay.contains(one.name) {
            guard let data = try? LogCoding.encoder().encode(one) else { continue }
            session.transferUserInfo(["name": one.name, "waiting": data])
            sent.insert(one.name)
        }
        // Names that are no longer waiting don't have to be remembered.
        UserDefaults.standard.set(Array(sent.intersection(all.map(\.name))), forKey: "sent")
    }
    func session(_ session: WCSession, didFinish transfer: WCSessionUserInfoTransfer, error: (any Error)?) {
        guard error != nil, let name = transfer.userInfo["name"] as? String else { return }
        UserDefaults.standard.set((UserDefaults.standard.stringArray(forKey: "sent") ?? []).filter { $0 != name }, forKey: "sent")
    }
    #endif

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: (any Error)?) {
        guard state == .activated else { return }
        take(session.receivedApplicationContext)
        ready()
    }
    func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) { take(context) }
    func session(_ session: WCSession, didReceiveUserInfo info: [String: Any]) { take(info) }

    private func take(_ message: [String: Any]) {
        if let data = message["glance"] as? Data {
            if let glance = try? LogCoding.decoder().decode(Glance.self, from: data) { received(glance) }
            else if data.isEmpty { received(Glance(account: "", day: .today)) }
        }
        if let data = message["waiting"] as? Data, let one = try? LogCoding.decoder().decode(Waiting.self, from: data) { waiting(one) }
    }
}
