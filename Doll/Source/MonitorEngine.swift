import Foundation
import SwiftUI
import Monitor
import CoreServices

let defaultWindowSize = NSSize(width: 900, height: 600)
let SETTING_MONITORED_APP_IDS = "SETTING_MONITORED_APP_IDS"

class MonitorEngine {

    static var shared = MonitorEngine()

    var configWindow = NSWindow(contentRect: NSRect(origin: .zero, size: defaultWindowSize), styleMask: [.closable, .titled], backing: .buffered, defer: false)
    var statusBars: [StatusBarController] = []
    var bellStatusBar: BellStatusBarController?
    @Published var monitoredApps: [MonitoredApp] = []

    private init() {
    }

    func setup() {
        MonitorService.setupObservers()

        guard let stored = UserDefaults.standard.value(forKey: SETTING_MONITORED_APP_IDS) as? String else {
            return showConfigWindow()
        }

        monitoredApps = stored
                .split(separator: ",")
                .map(String.init)
                .map { MonitoredApp($0, appName: MonitorEngine.resolveAppName(for: $0)) }

        if monitoredApps.isEmpty {
            return showConfigWindow()
        }

        rebuildStatusItems()
    }

    /// Nombre con el que hay que buscar la app dentro del Dock.
    ///
    /// El Dock rotula cada ítem con el nombre LOCALIZADO, así que `CFBundleName` no sirve:
    /// para `com.apple.MobileSMS` devuelve "Messages" cuando el Dock dice "Mensajes", y la app
    /// dejaba de encontrarse en silencio al reiniciar Doll. `kMDItemDisplayName` es la misma
    /// fuente que ya usa `AppListService` para poblar la ventana de configuración, así que
    /// agregar una app y restaurarla al arrancar dan por fin el mismo nombre.
    static func resolveAppName(for bundleId: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else {
            return bundleId
        }

        if let item = MDItemCreateWithURL(nil, url as CFURL),
           let displayName = MDItemCopyAttribute(item, kMDItemDisplayName) as? String {
            return displayName.replacingOccurrences(of: ".app", with: "")
        }

        if let bundle = Bundle(path: url.path),
           let bundleName = bundle.object(forInfoDictionaryKey: kCFBundleNameKey as String) as? String {
            return bundleName
        }

        return bundleId
    }

    /// Rehace los íconos de la barra según el modo activo. Se puede llamar en caliente.
    func rebuildStatusItems() {
        bellStatusBar?.teardown()
        bellStatusBar = nil
        statusBars.forEach { $0.teardown() }
        statusBars = []

        if AppSettings.bellMode {
            bellStatusBar = BellStatusBarController(apps: monitoredApps)
            return
        }

        monitoredApps.forEach { app in
            let statusBar = createNewStatusBar()
            statusBar.monitorApp(app: app)
            statusBars.append(statusBar)
        }
    }

    func monitor(newApp: MonitoredApp, at: Int?, statusBar: StatusBarController? = nil) {
        if AppSettings.bellMode {
            if let oldAppIndex = at {
                monitoredApps[oldAppIndex] = newApp
            } else if !monitoredApps.contains(newApp) {
                monitoredApps.append(newApp)
            }

            saveSelectedApps()
            rebuildStatusItems()
            return
        }

        if let statusBar = statusBar,
            let oldAppIndex = at {
            statusBar.monitorApp(app: newApp)
            monitoredApps[oldAppIndex] = newApp
        } else {
            if (statusBars.contains {
                $0.monitoredApp == newApp
            }) {
                return
            }

            let firstTimeSetup = statusBars.count == 1 && statusBars[0].monitoredApp == nil
            let newStatusBar = firstTimeSetup ? statusBars[0] : createNewStatusBar()
            newStatusBar.monitorApp(app: newApp)
            statusBars.append(newStatusBar)
            monitoredApps.append(newApp)
        }

        saveSelectedApps()
    }

    func unMonitor(app: MonitoredApp) {
        if AppSettings.bellMode {
            monitoredApps = monitoredApps.filter { $0 != app }
            saveSelectedApps()
            rebuildStatusItems()

            if monitoredApps.isEmpty {
                showConfigWindow()
            }
            return
        }

        statusBars = statusBars.filter {
            $0.monitoredApp != app
        }
        monitoredApps = monitoredApps.filter { $0 != app }
        saveSelectedApps()

        if statusBars.count == 0 {
            showConfigWindow()
        }
    }

    func showConfigWindow() {
        configWindow.isReleasedWhenClosed = false
        configWindow.title = NSLocalizedString("Doll - badge watcher", comment: "")
        configWindow.isOpaque = true
        configWindow.contentViewController = NSHostingController(rootView: ConfigView())
        configWindow.setContentSize(defaultWindowSize)
        configWindow.center()
        NSApp.activate(ignoringOtherApps: true)
        configWindow.makeKeyAndOrderFront(nil)
        configWindow.orderFrontRegardless()
    }

    private func saveSelectedApps() {
        let data = monitoredApps.map {
                    $0.bundleId
                }
                .joined(separator: ",")
        UserDefaults.standard.set(data, forKey: SETTING_MONITORED_APP_IDS)
        UserDefaults.standard.synchronize()
    }

    private func createNewStatusBar() -> StatusBarController {
        let newStatusBar = StatusBarController()

        return newStatusBar
    }
}

class MonitoredApp: Equatable, Identifiable {
    var id: String { UUID().uuidString }
    let bundleId: String
    let appName: String

    init(_ bundleId: String, appName: String) {
        self.bundleId = bundleId
        self.appName = appName
    }

    static func ==(lhs: MonitoredApp, rhs: MonitoredApp) -> Bool {
        lhs.bundleId == rhs.bundleId
    }
}
