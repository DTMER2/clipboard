import Carbon.HIToolbox
import ClipboardCore
import Foundation
import OSLog

final class GlobalShortcutManager {
    var onTrigger: (() -> Void)?

    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyID = EventHotKeyID()
    private let logger = Logger(subsystem: "jp.coremedica.macclipboard", category: "GlobalShortcut")

    init(identifier: UInt32) {
        hotKeyID.signature = OSType(UInt32(truncatingIfNeeded: 0x4D434250)) // MCBP
        hotKeyID.id = identifier
    }

    deinit {
        unregister()
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
        }
    }

    func register(configuration: HotkeyConfiguration?) throws {
        unregister()

        guard let configuration else {
            return
        }

        try installEventHandlerIfNeeded()

        let status = RegisterEventHotKey(
            configuration.keyCode,
            configuration.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )

        guard status == noErr else {
            logger.error("Shortcut registration failed: id=\(self.hotKeyID.id) status=\(status)")
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        logger.notice("Shortcut registered: id=\(self.hotKeyID.id)")
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
    }

    private func installEventHandlerIfNeeded() throws {
        guard eventHandlerRef == nil else { return }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let callback: EventHandlerUPP = { _, event, userData in
            guard let userData, let event else {
                return OSStatus(eventNotHandledErr)
            }

            let manager = Unmanaged<GlobalShortcutManager>.fromOpaque(userData).takeUnretainedValue()
            var pressedID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &pressedID
            )

            guard status == noErr else {
                return status
            }

            if pressedID.signature == manager.hotKeyID.signature, pressedID.id == manager.hotKeyID.id {
                manager.logger.notice("Shortcut activated: id=\(pressedID.id)")
                manager.onTrigger?()
                return noErr
            }

            return OSStatus(eventNotHandledErr)
        }

        let userData = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventType,
            userData,
            &eventHandlerRef
        )
        guard status == noErr else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }
}
