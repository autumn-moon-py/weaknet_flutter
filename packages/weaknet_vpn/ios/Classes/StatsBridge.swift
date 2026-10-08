import Flutter
import Foundation

/// 读取扩展写入 App Group 的统计快照，转发给 Flutter 的 EventChannel。
final class StatsBridge {
    private var sink: FlutterEventSink?
    private var observer: AppGroupObserver?
    private var timer: Timer?

    /// 挂上 EventChannel 的 sink 并开始推送。
    func attach(_ sink: @escaping FlutterEventSink) {
        self.sink = sink
        // Darwin 通知只作唤醒信号，数据统一从共享容器读，避免跨进程传大对象
        let observer = AppGroupObserver { [weak self] in
            self?.emit()
        }
        observer.start()
        self.observer = observer      // 必须强引用持有，否则被释放后回调静默失效

        // 兜底轮询：Darwin 通知在后台可能不可靠
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.emit()
        }
    }

    func detach() {
        timer?.invalidate()
        timer = nil
        observer?.stop()
        observer = nil
        sink = nil
    }

    private func emit() {
        guard let sink, let stats = AppGroup.readStats() else { return }
        sink(stats)
    }
}
