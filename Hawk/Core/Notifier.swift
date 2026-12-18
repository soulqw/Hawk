import Foundation
import UserNotifications

/// 用系统通知中心发本地通知。
///
/// 关键点：通知由 Hawk 应用自身发出（而不是 `osascript`），因此——
/// - 图标就是 Hawk 的应用图标，不会再显示成「脚本编辑器」；
/// - 文本直接以 UTF-8 传入，不经过 shell，中文不会乱码；
/// - 使用系统默认提示音。
///
/// 注意：申请授权必须等应用真正启动之后再调用（见 `prepare()`）。
/// 在 `App.init()` 阶段调用太早，系统不会弹授权框，授权会一直停在「未决定」，
/// 结果就是通知全部被静默丢弃。
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    /// 用户手动总开关：关闭后 Hawk 自身不再发送任何通知，与系统授权无关。
    /// 由设置面板改动时同步（见 AppViewModel.apply / saveSettings）。
    var isManuallyEnabled = true

    private var didPrepare = false

    /// 在界面出现后调用：登记代理，并在需要时申请一次通知权限。
    func prepare() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        guard !didPrepare else { return }
        didPrepare = true

        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .authorized:
                NSLog("[Hawk] 通知已授权，可直接发送")
            case .denied:
                NSLog("[Hawk] 通知被拒绝：请在 系统设置 → 通知 → Hawk 中允许")
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound]) { granted, error in
                    NSLog("[Hawk] 申请通知授权 granted=\(granted) error=\(String(describing: error))")
                    // 用户刚点了「允许」，补一条确认通知，方便立刻验证是否打通。
                    if granted { self.deliver(subtitle: "通知已开启", body: "任务完成或失败时会在这里提醒你。") }
                }
            @unknown default:
                break
            }
        }
    }

    /// 发一条本地通知；返回一句状态描述，写进 Hook 执行日志便于排查。
    func post(subtitle: String?, body: String) -> String {
        // 用户在设置里手动关闭了通知：直接跳过，与系统授权无关。
        guard isManuallyEnabled else {
            NSLog("[Hawk] 通知已在设置中关闭，跳过发送")
            return "已在设置中关闭通知"
        }

        let center = UNUserNotificationCenter.current()
        let box = StatusBox()
        let semaphore = DispatchSemaphore(value: 0)

        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .authorized, .provisional:
                self.deliver(subtitle: subtitle, body: body)
                box.text = "已发送（应用图标 · 默认提示音）"
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    if granted { self.deliver(subtitle: subtitle, body: body) }
                }
                box.text = "未授权：已弹出授权请求，允许后即可收到"
            case .denied:
                box.text = "被拒绝：请在 系统设置 → 通知 → Hawk 中允许"
            @unknown default:
                box.text = "未知的授权状态"
            }
            semaphore.signal()
        }

        _ = semaphore.wait(timeout: .now() + 3)
        NSLog("[Hawk] 通知：\(box.text)")
        return box.text
    }

    /// 查询当前系统通知授权状态，供设置面板展示。
    func currentStatus() async -> UNAuthorizationStatus {
        await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().getNotificationSettings { settings in
                continuation.resume(returning: settings.authorizationStatus)
            }
        }
    }

    /// 主动申请系统通知授权；返回是否授予，供设置面板的「申请权限」按钮调用。
    @discardableResult
    func requestAuthorization() async -> Bool {
        await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
                if let error { NSLog("[Hawk] 申请通知授权失败：\(error)") }
                continuation.resume(returning: granted)
            }
        }
    }

    private func deliver(subtitle: String?, body: String) {
        let content = UNMutableNotificationContent()
        // 标题直接用完成状态（任务完成 / 任务失败），不写应用名或「执行结果」这类多余字样。
        content.title = subtitle ?? ""
        content.body = body
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { error in
            if let error { NSLog("[Hawk] 通知投递失败：\(error)") }
        }
    }

    /// Hawk 处于前台时同样显示横幅并响提示音。
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}

/// 在通知回调里写、在等待线程里读的小盒子。
private final class StatusBox: @unchecked Sendable {
    var text = "未知"
}
