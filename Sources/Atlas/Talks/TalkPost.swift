import Foundation
import AtlasKit

/// The background upload: iOS sends the files itself, also while Atlas is closed, and wakes it for the answers.
/// Holds no words and no title; an upload's name (taskDescription) is only ids. Never logs anything.
final class TalkPost: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    /// An upload ended: its name, the HTTP status (0 without an answer), the answer, and whether it was called off.
    typealias Done = @Sendable (_ name: String, _ status: Int, _ body: Data, _ calledOff: Bool) -> Void

    static let identifier = (Bundle.main.bundleIdentifier ?? "atlas") + ".talks"

    private let done: Done
    private let idle: @Sendable () -> Void
    private let lock = NSLock()
    private var bodies: [Int: Data] = [:]
    private(set) var session: URLSession!

    init(done: @escaping Done, idle: @escaping @Sendable () -> Void) {
        self.done = done
        self.idle = idle
        super.init()
        let c = URLSessionConfiguration.background(withIdentifier: TalkPost.identifier)
        c.sessionSendsLaunchEvents = true
        c.isDiscretionary = false
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.httpMaximumConnectionsPerHost = 2
        c.timeoutIntervalForRequest = 120
        // The laptop may be off for days; after a week the upload is simply made again.
        c.timeoutIntervalForResource = 7 * 86_400
        session = URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }

    /// `wait`: seconds before iOS may start it.
    func send(_ request: URLRequest, file: URL, name: String, wait: Double) {
        let task = session.uploadTask(with: request, fromFile: file)
        task.taskDescription = name
        if wait > 0 { task.earliestBeginDate = Date().addingTimeInterval(wait) }
        task.resume()
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        // An answer is a short line of JSON; more than this isn't ours.
        if (bodies[dataTask.taskIdentifier]?.count ?? 0) + data.count <= 262_144 {
            bodies[dataTask.taskIdentifier, default: Data()].append(data)
        }
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        lock.lock()
        let body = bodies.removeValue(forKey: task.taskIdentifier) ?? Data()
        lock.unlock()
        let status = error == nil ? ((task.response as? HTTPURLResponse)?.statusCode ?? 0) : 0
        done(task.taskDescription ?? "", status, body, (error as? URLError)?.code == .cancelled)
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        idle()
    }
}
