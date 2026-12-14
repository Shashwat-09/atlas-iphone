import Foundation
import AtlasKit

/// Settles one laptop call exactly once: with its own result, with AtlasError.timeout, or when the caller is cancelled.
private final class TimeoutRace<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    private var early: Result<T, Error>?
    private var settled = false
    private var tasks: [Task<Void, Never>] = []

    func begin(_ c: CheckedContinuation<T, Error>) {
        lock.lock()
        if let r = early {
            lock.unlock()
            c.resume(with: r)
            return
        }
        continuation = c
        lock.unlock()
    }

    /// Keeps a task so it is cancelled once the call is settled.
    func hold(_ t: Task<Void, Never>) {
        lock.lock()
        let late = settled
        if !late { tasks.append(t) }
        lock.unlock()
        if late { t.cancel() }
    }

    func settle(_ r: Result<T, Error>) {
        lock.lock()
        if settled {
            lock.unlock()
            return
        }
        settled = true
        let c = continuation
        continuation = nil
        if c == nil { early = r }
        let all = tasks
        tasks = []
        lock.unlock()
        for t in all { t.cancel() }
        c?.resume(with: r)
    }
}

/// Runs a laptop call and gives up after `seconds` (20 s on Home and Chat) with AtlasError.timeout.
/// It does not wait for a call that ignores cancellation (a PhoneLink request only ends at its own timeout):
/// the caller gets AtlasError.timeout on time and the late result is dropped.
func withLaptopTimeout<T>(_ seconds: Double, _ operation: @escaping () async throws -> T) async throws -> T {
    let race = TimeoutRace<T>()
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<T, Error>) in
            race.begin(c)
            race.hold(Task {
                do {
                    let v = try await operation()
                    race.settle(.success(v))
                } catch {
                    race.settle(.failure(error))
                }
            })
            race.hold(Task {
                try? await Task.sleep(nanoseconds: UInt64(max(seconds, 0) * 1_000_000_000))
                race.settle(.failure(AtlasError.timeout))
            })
        }
    } onCancel: {
        race.settle(.failure(CancellationError()))
    }
}

/// Plain words for a failed call.
func laptopErrorLine(_ error: Error, fallback: String) -> String {
    if let e = error as? AtlasError {
        switch e {
        case .notConnected: return "Your laptop is away. Try again when it is back."
        case .timeout: return "Atlas took too long to answer. Try again."
        case .laptop(let m): return m.isEmpty ? fallback : m
        default: return fallback
        }
    }
    return fallback
}
