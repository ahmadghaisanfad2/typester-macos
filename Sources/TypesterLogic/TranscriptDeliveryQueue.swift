import Foundation

/// Hands finished transcripts to the paste step in the order they were
/// dictated, while some of them are still being cleaned up.
///
/// - Without cleanup and with nothing waiting, a transcript is delivered
///   synchronously, inside `enqueue`: exactly the behaviour Alir had before
///   cleanup existed.
/// - With cleanup, the transcript waits for its cleaner (which always returns,
///   see `TranscriptCleanup.run`) and for every transcript queued before it.
/// - `flush()` delivers everything still waiting at once, untouched, so a new
///   dictation (or an error) never races a pending paste or loses it.
///
/// Main thread only, like the paste it feeds (`@unchecked Sendable`: every
/// method asserts the main queue; cleanup results hop back to it).
public final class TranscriptDeliveryQueue<Payload>: @unchecked Sendable {
    public typealias Deliver = (_ text: String, _ payload: Payload) -> Void
    public typealias Cleanup = @Sendable (String) async -> String

    private struct Item {
        let id: Int
        let raw: String
        let payload: Payload
        var result: String?
        var task: Task<Void, Never>?
    }

    private var items: [Item] = []
    private var nextID = 0
    private let deliver: Deliver

    public init(deliver: @escaping Deliver) {
        self.deliver = deliver
    }

    /// Transcripts queued and not yet delivered.
    public var pendingCount: Int { items.count }

    public func enqueue(_ text: String, payload: Payload, cleanup: Cleanup?) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard cleanup != nil || !items.isEmpty else {
            deliver(text, payload)
            return
        }
        let id = nextID
        nextID += 1
        var item = Item(id: id, raw: text, payload: payload, result: cleanup == nil ? text : nil)
        if let cleanup {
            item.task = Task { [weak self] in
                let cleaned = await cleanup(text)
                guard let queue = self else { return }
                await MainActor.run { queue.complete(id: id, with: cleaned) }
            }
        }
        items.append(item)
        drain()
    }

    /// Delivers everything still waiting, in order, without waiting for
    /// cleanup: pending cleanups are cancelled and their input is used.
    public func flush() {
        dispatchPrecondition(condition: .onQueue(.main))
        for index in items.indices where items[index].result == nil {
            items[index].task?.cancel()
            items[index].result = items[index].raw
        }
        drain()
    }

    private func complete(id: Int, with text: String) {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].result == nil else { return }
        items[index].result = text
        drain()
    }

    private func drain() {
        while let first = items.first, let result = first.result {
            items.removeFirst()
            deliver(result, first.payload)
        }
    }
}
