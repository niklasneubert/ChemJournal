import Darwin
import Foundation

/// Startet und verwaltet den lokalen, 100 % offline laufenden QM-NMR-Server (`standalone_server.py`) für ChemJournal.
@MainActor
final class LocalNMRServer {
    static let shared = LocalNMRServer()

    enum ServerError: LocalizedError {
        case runtimeMissing
        case pythonMissing
        case startupFailed(String)

        var errorDescription: String? {
            switch self {
            case .runtimeMissing:
                return String(localized: "Lokales NMR-Simulator-Paket (NMRSimulator) wurde nicht gefunden.")
            case .pythonMissing:
                return String(localized: "Keine passende Python-Umgebung (mit RDKit/FastAPI) für den NMR-Simulator gefunden.")
            case .startupFailed(let detail):
                return String(localized: "Lokaler NMR-Server konnte nicht gestartet werden: \(detail)")
            }
        }
    }

    private var process: Process?
    private var runningURL: URL?
    private var startupTask: Task<URL, Error>?
    private var stderrBuffer = Data()

    private init() {}

    /// Liefert die laufende lokale Server-URL oder startet den Server bei Bedarf im Hintergrund.
    func ensureStarted() async throws -> URL {
        if let url = runningURL, let proc = process, proc.isRunning {
            return url
        }
        if let task = startupTask {
            return try await task.value
        }

        let task = Task<URL, Error> { @MainActor in
            defer { self.startupTask = nil }
            return try await self.launchAndWait()
        }
        startupTask = task
        return try await task.value
    }

    /// Beendet den lokalen NMR-Server sauber beim Beenden von ChemJournal.
    func stop() {
        startupTask?.cancel()
        startupTask = nil
        stopProcess()
    }

    private func stopProcess() {
        if let proc = process, proc.isRunning {
            proc.terminate()
        }
        process = nil
        runningURL = nil
    }

    // MARK: - Start & Health-Check

    private func launchAndWait() async throws -> URL {
        stopProcess()

        guard let nmrRoot = Self.resolveNMRRootURL() else {
            throw ServerError.runtimeMissing
        }
        let serverScript = nmrRoot.appendingPathComponent("backend/standalone_server.py")
        guard FileManager.default.isReadableFile(atPath: serverScript.path) else {
            throw ServerError.runtimeMissing
        }
        guard let pythonURL = Self.resolvePythonURL(nmrRoot: nmrRoot) else {
            throw ServerError.pythonMissing
        }

        let port = try Self.findFreeLocalPort()
        let proc = Process()
        proc.executableURL = pythonURL
        proc.currentDirectoryURL = nmrRoot

        var args = [
            serverScript.path,
            "--host", "127.0.0.1",
            "--port", String(port),
        ]
        if let dataDir = Self.resolveDataDirURL(nmrRoot: nmrRoot) {
            args.append(contentsOf: ["--data-dir", dataDir.path])
        }
        proc.arguments = args

        var env = ProcessInfo.processInfo.environment
        env["PYTHONUNBUFFERED"] = "1"
        env["PYTHONDONTWRITEBYTECODE"] = "1"
        env["NMR_CORS_ORIGINS"] = "*"
        if let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let projectsDir = appSupport.appendingPathComponent("ChemJournal", isDirectory: true)
            try? FileManager.default.createDirectory(at: projectsDir, withIntermediateDirectories: true)
            env["NMR_PROJECTS_FILE"] = projectsDir.appendingPathComponent("nmr_projects.json").path
        }
        proc.environment = env

        let stderrPipe = Pipe()
        stderrBuffer.removeAll()
        stderrPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.stderrBuffer.append(chunk)
                if self.stderrBuffer.count > 8192 {
                    self.stderrBuffer.removeFirst(self.stderrBuffer.count - 8192)
                }
            }
        }
        proc.standardError = stderrPipe
        proc.standardOutput = FileHandle.nullDevice

        proc.terminationHandler = { [weak self] finished in
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            Task { @MainActor [weak self] in
                guard self?.process === finished else { return }
                self?.process = nil
                self?.runningURL = nil
            }
        }

        do {
            try proc.run()
        } catch {
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            throw ServerError.startupFailed(error.localizedDescription)
        }

        self.process = proc

        let baseURL = URL(string: "http://127.0.0.1:\(port)/")!
        let healthURL = URL(string: "http://127.0.0.1:\(port)/healthz")!

        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.timeoutIntervalForRequest = 1.0
        sessionConfig.timeoutIntervalForResource = 1.0
        let session = URLSession(configuration: sessionConfig)

        // Scientific libraries and the prediction database may take time to load on a cold start.
        let deadline = ContinuousClock.now.advanced(by: .seconds(90))
        while ContinuousClock.now < deadline {
            if Task.isCancelled {
                proc.terminate()
                throw CancellationError()
            }
            if !proc.isRunning {
                let logText = String(data: stderrBuffer, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let detail = logText.isEmpty ? "Exit-Code \(proc.terminationStatus)" : String(logText.suffix(400))
                throw ServerError.startupFailed(detail)
            }
            if let (_, response) = try? await session.data(from: healthURL),
               let http = response as? HTTPURLResponse,
               http.statusCode == 200 {
                self.runningURL = baseURL
                return baseURL
            }
            try await Task.sleep(for: .milliseconds(350))
        }

        proc.terminate()
        throw ServerError.startupFailed(String(localized: "Zeitüberschreitung beim Start des lokalen NMR-Servers."))
    }

    // MARK: - Pfad-Auflösung

    private nonisolated static func resolveNMRRootURL() -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let resURL = Bundle.main.resourceURL {
            candidates.append(resURL.appendingPathComponent("NMRSimulator", isDirectory: true))
        }

        for dir in candidates {
            let script = dir.appendingPathComponent("backend/standalone_server.py")
            if fm.isReadableFile(atPath: script.path) {
                return dir
            }
        }
        return nil
    }

    private nonisolated static func resolveDataDirURL(nmrRoot: URL) -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = [
            nmrRoot.appendingPathComponent("data", isDirectory: true),
        ]
        if let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            candidates.append(appSupport.appendingPathComponent("ChemJournal/nmr_data", isDirectory: true))
        }

        for dir in candidates {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue {
                return dir
            }
        }
        return nil
    }

    private nonisolated static func resolvePythonURL(nmrRoot: URL) -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = [
            nmrRoot.appendingPathComponent(".venv/bin/python3"),
        ]
        if let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            candidates.append(appSupport.appendingPathComponent("ChemJournal/nmr_venv/bin/python3"))
        }
        candidates.append(URL(fileURLWithPath: "/opt/homebrew/bin/python3"))
        candidates.append(URL(fileURLWithPath: "/usr/local/bin/python3"))
        candidates.append(URL(fileURLWithPath: "/usr/bin/python3"))

        for url in candidates {
            if fm.isExecutableFile(atPath: url.path) {
                return url
            }
        }
        return nil
    }

    private nonisolated static func findFreeLocalPort() throws -> UInt16 {
        let sock = socket(AF_INET, SOCK_STREAM, 0)
        guard sock >= 0 else {
            throw ServerError.startupFailed("socket() fehlgeschlagen")
        }
        defer { close(sock) }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindResult = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            throw ServerError.startupFailed("bind() fehlgeschlagen")
        }

        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(sock, $0, &len)
            }
        }
        guard nameResult == 0 else {
            throw ServerError.startupFailed("getsockname() fehlgeschlagen")
        }
        return UInt16(bigEndian: addr.sin_port)
    }
}
