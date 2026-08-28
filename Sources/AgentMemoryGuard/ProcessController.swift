import Darwin
import Foundation

protocol ProcessSignalSending: Sendable {
    func send(signal: Int32, to pid: Int32) -> Bool
}

struct SystemProcessSignaler: ProcessSignalSending {
    func send(signal: Int32, to pid: Int32) -> Bool {
        kill(pid, signal) == 0
    }
}

struct ProcessController: Sendable {
    private let scanner: ProcessScanner
    private let signaler: any ProcessSignalSending

    init(
        scanner: ProcessScanner = ProcessScanner(),
        signaler: any ProcessSignalSending = SystemProcessSignaler()
    ) {
        self.scanner = scanner
        self.signaler = signaler
    }

    func pause(identities: [ProcessIdentity]) -> [ProcessIdentity] {
        var paused: [ProcessIdentity] = []
        for identity in identities.reversed()
        where scanner.identityMatches(identity) && !scanner.isStopped(identity) {
            if signaler.send(signal: SIGSTOP, to: identity.pid) {
                paused.append(identity)
            }
        }
        return paused.reversed()
    }

    func resume(identities: [ProcessIdentity]) -> [ProcessIdentity] {
        var resumed: [ProcessIdentity] = []
        for identity in identities where scanner.identityMatches(identity) {
            if signaler.send(signal: SIGCONT, to: identity.pid) {
                resumed.append(identity)
            }
        }
        return resumed
    }
}
