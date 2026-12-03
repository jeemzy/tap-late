import Foundation
import Observation
import OSLog
import TapLateCore
import UIKit

@MainActor @Observable final class AppModel {
    static let shared = AppModel()
    private(set) var repository: DeviceSessionRepository?
    private(set) var coordinator: SessionCoordinator?
    private(set) var rates: ECBRateStore?
    private(set) var inbox: CaptureInbox?
    @ObservationIgnored private var scanningInbox = false
    @ObservationIgnored private var inboxActive = false
    @ObservationIgnored private var wakeups = CaptureWakeups()
    @ObservationIgnored private var newestInboxCapture: CaptureInbox.Entry?
    private static let inboxLog = Logger(subsystem: "com.jeemzy.taplate", category: "capture-handoff")
    var openSessionID: UUID?
    var error: String?
    private(set) var isPreview = false
    @ObservationIgnored private var latestAdmission = 0

    private init() {
        do {
            #if DEBUG
            isPreview = ProcessInfo.processInfo.arguments.contains("--ui-testing")
            let directory = isPreview ? URL.temporaryDirectory.appendingPathComponent("TapLate-Preview-" + UUID().uuidString) : nil
            #else
            let directory: URL? = nil
            #endif
            let repository = try DeviceSessionRepository(directory: directory)
            self.repository = repository
            do {
                let documents = isPreview ? repository.directory : URL.documentsDirectory
                inbox = try CaptureInbox(documents: documents, storage: repository.directory)
            } catch {
                self.error = "Translate Inbox could not be created. Free some storage, then reopen tap-late."
            }
            let rateFile = repository.directory.appendingPathComponent("ecb-daily.json")
            rates = ECBRateStore(file: rateFile)
            #if DEBUG
            if isPreview {
                rates = try PreviewEngine.rates(file: rateFile)
            }
            #endif
            #if DEBUG
            if isPreview { coordinator = try SessionCoordinator(repository: repository, engine: PreviewEngine()) }
            else { coordinator = try SessionCoordinator(repository: repository, engine: AppleTranslationEngine(repository: repository)) }
            #else
            coordinator = try SessionCoordinator(repository: repository, engine: AppleTranslationEngine(repository: repository))
            #endif
            let saved = UserDefaults.standard.string(forKey: "taplate.defaultAppleEngine")
            if !isPreview, let saved, let kind = EngineKind(rawValue: saved), ApplePreference(engine: kind) != nil {
                coordinator?.defaultConfiguration = EngineConfiguration(engine: kind)
            }
        } catch {
            self.error = "Screenshot storage could not open. Restart the app and try again."
        }
    }

    @discardableResult func importImage(_ data: Data, override: EngineConfiguration? = nil, captureID: UUID? = nil, opensViewer: Bool = true) async throws -> UUID {
        guard let coordinator else { throw CocoaError(.fileWriteUnknown) }
        if opensViewer { latestAdmission += 1 }
        let ticket = latestAdmission
        let id = try await coordinator.importImage(data, override: override, captureID: captureID, normalize: { try await ImageImport.normalize($0) })
        if opensViewer, ticket == latestAdmission, coordinator.sessions.contains(where: { $0.id == id }) { openSessionID = id }
        return id
    }

    func importStitch(_ page: CapturedPage) throws {
        guard let coordinator else { throw CocoaError(.fileWriteUnknown) }
        latestAdmission += 1
        openSessionID = try coordinator.captureStitch(page)
    }

    func acceptURL(_ url: URL) {
        if url.isFileURL {
            acceptFileURL(url)
            return
        }
        guard url.scheme?.lowercased() == "taplate" else { return }
        guard let link = CaptureLink(url: url) else {
            error = "This screenshot link is invalid. Check the Back Tap in LiveContainer setup."
            return
        }
        guard let inbox, let repository else {
            error = "Translate Inbox is unavailable. Reopen tap-late and run the Shortcut again."
            return
        }
        Self.inboxLog.debug("Capture link received")
        do {
            if try repository.hasReceivedCapture(inbox.id(forFilename: link.filename)) { return }
            let firstRequest = !wakeups.names.contains(link.filename)
            if firstRequest { inbox.retry(filename: link.filename) }
            wakeups.enqueue(link)
            #if DEBUG
            let arguments = ProcessInfo.processInfo.arguments
            if isPreview, firstRequest, link.token == PreviewEngine.linkFixture,
               arguments.contains("--warm-link") || arguments.contains("--cold-link") {
                Task {
                    do { try await PreviewEngine.prepareLinkCapture(inbox) }
                    catch { self.error = error.localizedDescription }
                }
            }
            #endif
            Task { await scanInbox() }
        } catch { self.error = error.localizedDescription }
    }

    func watchInbox(active: Bool) async {
        inboxActive = active
        coordinator?.setActive(active)
        guard active else { return }
        while !Task.isCancelled {
            await scanInbox()
            do { try await Task.sleep(for: .milliseconds(wakeups.names.isEmpty ? 650 : 200)) }
            catch { break }
        }
    }

    private func acceptFileURL(_ url: URL) {
        guard url.isFileURL else { return }
        guard let inbox else { error = "Translate Inbox is unavailable. Reopen tap-late and share the image again."; return }
        do {
            try inbox.receive(url)
            Task { await scanInbox() }
        } catch {
            self.error = "Could not open the shared image. Download it on the iPhone, then share one PNG, JPEG or HEIC again. " + error.localizedDescription
        }
    }

    func scanInbox() async {
        guard inboxActive, !scanningInbox, let inbox, let repository, coordinator != nil else { return }
        scanningInbox = true
        defer { scanningInbox = false }
        do {
            let entries = try inbox.ready()
            if !entries.isEmpty { Self.inboxLog.debug("Completed inbox files discovered: \(entries.count)") }
            for entry in entries {
                guard inboxActive else { break }
                let filename = entry.url.lastPathComponent
                let targeted = inbox.isShortcutFile(entry) && wakeups.names.contains(filename)
                do {
                    if try !repository.hasReceivedCapture(entry.id) {
                        let bytes = try inbox.bytes(entry)
                        let isNewest = newestInboxCapture.map { $0.sortKey < entry.sortKey } ?? true
                        try await importImage(bytes, captureID: entry.id, opensViewer: isNewest)
                        if isNewest { newestInboxCapture = entry }
                        Self.inboxLog.debug("Inbox capture admitted to translation queue")
                    }
                    if targeted { wakeups.finish(filename) }
                    try inbox.stored(entry)
                } catch {
                    if targeted, (error as? ImageImportError) == .invalid {
                        wakeups.sawUnreadable(filename)
                        continue
                    }
                    if targeted { wakeups.finish(filename) }
                    inbox.report(entry)
                    self.error = "Could not import \(filename). " + error.localizedDescription
                        + " The inbox copy is still available. Replace it with a complete image or tap Retry."
                }
            }
            if inboxActive, let expired = wakeups.expired(at: Date()).last {
                Self.inboxLog.debug("Capture link expired before it could be imported")
                error = expired.unreadable
                    ? "The screenshot arrived but could not be opened as a complete PNG. Check Set Name and Save File in the Shortcut, then run it again."
                    : "The screenshot did not arrive in Translate Inbox. Check that Save File uses the same LiveContainer guest and run the Shortcut again."
            }
        } catch {
            self.error = "Translate Inbox could not be read. Check the guest’s Documents folder and reopen tap-late."
        }
    }

    var defaultPreference: ApplePreference {
        get { ApplePreference(engine: coordinator?.defaultConfiguration.engine ?? .appleFast) ?? .fast }
        set {
            coordinator?.defaultConfiguration = EngineConfiguration(engine: newValue.engine)
            if !isPreview { UserDefaults.standard.set(newValue.engine.rawValue, forKey: "taplate.defaultAppleEngine") }
        }
    }

    func languagesPrepared(for preference: ApplePreference) {
        guard let coordinator else { return }
        do {
            for session in coordinator.sessions where session.attempt.state == .needsPreparation && session.attempt.configuration.engine == preference.engine { try coordinator.retry(session.id) }
        } catch { self.error = error.localizedDescription }
    }

    func seedPreviewIfNeeded() {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        guard isPreview, !arguments.contains("--stitch-review"), !arguments.contains("--cold-link"),
              let coordinator, coordinator.sessions.isEmpty else { return }
        do {
            let image = PackingPreview.enabled ? PackingPreview.image()
                : PreviewEngine.freightDirection.map { PreviewEngine.freightImage(horizontal: $0) } ?? PreviewEngine.image()
            let id = try coordinator.capture(image)
            if ProcessInfo.processInfo.arguments.contains("--missing-original"), let repository {
                try FileManager.default.removeItem(at: repository.imageURL(id))
            }
            openSessionID = id
        } catch { self.error = error.localizedDescription }
        #endif
    }
}
