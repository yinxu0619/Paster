import AppKit
import SwiftData

/// 面板的视图模型，封装「粘贴 / 纯文本粘贴 / 重新复制 / 删除」等业务动作，
/// 连接监听器、粘贴服务与持久化上下文。
///
/// 列表数据本身由 SwiftUI 的 `@Query` 直接驱动；本视图模型负责需要协调多个服务的操作。
/// 第 2 轮在第 1 轮 `paste` 基础上「扩展」更多动作方法。
@MainActor
final class ClipboardViewModel: ObservableObject {
    private let monitor: ClipboardMonitor
    private let context: ModelContext
    private let pasteService = PasteService.shared

    init(monitor: ClipboardMonitor, context: ModelContext) {
        self.monitor = monitor
        self.context = context
    }

    /// 执行粘贴：按原始格式写回剪贴板，目标应用在前台后立即模拟 ⌘V。
    ///
    /// 调用方（`AppDelegate`）需先隐藏面板，以保证按键发送时焦点已回到目标应用
    /// （否则只会替换剪贴板而粘贴不进去）。
    func paste(_ item: ClipboardItem, into target: NSRunningApplication?) {
        let changeCount = pasteService.copyToPasteboard(item)
        monitor.markSelfCopy(changeCount: changeCount)
        sendKeystroke(when: target, changeCount: changeCount)
    }

    /// 纯文本粘贴：剥离格式后写回剪贴板并粘贴。
    func pasteAsPlainText(_ item: ClipboardItem, into target: NSRunningApplication?) {
        let changeCount = pasteService.copyAsPlainText(item)
        monitor.markSelfCopy(changeCount: changeCount)
        sendKeystroke(when: target, changeCount: changeCount)
    }

    /// 重新复制到系统剪贴板（不触发粘贴）。
    func copy(_ item: ClipboardItem) {
        let changeCount = pasteService.copyToPasteboard(item)
        monitor.markSelfCopy(changeCount: changeCount)
    }

    /// 删除单条记录。
    func delete(_ item: ClipboardItem) {
        context.delete(item)
        try? context.save()
    }

    /// 切换固定状态（Pin / Unpin）。
    func togglePin(_ item: ClipboardItem) {
        item.isPinned.toggle()
        item.pinnedAt = item.isPinned ? Date() : nil
        try? context.save()
    }

    /// 一键清空全部历史，保留置顶记录（第 4 轮新增；置顶本身就是用户特意标记
    /// 「要留着」的内容，一并删除等于丢弃用户特意保护的记录）。
    func clearAll() {
        do {
            try context.delete(model: ClipboardItem.self, where: #Predicate { $0.isPinned == false })
            try context.save()
            NotificationCenter.default.post(name: ClipboardMonitor.historyClearedNotification, object: nil)
        } catch {
            NSLog("[Paster] 清空历史失败: \(error.localizedDescription)")
        }
    }

    enum PasteKeyAction: Equatable {
        case cancel, wait, send(pid_t)

        static func resolve(target: pid_t?, frontmost: pid_t?, beforeDeadline: Bool) -> Self {
            guard let target, beforeDeadline else { return .cancel }
            return target == frontmost ? .send(target) : .wait
        }
    }

    /// 最多等半秒让目标回到前台。此期间若剪贴板已更新，就取消旧请求。
    private func sendKeystroke(when target: NSRunningApplication?, changeCount: Int, deadline: Date = .now + 0.5) {
        DispatchQueue.main.async { [weak self] in
            guard let self, NSPasteboard.general.changeCount == changeCount else { return }
            let action = PasteKeyAction.resolve(target: target.flatMap { $0.isTerminated ? nil : $0.processIdentifier },
                                               frontmost: NSWorkspace.shared.frontmostApplication?.processIdentifier,
                                               beforeDeadline: Date.now < deadline)
            switch action {
            case .cancel: return
            case .wait:
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) {
                    self.sendKeystroke(when: target, changeCount: changeCount, deadline: deadline)
                }
            case .send(let pid):
                self.pasteService.simulatePasteKeystroke(to: pid)
            }
        }
    }
}
