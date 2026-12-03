// SPDX-License-Identifier: Apache-2.0
// Optional push, off until the user turns it on. The phone gets its own send
// token per Mac from the backend and hands it to that Mac over the session.

import Foundation
import PortholeCore
import UIKit
import UserNotifications

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        let hex = token.map { String(format: "%02x", $0) }.joined()
        Task { await PushModel.shared.received(token: hex) }
    }
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Task { @MainActor in PushModel.shared.failed() }
    }
}

@MainActor
final class PushModel: ObservableObject {
    static let shared = PushModel()

    private struct Saved: Codable {
        var on = false
        var deviceID: String?
        var key: String?
        var token: String?
        var grants: [String: PushGrant] = [:]   // by host ID
        var deletions: [Deletion] = []          // retried until the backend confirms
    }
    private struct Deletion: Codable, Equatable {
        var path: String
        var key: String
    }

    @Published private(set) var message: String?
    @Published private var saved: Saved
    var on: Bool { saved.on }
    var available: Bool { Backend.current != nil && FeatureFlags.isOn(.push) }

    private init() {
        saved = Keychain.get("push").flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
    }

    private func save() {
        if let d = try? JSONEncoder().encode(saved) { Keychain.set(d, for: "push") }
    }

    func start() async {
        await flushDeletions()
        if saved.on, available { UIApplication.shared.registerForRemoteNotifications() }
    }

    func turnOn() async {
        guard available else { return }
        let ok = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        guard ok else {
            message = String(localized: "Allow notifications for Porthole in Settings first.")
            return
        }
        saved.on = true
        message = nil
        save()
        UIApplication.shared.registerForRemoteNotifications()
    }

    func turnOff() async {
        if let id = saved.deviceID, let key = saved.key {
            saved.deletions.append(Deletion(path: "/v1/devices/\(id)", key: key))
        }
        let pending = saved.deletions
        saved = Saved()
        saved.deletions = pending
        save()
        UIApplication.shared.unregisterForRemoteNotifications()
        await flushDeletions()
    }

    func failed() { message = String(localized: "This build can't receive push notifications.") }

    func received(token: String) async {
        guard saved.on, let backend = Backend.current else { return }
        #if DEBUG
        let body = ["token": token, "env": "sandbox"]
        #else
        let body = ["token": token, "env": "production"]
        #endif
        if let id = saved.deviceID, let key = saved.key {
            guard let r = try? await backend.call("PUT", "/v1/devices/\(id)", body: body, bearer: key) else { return }
            if r.status == 204 { saved.token = token; save(); return }
            guard r.status == 401 else { return }   // 401: expired there, so register again
            saved.deviceID = nil; saved.key = nil; saved.grants = [:]
            save()
        }
        struct Reply: Decodable { let id: String; let key: String }
        guard let r = try? await backend.call("POST", "/v1/devices", body: body), r.status == 201,
              let reply = try? JSONDecoder().decode(Reply.self, from: r.data) else { return }
        guard saved.on else {   // turned off while registering
            saved.deletions.append(Deletion(path: "/v1/devices/\(reply.id)", key: reply.key))
            save()
            return await flushDeletions()
        }
        saved.deviceID = reply.id; saved.key = reply.key; saved.token = token
        save()
    }

    /// The send token for one Mac, created on first use.
    func grant(hostID: String) async -> PushGrant? {
        guard saved.on, available, let backend = Backend.current, let id = saved.deviceID, let key = saved.key else { return nil }
        if let g = saved.grants[hostID] { return g }
        guard let r = try? await backend.call("POST", "/v1/devices/\(id)/grants", bearer: key), r.status == 201,
              let g = try? JSONDecoder().decode(PushGrant.self, from: r.data), saved.on, saved.deviceID == id else { return nil }
        saved.grants[hostID] = g
        save()
        return g
    }

    func forget(hostID: String) async {
        guard let g = saved.grants.removeValue(forKey: hostID), let id = saved.deviceID, let key = saved.key else { return }
        saved.deletions.append(Deletion(path: "/v1/devices/\(id)/grants/\(g.id)", key: key))
        save()
        await flushDeletions()
    }

    private func flushDeletions() async {
        guard let backend = Backend.current else { return }
        for d in saved.deletions {
            if let r = try? await backend.call("DELETE", d.path, bearer: d.key), [204, 401, 404].contains(r.status) {
                saved.deletions.removeAll { $0 == d }
                save()
            }
        }
    }
}
