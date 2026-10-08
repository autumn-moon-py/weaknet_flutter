import Foundation

/// Darwin 通知观察者：把扩展的「数据已更新」信号转成 Swift 回调。
final class AppGroupObserver {
    private let callback: () -> Void
    private var registered = false

    init(callback: @escaping () -> Void) {
        self.callback = callback
    }

    func start() {
        guard !registered else { return }
        registered = true
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        // 传自身指针作为 observer，回调时取回；顶层函数无法捕获上下文，
        // 这是 C 函数指针的硬性要求
        let observer = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterAddObserver(
            center,
            observer,
            { _, observer, _, _, _ in
                guard let observer else { return }
                let instance = Unmanaged<AppGroupObserver>
                    .fromOpaque(observer).takeUnretainedValue()
                instance.dispatch()
            },
            AppGroup.darwinNotifyName as CFString,
            nil,
            .deliverImmediately
        )
    }

    /// Darwin 回调不保证在主线程，统一派发到主线程再通知上层。
    fileprivate func dispatch() {
        DispatchQueue.main.async { [weak self] in
            self?.callback()
        }
    }

    func stop() {
        guard registered else { return }
        registered = false
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterRemoveObserver(
            center,
            Unmanaged.passUnretained(self).toOpaque(),
            CFNotificationName(AppGroup.darwinNotifyName as CFString),
            nil
        )
    }

    deinit { stop() }
}
