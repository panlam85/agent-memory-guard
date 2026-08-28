import Darwin
import Foundation

struct LocalStateStore {
    private let directoryURL: URL
    private let fileManager: FileManager

    init(
        directoryURL: URL? = nil,
        fileManager: FileManager = .default
    ) {
        self.fileManager = fileManager
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
            self.directoryURL = base.appendingPathComponent("Agent Memory Guard", isDirectory: true)
        }
    }

    func loadPausedWorkloads() -> [PausedWorkload] {
        load([PausedWorkload].self, from: "paused-workloads.json") ?? []
    }

    func savePausedWorkloads(_ workloads: [PausedWorkload]) {
        save(workloads, to: "paused-workloads.json")
    }

    func loadEvents() -> [GuardEvent] {
        load([GuardEvent].self, from: "events.json") ?? []
    }

    func saveEvents(_ events: [GuardEvent]) {
        save(Array(events.prefix(200)), to: "events.json")
    }

    private func load<Value: Decodable>(_ type: Value.Type, from filename: String) -> Value? {
        let url = directoryURL.appendingPathComponent(filename)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder.guardStore.decode(type, from: data)
    }

    private func save<Value: Encodable>(_ value: Value, to filename: String) {
        do {
            try fileManager.createDirectory(
                at: directoryURL,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            let data = try JSONEncoder.guardStore.encode(value)
            let url = directoryURL.appendingPathComponent(filename)
            try data.write(to: url, options: .atomic)
            chmod(url.path, S_IRUSR | S_IWUSR)
        } catch {
            // Monitoring and process recovery must continue even if the local audit file is unavailable.
        }
    }
}

private extension JSONEncoder {
    static var guardStore: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}

private extension JSONDecoder {
    static var guardStore: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
