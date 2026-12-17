import Carbon
import Foundation

final class GlobalHotKeyManager {
    static let shared = GlobalHotKeyManager()

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [UInt32: EventHotKeyRef] = [:]
    private var callbacks: [UInt32: () -> Void] = [:]

    private init() {}

    func registerAll(
        onAnswerNow: @escaping () -> Void,
        onToggleListening: @escaping () -> Void
    ) {
        unregisterAll()

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let handler: EventHandlerUPP = { _, event, _ in
            guard let event = event else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            if status == noErr {
                DispatchQueue.main.async {
                    GlobalHotKeyManager.shared.handleHotKey(id: hotKeyID.id)
                }
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            handler,
            1,
            &eventType,
            nil,
            &eventHandlerRef
        )

        // Cmd + Shift + A -> Answer Now (kVK_ANSI_A = 0x00)
        registerHotKey(id: 1, keyCode: UInt32(kVK_ANSI_A), modifiers: UInt32(cmdKey | shiftKey), callback: onAnswerNow)
        // Cmd + Shift + L -> Toggle Listening (kVK_ANSI_L = 0x25)
        registerHotKey(id: 2, keyCode: UInt32(kVK_ANSI_L), modifiers: UInt32(cmdKey | shiftKey), callback: onToggleListening)
    }

    private func registerHotKey(id: UInt32, keyCode: UInt32, modifiers: UInt32, callback: @escaping () -> Void) {
        let hotKeyID = EventHotKeyID(signature: OSType(0x4943504C), id: id) // 'ICPL'
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref = ref {
            hotKeyRefs[id] = ref
            callbacks[id] = callback
        }
    }

    private func handleHotKey(id: UInt32) {
        callbacks[id]?()
    }

    func unregisterAll() {
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        callbacks.removeAll()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
    }
}
