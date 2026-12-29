import FolioCore
import Foundation

// The Swift side of packages/sync/src/client.ts.

public enum Phase: String, Sendable {
    /// No server. The library works as always.
    case notConnected
    /// The Keychain still knows a server, but the library here is new: the app was removed and installed again. Ask, then `connectAgain()`.
    case remembered
    /// Connected, nothing is sent.
    case off
    /// This library was in sync with another server. Ask the reader before `connect(code, takeOver: true)`.
    case otherServer
    case idle, syncing
    /// Will try again at `retryAt`.
    case waiting
}

public struct Status: Equatable, Sendable {
    public var phase = Phase.notConnected
    /// Address of the server.
    public var server: String?
    public var problem: Problem?
    public var pending = 0
    public var unread = 0
    public var tooLarge = 0
    /// Files are still to be sent. With the problem `filesFull` or `noFiles` they wait, and notes go on.
    public var filesPending = false
    /// Books from the extension that could not be added yet.
    public var arrivalsWaiting = 0
    public var lastSyncedAt: String?
    public var retryAt: Date?
    public init() {}
}
public struct Device: Identifiable, Equatable, Sendable {
    public var id: String
    /// nil when it has not said one yet.
    public var name: String?
    /// A browser extension that can only add books.
    public var isExtension: Bool
    public var created: Date
    /// About an hour exact.
    public var seen: Date
    public var isThisOne: Bool
}
public enum Received: Sendable { case added, alreadyHere, refused }

public struct FolioSyncOptions: Sendable {
    public var library: any LibraryStore
    public var files: any FileStore
    public var secrets: any SecretStore
    /// For the list of devices: "iPad". Sealed before it is sent.
    public var deviceName: String
    /// Adds a book that the extension sent. Must be the app's own import with all its checks, because this file is as untrusted as any other.
    /// `refused` throws it away; an error tries again later.
    public var receive: @Sendable (URL, Arrival) async throws -> Received
    /// Waits until the library on the screen may change, for example until the reader has finished typing.
    public var mayWrite: @Sendable () async -> Void = {}
    /// Called after sync has written rows, or a picture has come.
    public var didWrite: @Sendable ([RowChange]) async -> Void = { _ in }
    public var onStatus: @Sendable (Status) -> Void = { _ in }
    public var now: @Sendable () -> Date = { Date() }

    public init(library: any LibraryStore, files: any FileStore, secrets: any SecretStore, deviceName: String, receive: @escaping @Sendable (URL, Arrival) async throws -> Received) {
        self.library = library
        self.files = files
        self.secrets = secrets
        self.deviceName = deviceName
        self.receive = receive
    }
}

/// Passes on every commit of sync that touches the library, at a moment when the app allows it.
private struct PoliteStore: LibraryStore {
    let inner: any LibraryStore
    let options: FolioSyncOptions
    var kinds: [SyncType] { inner.kinds }
    var shapes: String { inner.shapes }
    func canShow(_ type: SyncType, _ data: Doc) -> Bool { inner.canShow(type, data) }
    func syncState() async throws -> SyncState? { try await inner.syncState() }
    func load(only: Set<SyncType>?) async throws -> Snapshot { try await inner.load(only: only) }
    func removeOldNotebooks() async throws -> Bool { try await inner.removeOldNotebooks() }
    func changeCount() async -> Int { await inner.changeCount() }
    func deviceMark() -> String? { inner.deviceMark() }
    func setDeviceMark(_ device: String) throws { try inner.setDeviceMark(device) }
    func commit(_ batch: SyncBatch) async throws -> Bool {
        if !batch.rows.isEmpty { await options.mayWrite() }
        try Task.checkCancellation()
        guard try await inner.commit(batch) else { return false }
        if !batch.rows.isEmpty { await options.didWrite(batch.rows) }
        return true
    }
}

/// What this device keeps to reach the server. Only ever in the Keychain.
private struct Connected: Codable {
    var url: String
    var code: String
    /// Set while a code change is on its way, because its answer can be lost.
    var nextCode: String?
    var device: String
    var token: String
    var server: String?
    var keyId: String?
    var key: Data?
    var keys: LibraryKeys? { keyId.flatMap { id in key.map { LibraryKeys(keyId: id, raw: $0) } } }
}
private struct Label: Codable {
    var name: String
    var key: String?
}
private let connection = "connection"
/// A connection that has not been confirmed. Trying again with the same token does not make a second device.
private let trying = "connecting"
private let setup = "setupCode"
private let deviceName = "device"
private let firstWait = 5.0, longestWait = 15.0 * 60, quiet = 2.0, every = 5.0 * 60

/// Optional sync through the reader's own server. Until `connect`, nothing leaves the device. Losing the connection, disconnecting or erasing
/// the server never removes anything from the library here.
public actor FolioSync {
    private let options: FolioSyncOptions
    private let store: any LibraryStore
    public private(set) var status = Status()
    private var timer: Task<Void, Never>?
    private var running: Task<Status, Never>?
    private var failures = 0
    private var started = false
    private var cleaned = false
    /// Notebooks that were deleted long ago are looked for once, after the first complete sync.
    private var tidied = false
    /// Where the library and the server stood after the last run that left nothing to do.
    private var settled: (changes: Int, library: String, version: Int)?

    public init(_ options: FolioSyncOptions) {
        self.options = options
        store = PoliteStore(inner: options.library, options: options)
    }

    @discardableResult
    private func show(_ change: (inout Status) -> Void) -> Status {
        var next = status
        (next.problem, next.retryAt) = (nil, nil)
        change(&next)
        status = next
        options.onStatus(next)
        return next
    }
    private func secret<T: Decodable>(_ name: String) throws -> T? { try options.secrets.get(name).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
    private func setSecret(_ name: String, _ value: (some Encodable)?) throws { try options.secrets.set(name, value.map { try JSONEncoder().encode($0) }) }
    private func forgetSecret(_ name: String) throws { try options.secrets.set(name, nil) }
    private func saved() throws -> Connected? { try secret(connection) }
    /// The connection with its keys, for everything that asks the server.
    private func open() throws -> (c: Connected, keys: LibraryKeys, remote: Remote) {
        guard let c = try saved(), let keys = c.keys else { throw RemoteError(.notConnected) }
        return (c, keys, Remote(url: c.url, token: c.token))
    }
    private func commitState(_ change: (inout SyncState) -> Void) async throws {
        guard var state = try await options.library.syncState() else { return }
        change(&state)
        var batch = SyncBatch()
        batch.state = state
        _ = try await options.library.commit(batch)
    }

    /// Where this device stands. Asks nothing of the network.
    @discardableResult
    public func refresh() async -> Status {
        do {
            let c = try saved(), state = try await options.library.syncState(), isOther = try c == nil && (secret(trying) as Connected?)?.server != nil
            return show {
                ($0.server, $0.unread, $0.lastSyncedAt) = (c?.url, state?.unread.count ?? 0, state?.lastSyncedAt)
                if c == nil { ($0.pending, $0.tooLarge, $0.filesPending, $0.arrivalsWaiting) = (0, 0, false, 0) }
                $0.phase = c == nil ? (isOther ? .otherServer : .notConnected) : state == nil ? .remembered : state!.on ? .idle : .off
            }
        } catch { return show { ($0.phase, $0.problem) = (.waiting, problem(error)) } }
    }

    // MARK: Connecting

    /// First step of a new server: the value that the reader pastes into Cloudflare. Asking again gives the same one.
    public func prepareServer() throws -> String {
        let code = try (secret(setup) as String?) ?? newCode()
        try setSecret(setup, code)
        return try setupValue(code)
    }

    /// Connects this device. `typed` is a connection code, or only the server's address right after `prepareServer`.
    /// Throws a RemoteError: `wrongCode`, `notSetUp`, `inUse` (see `replace`), `offline`…
    @discardableResult
    public func connect(_ typed: String, takeOver: Bool = false, replace: Bool = false) async throws -> Status {
        let url: String, code: String
        switch Connection(typed) {
        case .library(let u, let c)?: (url, code) = (u, c)
        case .add?: throw RemoteError(.wrongCode)
        case nil:
            guard let u = serverAddress(typed), let c: String = try secret(setup) else { throw RemoteError(.wrongCode) }
            (url, code) = (u, c)
        }
        return try await connect(url, code, takeOver, replace)
    }
    /// After the app was removed and installed again.
    @discardableResult
    public func connectAgain() async throws -> Status {
        guard let c = try saved() else { throw RemoteError(.notConnected) }
        return try await connect(c.url, c.code, false, false)
    }
    /// After `otherServer`: goes on with that connection, or gives it up.
    @discardableResult
    public func decideOtherServer(takeOver: Bool) async throws -> Status {
        guard let c: Connected = try secret(trying) else { throw RemoteError(.notConnected) }
        if takeOver { return try await connect(c.url, c.code, true, false) }
        try? await Remote(url: c.url, token: c.token).removeDevice("me")
        try forgetSecret(trying)
        return await refresh()
    }

    private func connect(_ url: String, _ code: String, _ takeOver: Bool, _ replace: Bool) async throws -> Status {
        await halt()
        let library = options.library, old: Connected? = try secret(trying)
        var c = old?.url == url && old?.code == code ? old! : Connected(url: url, code: code, device: UUID().uuidString.lowercased(), token: newToken())
        try setSecret(trying, c)
        let fresh = randomBytes(32), freshId = hex(randomBytes(8))
        let answer = try await Remote(url: url).connect(ConnectRequest(
            proof: joinProof(code), device: c.device, tokenHash: sha256Hex(c.token), keyId: freshId, wrappedKey: wrapLibraryKey(fresh, code: code, keyId: freshId),
            replace: replace ? true : nil
        ))
        c.server = answer.server
        let state = try await library.syncState(), isOther = state.map { $0.server != answer.server } ?? false
        if isOther, !takeOver {
            try setSecret(trying, c)
            return await refresh()
        }
        c.keyId = answer.info.keyId
        do { c.key = try unwrapLibraryKey(answer.info.wrappedKey, code: code, keyId: answer.info.keyId) } catch { throw RemoteError(.damaged, "key") }
        let keys = c.keys!

        // Counting starts again on another server. Under the old name, one used before would take new edits for old ones.
        let device = isOther ? UUID().uuidString.lowercased() : try await ownName(state)
        var batch = SyncBatch()
        batch.startOver = isOther
        if isOther, let state { batch.entries = waitingRows(try await library.load(only: nil), state, library, keys, device) }
        if var state, !isOther {
            (state.on, state.device) = (true, device)
            batch.state = state
        } else {
            // Another name than the server's own, so that the first sync offers it everything, also what waits beside the library.
            batch.state = SyncState(server: answer.server, library: "", device: device)
        }
        _ = try await library.commit(batch)
        // Stopped before this, the next connection finds a name without its mark and makes one more.
        if isOther { try keepName(device) }
        // Replaced only now, so that a failure leaves the earlier connection as it was.
        let before = try saved()
        try setSecret(connection, c)
        try forgetSecret(trying)
        try forgetSecret(setup)
        (cleaned, tidied, settled, failures) = (false, false, nil, 0)
        if let before, before.token != c.token { try? await Remote(url: before.url, token: before.token).removeDevice("me") }
        try? await Remote(url: url, token: c.token).label("me", seal(Label(name: options.deviceName), keys, c.device))
        await refresh()
        plan(0)
        return status
    }
    private func seal(_ label: Label, _ keys: LibraryKeys, _ device: String) throws -> String {
        try keys.sealSmall(String(decoding: JSONEncoder().encode(label), as: UTF8.self), as: device)
    }

    /// The name under which this device edits. A library that came from a backup or another device must not go on under its old one: that device,
    /// or this one before the backup was put back, has used it for other edits.
    private func ownName(_ state: SyncState?) async throws -> String {
        if let state, options.library.deviceMark() == state.device, try (secret(deviceName) as String?) == state.device { return state.device }
        let new = UUID().uuidString.lowercased()
        if var state {
            var batch = SyncBatch()
            // Edits that were not sent get the new name too. The old one may stand for a different text elsewhere.
            for (k, var e) in try await options.library.load(only: nil).entries where e.dirty && !e.sent && e.by == state.device {
                let count = (e.clock[e.by] ?? 1) - 1
                e.clock[e.by] = count > 0 ? count : nil
                (e.by, e.clock[new]) = (new, 1)
                batch.entries.append((k, e))
            }
            state.device = new
            batch.state = state
            _ = try await options.library.commit(batch)
        }
        // Last: stopped before this, the next start makes one more name, and nothing is lost.
        try keepName(new)
        return new
    }
    private func keepName(_ device: String) throws {
        try setSecret(deviceName, device)
        try options.library.setDeviceMark(device)
    }

    // MARK: Codes and devices

    /// The one code to keep and to enter or scan on the next device. nil when another device has changed it.
    public func connectionCode() async throws -> String? {
        let (saved, _, remote) = try open()
        guard let info = try await remote.open() else { throw RemoteError(.notConnected) }
        for code in [saved.nextCode, saved.code].compactMap({ $0 }) where (try? unwrapLibraryKey(info.wrappedKey, code: code, keyId: info.keyId)) != nil {
            if saved.nextCode != nil {
                var c = saved
                (c.code, c.nextCode) = (code, nil)
                try setSecret(connection, c)
            }
            return Connection.library(url: saved.url, code: code).text
        }
        return nil
    }
    /// A new code for the same library. The old one no longer connects anything; connected devices stay connected.
    public func changeCode() async throws -> String {
        guard try await connectionCode() != nil else { throw RemoteError(.wrongCode) }
        var (c, _, remote) = try open()
        guard let info = try await remote.open(), let raw = c.key, info.keyId == c.keyId else { throw RemoteError(.notConnected) }
        let code = newCode()
        c.nextCode = code
        try setSecret(connection, c)
        try await remote.changeCode(info.library, setup: setupValue(code), wrappedKey: wrapLibraryKey(raw, code: code, keyId: info.keyId))
        (c.code, c.nextCode) = (code, nil)
        try setSecret(connection, c)
        return Connection.library(url: c.url, code: code).text
    }

    public func devices() async throws -> [Device] {
        let (_, keys, remote) = try open()
        return try await remote.devices().map { d in
            Device(id: d.id, name: label(keys, d.id, d.label)?.name, isExtension: d.role == "add", created: Date(timeIntervalSince1970: d.created / 1000),
                   seen: Date(timeIntervalSince1970: d.seen / 1000), isThisOne: d.me)
        }
    }
    private func label(_ keys: LibraryKeys, _ id: String, _ text: String?) -> Label? {
        text.flatMap { try? keys.open($0, as: id) }.flatMap { try? JSONDecoder().decode(Label.self, from: Data($0.utf8)) }
    }
    /// A lost or stolen device. It stops at its next request; what it has already is still on it. Then `changeCode`.
    public func removeDevice(_ id: String) async throws { try await open().remote.removeDevice(id) }
    /// Returns the code for one browser extension. It can add books and do nothing else. Shown once.
    public func addExtension(_ name: String) async throws -> String {
        let (c, keys, remote) = try open(), device = UUID().uuidString.lowercased(), token = newToken(), key = hex(randomBytes(32))
        try await remote.addSender(id: device, tokenHash: sha256Hex(token), label: seal(Label(name: name, key: key), keys, device))
        return Connection.add(url: c.url, device: device, token: token, key: key).text
    }

    /// Stops sending. The copy on the server and the library here both stay.
    public func turnOff() async throws {
        await halt()
        try await commitState { $0.on = false }
        await refresh()
    }
    public func turnOn() async throws {
        _ = try open()
        try await commitState { $0.on = true }
        await refresh()
        plan(0)
    }
    /// Forgets the server on this device. Also works without a connection; then the device stays in the list until it is removed there.
    public func disconnect() async throws {
        try await turnOff()
        for name in [connection, trying] {
            if let c: Connected = try secret(name) { try? await Remote(url: c.url, token: c.token).removeDevice("me") }
        }
        try await forget()
    }
    private func forget() async throws {
        for name in [connection, trying] { try forgetSecret(name) }
        await refresh()
    }
    /// Deletes every note, file and device on the server. The libraries on the devices stay. The code can connect again later.
    public func eraseServer() async throws {
        let remote = try open().remote
        try await turnOff()
        while try await !remote.erase() {}
        try await forget()
    }

    // MARK: Running

    /// Call after every write to the library. Waits for a quiet moment, so turning pages does not send each page.
    public func changed() {
        if started, status.phase == .idle || status.phase == .syncing { plan(quiet) }
    }
    /// Begins syncing by itself. Also when the app comes back.
    public func start() async {
        started = true
        if running == nil, await refresh().phase == .idle { plan(0) }
    }
    /// The app leaves the screen. What runs may still finish.
    public func stop() {
        started = false
        timer?.cancel()
    }
    private func halt() async {
        timer?.cancel()
        running?.cancel()
        _ = await running?.value
        timer?.cancel()
    }
    private func plan(_ seconds: TimeInterval) {
        timer?.cancel()
        guard started else { return }
        timer = Task { [weak self] in
            guard (try? await Task.sleep(for: .seconds(seconds))) != nil else { return }
            await self?.syncNow()
        }
    }

    /// Never throws: the result is in the status.
    @discardableResult
    public func syncNow() async -> Status {
        if let running { return await running.value }
        let task = Task { await self.once() }
        running = task
        let result = await task.value
        running = nil
        return result
    }

    private func once() async -> Status {
        // Only a run that is asked for replaces a planned one; this may itself have been started by the timer.
        let before = await refresh()
        guard before.phase == .idle else { return before }
        show { $0.phase = .syncing }
        do {
            let library = options.library, now = options.now, (_, keys, remote) = try open()
            _ = try await ownName(try await library.syncState())
            guard let info = try await remote.open(), info.keyId == keys.keyId else { throw RemoteError(.notConnected) }
            let engine = SyncEngine(store: store, remote: remote, now: now), files = FileSync(store: store, files: options.files, remote: remote, now: now)
            var report = Report()
            // Asked before the library is read, so whatever the reader writes from now on counts as new.
            var changes = await library.changeCount()
            let isSettled = settled.map { changes == $0.changes && info.library == $0.library && info.version == $0.version } ?? false
            if isSettled {
                try await commitState { $0.lastSyncedAt = isoStamp(now()) }
                (report.pending, report.tooLarge, report.unread) = (status.pending, status.tooLarge, status.unread)
            } else {
                report = try await engine.sync(info, keys)
                if !tidied, report.pending == report.tooLarge, report.unread == 0 {
                    tidied = true
                    if try await library.removeOldNotebooks() {
                        changes = await library.changeCount()
                        report = try await engine.sync(await remote.open() ?? info, keys)
                        await options.didWrite([])
                    }
                }
            }
            var arrived = (added: 0, waiting: 0)
            if info.files {
                arrived = try await takeArrivals(keys, remote)
                if arrived.added > 0 {
                    changes = await library.changeCount()
                    report = try await engine.sync(await remote.open() ?? info, keys)
                }
            }
            let state = try await library.syncState(), isDone = isSettled && arrived.added == 0
            show {
                ($0.phase, $0.pending, $0.unread, $0.tooLarge) = (.syncing, report.pending, report.unread, report.tooLarge)
                ($0.lastSyncedAt, $0.arrivalsWaiting, $0.filesPending) = (state?.lastSyncedAt, arrived.waiting, !isDone)
            }
            var filesProblem: Problem? = info.files ? nil : .noFiles, missing = 0
            if info.files, !isDone {
                // Cleaning goes first: it makes room, and it notices what has to be sent again.
                if !cleaned { try await files.clean(keys) }
                cleaned = true
                do { try await files.upload(keys) } catch let e as RemoteError where e.problem == .filesFull {
                    // Notes matter more: they go on while files wait for room.
                    filesProblem = e.problem
                }
                let pictures = try await files.fetchPictures(keys)
                missing = pictures.missing
                if pictures.came > 0 { await options.didWrite([]) }
            }
            failures = 0
            if !isDone {
                let isComplete = report.pending == report.tooLarge && missing == 0 && filesProblem != .filesFull
                settled = isComplete ? state.map { (changes, $0.library, $0.cursor) } : nil
            }
            // Whatever is left was changed while this ran.
            if status.phase == .syncing { plan(report.pending > report.tooLarge ? quiet : every) }
            return show { ($0.phase, $0.filesPending, $0.problem) = (.idle, filesProblem != nil || missing > 0, filesProblem) }
        } catch { return await failed(error) }
    }
    private func problem(_ error: Error) -> Problem { (error as? RemoteError)?.problem ?? (error is SealError ? .damaged : .failed) }
    private func failed(_ error: Error) async -> Status {
        if error is CancellationError || Task.isCancelled { return show { $0.phase = .idle } }
        let problem = problem(error)
        if problem == .notConnected {
            // Removed from another device, or the server was erased. Do not quietly upload everything again: wait for the reader.
            try? await commitState { $0.on = false }
            try? await forget()
            return show { $0.problem = problem }
        }
        let wait = max((error as? RemoteError)?.retryAfter ?? 0, min(longestWait, firstWait * pow(2, Double(failures))) * .random(in: 0.75 ... 1.25))
        failures = min(failures + 1, 20)
        plan(wait)
        // The reader wants to know what waits above all when nothing goes.
        let pending = try? await SyncEngine(store: store, remote: try open().remote, now: options.now).waiting()
        return show {
            $0.pending = pending ?? $0.pending
            ($0.phase, $0.problem, $0.retryAt) = (.waiting, problem, options.now().addingTimeInterval(wait))
        }
    }

    /// Books from the extension. Each is removed from the server only after the library has it.
    private func takeArrivals(_ keys: LibraryKeys, _ remote: Remote) async throws -> (added: Int, waiting: Int) {
        var added = 0, waiting = 0
        for item in try await remote.arrivals() {
            guard let secret = label(keys, item.sender, item.label)?.key, isHex64(secret) else {
                waiting += 1
                continue
            }
            do {
                let own = LibraryKeys(keyId: senderKeyId(item.sender), raw: unhex(secret))
                guard let arrival = try Arrival(json: own.open(item.body, as: item.key)) else {
                    waiting += 1 // From a newer extension, perhaps.
                    continue
                }
                guard own.name(ofFile: arrival.sha256) == item.key else { throw RemoteError(.damaged) }
                let isHere = try await options.library.load(only: [.book]).rows.contains { $0.data.json["edition"]?["sha256"]?.string == arrival.sha256 }
                if !isHere {
                    let file = options.files.incomingFile("\(arrival.sha256).arrival")
                    defer { try? FileManager.default.removeItem(at: file) }
                    try await openFile(own, item.key, sha256: arrival.sha256, sizeBytes: arrival.sizeBytes, into: file) { try await remote.arrivalPart(item.sender, item.key, $0) }
                    if case .added = try await options.receive(file, arrival) { added += 1 }
                }
                try await remote.takeArrival(item.sender, item.key)
            } catch {
                // What does not fit together never will. Anything else may work next time.
                let problem = (error as? RemoteError)?.problem
                if error is NewerSealError {
                    waiting += 1
                } else if error is SealError || problem == .damaged {
                    try await remote.takeArrival(item.sender, item.key)
                } else if error is CancellationError || (problem != nil && problem != .notUploaded && problem != .noSpace) {
                    throw error
                } else {
                    waiting += 1
                }
            }
        }
        return (added, waiting)
    }

    /// Fetches the file of one book. After a lost connection the next call goes on where this one stopped.
    public func download(_ edition: Edition, progress: Progress? = nil) async throws {
        let (_, keys, remote) = try open()
        try await FileSync(store: options.library, files: options.files, remote: remote, now: options.now).download(keys, edition, progress: progress)
    }
}
/// The extension's key is a small library key of its own. This is its name in the seal.
func senderKeyId(_ device: String) -> String { String(device.replacingOccurrences(of: "-", with: "").prefix(16)) }
