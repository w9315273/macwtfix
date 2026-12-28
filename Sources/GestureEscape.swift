import Carbon.HIToolbox
import CoreGraphics
import Foundation

// 仅在手势待确认时临时占用 Esc, 避免安装全局键盘监听.
final class GestureEscape {
    private static let signature: OSType = 0x4D4D4553 // 用独立标识排除其他热键.
    static let key = CGKeyCode(kVK_Escape)
    private var handler: EventHandlerRef?
    private var hotKey: EventHotKeyRef?
    private var generation: UInt32 = 0
    private var fallback: Timer?
    private let cancel: () -> Void
    private var identifier: EventHotKeyID { EventHotKeyID(signature: Self.signature, id: generation) }
    var registeredID: EventHotKeyID? { hotKey == nil ? nil : identifier }

    init(cancel: @escaping () -> Void) {
        self.cancel = cancel
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                    EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size,
                                    nil, &id) == noErr, id.signature == GestureEscape.signature else {
                return OSStatus(eventNotHandledErr)
            }
            let owner = Unmanaged<GestureEscape>.fromOpaque(context).takeUnretainedValue()
            if owner.registeredID?.id == id.id { owner.cancel() }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    func arm() {
        guard hotKey == nil, fallback == nil else { return }
        generation &+= 1
        if handler != nil, RegisterEventHotKey(UInt32(Self.key), 0, identifier, GetApplicationEventTarget(), 0, &hotKey) == noErr {
            return
        }
        // Esc 被其他应用占用时只查询该键的状态, 不读取其他键.
        let timer = Timer(timeInterval: 0.008, repeats: true) { [weak self] _ in
            self?.checkState()
        }
        fallback = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func checkState() {
        guard hotKey != nil || fallback != nil else { return }
        if CGEventSource.keyState(.combinedSessionState, key: Self.key) { cancel() }
    }

    func disarm() {
        fallback?.invalidate()
        fallback = nil
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
    }

    deinit {
        disarm()
        if let handler { RemoveEventHandler(handler) }
    }
}
