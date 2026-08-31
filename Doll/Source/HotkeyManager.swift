//
//  HotKey.swift
//  Doll
//
//  Created by xiaogd on 2023/1/10.
//

import Foundation
import KeyboardShortcuts

enum HotkeyManager {
    static func setup() {
        KeyboardShortcuts.onKeyUp(for: .toggleConfigWindow) {
            MonitorEngine.shared.showConfigWindow()
        }

        // Solo tiene efecto en modo campanita: en el modo por app no hay un menú único
        // que desplegar, así que `bellStatusBar` es nil y el atajo no hace nada.
        KeyboardShortcuts.onKeyUp(for: .openBellMenu) {
            MonitorEngine.shared.bellStatusBar?.openMenuFromHotkey()
        }
    }
}

extension KeyboardShortcuts.Name {
    static let toggleConfigWindow = Self("toggleConfigWindow", default: .init(.d, modifiers: [.command, .shift]))

    /// ⌃⌥D. El prefijo ⌃⌥ es el que ya usa el skhd de la máquina para lanzar apps, y la
    /// letra D está libre ahí. Se evitó ⌘⇧-algo a propósito: un hotkey global pisa ese
    /// atajo en TODAS las apps, y ⌘⇧N/⌘⇧D ya significan algo en Finder y navegadores.
    static let openBellMenu = Self("openBellMenu", default: .init(.d, modifiers: [.control, .option]))
}
