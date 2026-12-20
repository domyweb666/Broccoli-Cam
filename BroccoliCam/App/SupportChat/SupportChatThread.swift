import Foundation
import UIKit

/// 自己送出、還沒拿到官網回覆的那一則。client_id 建立時就定，失敗重送用同一個
struct SupportChatOutgoing: Identifiable {
    enum Status: Equatable {
        case sending
        case failed
    }

    let clientID: String
    let text: String
    /// 壓好的 JPEG；沒附圖是 nil
    let jpeg: Data?
    /// 畫面上先顯示的縮圖
    let preview: UIImage?
    let createdAt: Date
    var status: Status

    var id: String {
        clientID
    }

    var draft: SupportChatDraft {
        SupportChatDraft(clientID: clientID, text: text, jpeg: jpeg)
    }
}

/// 對話畫面的一列：日期分隔、官網上的訊息、還在送（或沒送出去）的訊息
enum SupportChatRow: Identifiable {
    case day(String)
    case message(SupportChatMessage)
    case outgoing(SupportChatOutgoing)

    var id: String {
        switch self {
        case let .day(label): "day-" + label
        case let .message(message): "msg-" + message.id
        case let .outgoing(item): "out-" + item.clientID
        }
    }
}

/// 一張工單的對話狀態：官網上的訊息＋自己還在送的。不碰網路、不碰畫面，合併、重送、分日期的規則都在這裡
struct SupportChatThread {
    private(set) var messages: [SupportChatMessage] = []
    private(set) var outgoing: [SupportChatOutgoing] = []
    /// 下一次撈訊息帶的 after：上一次「撈到」的最後一則的 created_at 原字串。
    /// 不用自己送出去拿回來的那則：送出前多米剛好回了，從它往後撈會漏掉那則回覆
    private(set) var cursor: String?

    var isEmpty: Bool {
        messages.isEmpty && outgoing.isEmpty
    }

    var isSending: Bool {
        outgoing.contains { $0.status == .sending }
    }

    /// 還有自己送出、還沒拿到官網回覆的（傳送中或沒送出去）
    var hasOutgoing: Bool {
        !outgoing.isEmpty
    }

    /// 撈到的訊息併進來：已經有的（同一個 id）不重複。
    /// 標「沒送出去」的那則如果其實官網收到了（撈到同一個 client_id），就從畫面拿掉，免得出現兩則
    mutating func merge(fetched: [SupportChatMessage]) {
        guard let last = fetched.last else {
            return
        }
        cursor = last.createdAt
        let delivered = Set(fetched.compactMap(\.clientID))
        outgoing.removeAll { $0.status == .failed && delivered.contains($0.clientID) }
        insert(fetched)
    }

    /// 按下傳送：先放進畫面，標「傳送中」
    mutating func enqueue(
        text: String,
        jpeg: Data?,
        preview: UIImage?,
        at date: Date,
        clientID: String = UUID().uuidString
    ) -> SupportChatOutgoing {
        let item = SupportChatOutgoing(
            clientID: clientID,
            text: text,
            jpeg: jpeg,
            preview: preview,
            createdAt: date,
            status: .sending
        )
        outgoing.append(item)
        return item
    }

    /// 點了「沒送出去」：同一則、同一個 client_id 改回傳送中。正在送的不重送
    mutating func retry(clientID: String) -> SupportChatOutgoing? {
        guard let index = outgoing.firstIndex(where: { $0.clientID == clientID }),
              outgoing[index].status == .failed
        else { return nil }
        outgoing[index].status = .sending
        return outgoing[index]
    }

    /// 官網收到了：換成官網回的那則
    mutating func markSent(clientID: String, as message: SupportChatMessage) {
        outgoing.removeAll { $0.clientID == clientID }
        insert([message])
    }

    mutating func markFailed(clientID: String) {
        guard let index = outgoing.firstIndex(where: { $0.clientID == clientID }) else {
            return
        }
        outgoing[index].status = .failed
    }

    /// 畫面要排的列：照時間排，換一天就先放一列日期；還在送的排在最後
    func rows(now: Date, calendar: Calendar) -> [SupportChatRow] {
        var rows: [SupportChatRow] = []
        var lastDay: String?
        for message in messages {
            if let date = message.date {
                let day = SupportChatDates.dayLabel(date, now: now, calendar: calendar)
                if day != lastDay {
                    rows.append(.day(day))
                    lastDay = day
                }
            }
            rows.append(.message(message))
        }
        for item in outgoing {
            let day = SupportChatDates.dayLabel(item.createdAt, now: now, calendar: calendar)
            if day != lastDay {
                rows.append(.day(day))
                lastDay = day
            }
            rows.append(.outgoing(item))
        }
        return rows
    }

    /// 加進新的、去掉重複的，再照時間排（同一刻或時間讀不懂的維持原本的先後）
    private mutating func insert(_ incoming: [SupportChatMessage]) {
        var known = Set(messages.map(\.id))
        for message in incoming where !known.contains(message.id) {
            messages.append(message)
            known.insert(message.id)
        }
        messages = messages.enumerated()
            .sorted { lhs, rhs in
                let left = lhs.element.date ?? .distantFuture
                let right = rhs.element.date ?? .distantFuture
                return left == right ? lhs.offset < rhs.offset : left < right
            }
            .map(\.element)
    }
}

/// 未讀數（所有工單加起來）：app 回到前景時問一次官網、清單頁每次撈到清單時加總一次，
/// 存在 UserDefaults 給設定頁那一列用。對話頁撈過訊息後那一張歸零，回到清單頁重撈時總數跟著變
enum SupportChatUnread {
    /// 對話頁開著時查到的數字不存：那張正在被讀，晚到的數字會把它算回未讀
    @MainActor static var chatIsOpen = false

    static func storageKey(appSlug: String) -> String {
        "supportChat.unread.\(appSlug)"
    }

    /// 失敗就安靜略過，留著上次的數字，下次回到前景再問
    @MainActor
    static func refresh(config: SupportChatConfig) async {
        guard let count = try? await SupportChatClient(config: config).unreadCount(), !chatIsOpen else {
            return
        }
        UserDefaults.standard.set(count, forKey: storageKey(appSlug: config.appSlug))
    }

    /// 清單頁撈到清單時，用各張的未讀加起來更新。不看 chatIsOpen：從對話頁返回時，
    /// 清單可能在對話頁的 onDisappear 之前就撈好了，而它是在對話頁讀過之後才撈的，數字是對的
    @MainActor
    static func store(_ count: Int, appSlug: String) {
        UserDefaults.standard.set(count, forKey: storageKey(appSlug: appSlug))
    }
}

/// 讀過的附圖留在記憶體，捲來捲去不用重抓；自己送出的圖直接放進來，不再下載
@MainActor
enum SupportChatImageCache {
    private static let cache = NSCache<NSString, UIImage>()

    static func image(for path: String) -> UIImage? {
        cache.object(forKey: path as NSString)
    }

    static func store(_ image: UIImage, for path: String) {
        cache.setObject(image, forKey: path as NSString)
    }
}
