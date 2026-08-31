import AppKit
import Combine

let checkInterval: TimeInterval = 1.0

/// Interpretación del badge que una app pinta sobre su ícono del Dock.
///
/// Es lógica pura y sin dependencias de AppKit a propósito: vive en el paquete SwiftPM
/// para que el comportamiento del modo campanita se pueda verificar con `swift test`,
/// sin abrir Xcode ni la app.
public enum BadgeCount: Equatable {
    /// La app no marca nada.
    case none
    /// La app marca sin contar (el punto «•» que usa Slack para menciones de canal).
    case dot
    /// La app marca una cantidad concreta de pendientes.
    case count(Int)

    public static func parse(_ raw: String?) -> BadgeCount {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return .none
        }

        let digits = raw.filter(\.isNumber)
        guard !digits.isEmpty, let value = Int(digits) else {
            // Marca sin número: "•", "●" y cualquier glifo que la app decida usar.
            return .dot
        }

        return value > 0 ? .count(value) : .none
    }

    public var isPending: Bool {
        self != .none
    }

    /// Lo que se muestra en la columna derecha del menú de la campanita.
    public var displayText: String {
        switch self {
        case .none: return ""
        case .dot: return "•"
        case .count(let value): return String(value)
        }
    }
}

public struct MonitorService {
    public static let observerStatus = PassthroughSubject<Bool, Never>()
    private static var observedAppInfos: [String: ObservedAppInfo] = [:]
    private static var timer: Timer?
    private static var allObserversConfigured = false
    private static var appCreateObserver: AXObserver!
    private static var appDestroyObserver: AXObserver!
    private static let onElementCreateCallback = ObserverCallbackInfo {
        reloadAppElements()
    }
    private static let onElementDestroyCallback = ObserverCallbackInfo {
        observedAppInfos.keys.forEach { appName in
            if let appElement = observedAppInfos[appName]?.appElement {
                var title: AnyObject?
                AXUIElementCopyAttributeValue(appElement, kAXTitleAttribute as CFString, &title)

                // If we can't get the title from cachedTargetAppElement, then the app is terminated.
                if title as? String == nil {
                    observedAppInfos[appName]?.onBadgeUpdate(nil)
                    observedAppInfos[appName]?.updateAppElement(nil)
                }
            }
        }
    }

    /// PID del proceso Dock sobre el que están armados los observers de Accesibilidad.
    /// Se guarda porque los observers quedan atados a ese PID: si el Dock se reinicia,
    /// siguen vivos como objetos pero no vuelven a notificar nunca.
    private static var observedDockPid: pid_t?

    /// PID del Dock que se está observando, para el volcado de diagnóstico.
    public static var currentObservedDockPid: pid_t? { observedDockPid }

    static var runningDockPid: pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").last?.processIdentifier
    }

    /// Decide si hay que rearmar los observers del Dock.
    ///
    /// Lógica pura para poder verificarla con `swift test`: el caso que importa es el
    /// tercero —el Dock se reinició—, que es invisible desde dentro de la app porque los
    /// observers viejos NO se invalidan solos.
    ///
    /// Origen (2026-08-31, reproducido): al cambiar de tema claro↔oscuro, el LaunchAgent
    /// `com.rollitos.dock-theme-refresh` corre `killall Dock` para refrescar el ícono de
    /// Chrome. El Dock renace con otro PID, los `AXUIElement` cacheados quedan muertos y
    /// Doll lee vacío en las 14 apps: la campana se oculta y parece que la app se cerró.
    /// Antes esto solo se recuperaba reiniciando Doll a mano.
    public static func shouldRearmDockObservers(currentDockPid: pid_t?,
                                                observedDockPid: pid_t?,
                                                hasObservers: Bool) -> Bool {
        // Sin Dock corriendo no hay nada que armar; se reintenta en el próximo tick.
        guard let currentDockPid else { return false }
        // Arranque, o un armado anterior que falló.
        guard hasObservers, let observedDockPid else { return true }
        // El Dock se reinició: los observers apuntan a un proceso que ya no existe.
        return currentDockPid != observedDockPid
    }

    /// Suelta los observers actuales y sus run loop sources.
    ///
    /// Quitar la source es obligatorio: Doll vive semanas sin reiniciarse y cada
    /// `killall Dock` filtraría una source del run loop si solo se soltara el observer.
    private static func teardownAxObserversOnDock() {
        if let observer = appCreateObserver {
            CFRunLoopRemoveSource(RunLoop.current.getCFRunLoop(),
                                  AXObserverGetRunLoopSource(observer),
                                  CFRunLoopMode.defaultMode)
        }
        if let observer = appDestroyObserver {
            CFRunLoopRemoveSource(RunLoop.current.getCFRunLoop(),
                                  AXObserverGetRunLoopSource(observer),
                                  CFRunLoopMode.defaultMode)
        }
        appCreateObserver = nil
        appDestroyObserver = nil
        observedDockPid = nil
    }

    public static func setupObservers() {
        timer = Timer.scheduledTimer(withTimeInterval: checkInterval, repeats: true) { timer in
            let hasObservers = appCreateObserver != nil && appDestroyObserver != nil

            if shouldRearmDockObservers(currentDockPid: runningDockPid,
                                        observedDockPid: observedDockPid,
                                        hasObservers: hasObservers) {
                teardownAxObserversOnDock()
                setupAxObserversOnDock()
            }

            observedAppInfos.keys.forEach { appName in
                observedAppInfos[appName]?.onBadgeUpdate(getBadgeText(appName: appName))
            }
        }
        // Badge polling doesn't need exact 1s wakeups, let the kernel coalesce them to save battery
        timer?.tolerance = checkInterval / 2
        timer?.fire()
    }

    public static func observe(appName: String, onUpdate: @escaping (String?) -> Void) {
        observedAppInfos[appName] = ObservedAppInfo(appElement: tryGetTargetAppElement(appName: appName), onBadgeUpdate: onUpdate)
    }

    public static func unObserve(appName: String) {
        print("Un observe \(appName)")
        observedAppInfos.removeValue(forKey: appName)
    }

    public static func openMonitoredApp(appName: String) {
        if let cachedTargetAppElement = observedAppInfos[appName]?.appElement {
            AXUIElementPerformAction(cachedTargetAppElement, kAXPressAction as CFString)
        }
    }

    public static func isMonitoredAppRunning(bundleIdentifier: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty
    }

    public static func getBadgeText(appName: String) -> String? {
        guard let targetAppElement = observedAppInfos[appName]?.appElement else {
            return nil
        }

        var statusLabel: AnyObject?
        AXUIElementCopyAttributeValue(targetAppElement, "AXStatusLabel" as CFString, &statusLabel)

        return statusLabel as? String
    }

    private static func tryGetTargetAppElement(appName: String) -> AXUIElement? {
        guard let dockProcessId = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").last?.processIdentifier else {
            return nil
        }

        let dock = AXUIElementCreateApplication(dockProcessId)
        guard let dockChildren = getSubElements(root: dock) else {
            return nil
        }

        // Get badge text by lookup dock elements
        for child in dockChildren {
            var title: AnyObject?

            AXUIElementCopyAttributeValue(child, kAXTitleAttribute as CFString, &title)
            if let titleStr = title as? String,
               titleStr == appName {
                return child
            }
        }

        return nil
    }

    private static func getSubElements(root: AXUIElement) -> [AXUIElement]? {
        var childrenCount: CFIndex = 0
        var err = AXUIElementGetAttributeValueCount(root, "AXChildren" as CFString, &childrenCount)
        var result: [AXUIElement] = []

        if case .success = err {
            var subElements: CFArray?;
            err = AXUIElementCopyAttributeValues(root, "AXChildren" as CFString, 0, childrenCount, &subElements)
            if case .success = err {
                if let children = subElements as? [AXUIElement] {
                    result.append(contentsOf: children)
                    children.forEach { element in
                        if let nestedChildren = getSubElements(root: element) {
                            result.append(contentsOf: nestedChildren)
                        }
                    }
                }

                return result
            }
        }

        print("Error \(err.rawValue)")
        return nil
    }

    private static func setupAxObserversOnDock() {
        guard let dockProcessId = runningDockPid else {
            return
        }

        observedDockPid = dockProcessId

        AXObserverCreateWithInfoCallback(dockProcessId, { (observer, element, notification, userData, refCon) in
            if let refCon = refCon {
                let callbackInfo = Unmanaged<ObserverCallbackInfo>.fromOpaque(refCon).takeUnretainedValue()
                callbackInfo.callback()
            }
        }, &appCreateObserver)

        AXObserverCreateWithInfoCallback(dockProcessId, { (observer, element, notification, userData, refCon) in
            if let refCon = refCon {
                let callbackInfo = Unmanaged<ObserverCallbackInfo>.fromOpaque(refCon).takeUnretainedValue()
                callbackInfo.callback()
            }
        }, &appDestroyObserver)

        if let observer = appCreateObserver {
            let callbackPTR = UnsafeMutableRawPointer(Unmanaged.passUnretained(onElementCreateCallback).toOpaque())

            if AXObserverAddNotification(observer, AXUIElementCreateApplication(dockProcessId), kAXCreatedNotification as CFString, callbackPTR) == .success {
                print("Successfully added element created Notification!")
            } else {
                appCreateObserver = nil
            }

            CFRunLoopAddSource(RunLoop.current.getCFRunLoop(), AXObserverGetRunLoopSource(observer), CFRunLoopMode.defaultMode)
        }

        if let observer = appDestroyObserver {
            let callbackPTR = UnsafeMutableRawPointer(Unmanaged.passUnretained(onElementDestroyCallback).toOpaque())

            if AXObserverAddNotification(observer, AXUIElementCreateApplication(dockProcessId), kAXUIElementDestroyedNotification as CFString, callbackPTR) == .success {
                print("Successfully added element destroyed Notification!")
            } else {
                appDestroyObserver = nil
            }

            CFRunLoopAddSource(RunLoop.current.getCFRunLoop(), AXObserverGetRunLoopSource(observer), CFRunLoopMode.defaultMode)
        }

        observerStatus.send(appCreateObserver != nil)
        if appCreateObserver != nil && appDestroyObserver != nil {
            reloadAppElements()
        }
    }

    private static func reloadAppElements() {
        observedAppInfos.keys.forEach { appName in
            let info = observedAppInfos[appName]
            observedAppInfos[appName]?.updateAppElement(info?.appElement ?? tryGetTargetAppElement(appName: appName))
        }
    }
}

private struct ObservedAppInfo {
    var appElement: AXUIElement?
    let onBadgeUpdate: (String?) -> Void

    mutating func updateAppElement(_ element: AXUIElement?) {
        appElement = element
    }
}

private class ObserverCallbackInfo {
    var callback: () -> Void

    init(callback: @escaping () -> Void) {
        self.callback = callback
    }
}
