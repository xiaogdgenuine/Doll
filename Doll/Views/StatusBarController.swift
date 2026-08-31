import AppKit
import ApplicationServices
import Monitor
import SwiftUI

let defaultIconSize: CGFloat = 20
let defaultIcon = #imageLiteral(resourceName: "DefaultStatusBarIcon")

class StatusBarController {
    private var statusBar: NSStatusBar!
    private var isDark = false
    private var latestBadgeText = ""
    private var latestMessageCount = 0

    private var giantBadgeController = GiantBadgeViewController()
    private var giantBadgePanel = NSPanel(contentRect: NSRect(origin: .zero, size: defaultWindowSize),
                              styleMask: [.nonactivatingPanel],
                              backing: .buffered, defer: false)
    private var lastTimeShowingGiantBadge = Date()

    public var statusItem: NSStatusItem!
    public var monitoredApp: MonitoredApp? {
        didSet {
            refreshIcon()
        }
    }
    private var monitoredAppIcon: NSImage?

    init() {
        setupStatusBar()
    }

    func setupStatusBar(icon: NSImage? = nil) {
        statusBar = .system
        statusItem = statusBar.statusItem(withLength: defaultIconSize)
        if let statusBarButton = statusItem.button {
            statusBarButton.sendAction(on: [.leftMouseUp, .rightMouseUp])
            statusBarButton.image = icon ?? defaultIcon
            statusBarButton.image?.size = NSSize(width: defaultIconSize, height: defaultIconSize)
            statusBarButton.image?.isTemplate = false
            statusBarButton.imagePosition = .imageLeft
            statusBarButton.action = #selector(onIconClicked(sender:))
            statusBarButton.target = self
            statusBarButton.toolTip = NSLocalizedString("Hold option key ⌥ and click to config", comment: "")
        }

        giantBadgePanel.isOpaque = false
        giantBadgePanel.hasShadow = false
        giantBadgePanel.backgroundColor = NSColor.clear
    }

    func refreshIcon() {
        monitoredAppIcon = Storage.appIcon(for: monitoredApp?.bundleId ?? "")

        if(AppSettings.isIconMask(for: monitoredApp?.appName ?? "") && isDark) {
            monitoredAppIcon = monitoredAppIcon?.invert()
        }

        updateBadgeText(latestBadgeText, force: true)
    }

    @objc func onIconClicked(sender: AnyObject) {
        hideGiantBadge()

        let noAppSelected = statusItem.button?.image == defaultIcon
        let isOptionKeyHolding = NSEvent.modifierFlags.contains(.option)
        let isRightClick = NSApp.currentEvent?.isRightClick == true

        if noAppSelected || isOptionKeyHolding || isRightClick {
            MonitorEngine.shared.showConfigWindow()
        } else if let monitoredAppName = monitoredApp?.appName,
                  let monitoredAppBundleId = monitoredApp?.bundleId {
            let appRunning = MonitorService.isMonitoredAppRunning(bundleIdentifier: monitoredAppBundleId)
            if !appRunning {
                guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: monitoredAppBundleId) else {
                    return
                }

                NSWorkspace.shared.open(appURL)
            } else {
                if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == monitoredAppBundleId {
                    // Hide the app
                    NSWorkspace.shared.frontmostApplication?.hide()
                } else {
                    // Send the app window to front most
                    MonitorService.openMonitoredApp(appName: monitoredAppName)
                }
            }
        }
    }

    func monitorApp(app: MonitoredApp) {
        monitoredApp = app

        guard let appFullPath = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleId)?.absoluteURL.path else {
            return
        }

        guard let targetBundle = Bundle(path: appFullPath) else {
            return
        }

        let appName = app.appName
        statusItem.autosaveName = "Doll_\(app.bundleId)"
        updateBadgeText(nil, force: true)

        guard let monitoredAppIcon = monitoredAppIcon else {
            return
        }
        updateBadgeIcon(icon: monitoredAppIcon, size: CGSize(width: defaultIconSize, height: defaultIconSize))

        MonitorService.observe(appName: appName) { [weak self] badge in
            // A badge with no number in it (e.g. the "•" dot) carries no count — treat it as no notification
            let badge = badge?.contains(where: \.isNumber) == true ? badge : nil
            let appRunning = MonitorService.isMonitoredAppRunning(bundleIdentifier: targetBundle.bundleIdentifier ?? "")
            let appIsNotRunningAndIconShouldBeHidden = AppSettings.hideWhenAppNotRunning && !appRunning
            let badgeIsEmptyAndIconShouldBeHidden = AppSettings.hideWhenNothingComing && (badge.isNil || badge?.isEmpty == true)

            if appIsNotRunningAndIconShouldBeHidden || badgeIsEmptyAndIconShouldBeHidden {
                self?.hideStatusBar()
            } else {
                let currentIsDark = self?.statusItem.button?.effectiveAppearance.name.rawValue.lowercased().contains("dark") ?? false
                if(self?.isDark != currentIsDark) {
                    self?.isDark = currentIsDark
                    self?.refreshIcon()
                }

                self?.updateBadgeText(badge)
            }

            // The fullscreen check inside costs AX IPC round-trips into the frontmost app,
            // so only reposition when the giant badge is actually on screen
            if self?.giantBadgePanel.isVisible == true {
                self?.repositionGiantBadge()
            }
        }
    }

    func showPopover(popover: NSPopover? = nil) {
        if let statusBarButton = statusItem.button {
            popover?.show(relativeTo: statusBarButton.bounds, of: statusBarButton, preferredEdge: .maxY)
            if let contentWindow = popover?.contentViewController?.view.window {
                // A little hack to prevent popover shitup with menubar
                // https://stackoverflow.com/a/35047661
                contentWindow.parent?.removeChildWindow(contentWindow)
            }
        }
    }

    func hidePopover(popover: NSPopover? = nil) {
        popover?.performClose(nil)
    }

    func hideStatusBar() {
        statusItem.isVisible = false
    }

    func updateBadgeText(_ text: String?, force: Bool = false) {
        statusItem.isVisible = true

        // New notification comes in
        let newText = text ?? ""

        guard force || newText != latestBadgeText else {
            return
        }

        guard !AppSettings.showOnlyAppIcon else {
            latestBadgeText = newText
            refreshAppIcon()
            return
        }

        if newText.isEmpty {
            hideGiantBadge()
        }

        guard let monitoredAppIcon = monitoredAppIcon else {
            return
        }

        if AppSettings.showAsRedBadge {
            let defaultIcon = monitoredAppIcon.addBadgeToImage(drawText: newText)
            let adjustedIcon = (newText.isEmpty && AppSettings.grayoutIconWhenNothingComing) ? (defaultIcon.grayOut() ?? defaultIcon) : defaultIcon
            updateBadgeIcon(icon: adjustedIcon)
            statusItem.length = defaultIconSize
            statusItem.button?.title = ""
        } else {
            let defaultIcon = monitoredAppIcon
            let adjustedIcon = (newText.isEmpty && AppSettings.grayoutIconWhenNothingComing) ? (defaultIcon.grayOut() ?? defaultIcon) : defaultIcon
            updateBadgeIcon(icon: adjustedIcon, size: CGSize(width: defaultIconSize, height: defaultIconSize))

            // El título va primero: el ancho se mide sobre el texto ya asignado
            statusItem.button?.title = newText

            let textWidth = newText
                .width(withConstrainedHeight: defaultIconSize, font: .systemFont(ofSize: 14))

            // NSStatusBarButton mete su propio espaciado entre imagen y título (4-6pt).
            // Desde macOS 15.2 lo aplica de forma estricta y sin esto los contadores
            // de dos dígitos salen truncados (Tahoe 26.x incluido).
            let interElementSpacing: CGFloat = 4
            statusItem.length = defaultIconSize + interElementSpacing + textWidth

            statusItem.button?.needsLayout = true
            statusItem.button?.layoutSubtreeIfNeeded()
        }

        let newMessageCount = Int(newText) ?? 0
        if latestBadgeText != newText {
            if AppSettings.showAlertInFullScreenMode {
                tryShowTheNewNotificationPopover(newText: newText)
            }

            let frontmostAppIsMonitoredApp = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == monitoredApp?.bundleId
            if !frontmostAppIsMonitoredApp, AppSettings.isGiantBadgeEnabled(for: monitoredApp?.appName ?? "") {
                // Don't show giant badge when message count is decreasing
                if newMessageCount >= latestMessageCount {
                    tryShowGiantBadge(text)
                } else {
                    hideGiantBadge()
                }
            } else {
                hideGiantBadge()
            }
        }

        latestBadgeText = newText
        latestMessageCount = newMessageCount
    }

    func refreshDisplayMode() {
        if AppSettings.showOnlyAppIcon {
            refreshAppIcon()
        } else {
            updateBadgeText(latestBadgeText, force: true)
        }
    }

    func refreshAppIcon() {
        guard let monitoredAppIcon else { return }
        let adjustedIcon = (latestBadgeText.isEmpty && AppSettings.grayoutIconWhenNothingComing) ? (monitoredAppIcon.grayOut() ?? monitoredAppIcon) : monitoredAppIcon
        statusItem.length = defaultIconSize
        statusItem.button?.title = ""
        updateBadgeIcon(icon: adjustedIcon, size: CGSize(width: defaultIconSize, height: defaultIconSize))
    }

    func updateBadgeIcon(icon: NSImage?, size: CGSize? = nil) {
        statusItem.button?.image = icon
        if let iconSize = size ?? icon?.size {
            statusItem.button?.image?.size = iconSize
        }
    }

    func tryShowGiantBadge(_ text: String?) {
        let now = Date()
        if !giantBadgePanel.isVisible || now.timeIntervalSince(lastTimeShowingGiantBadge) >= 3 {
            lastTimeShowingGiantBadge = now
            let currentActiveWindowIsFullScreen = Utils.currentActiveWindowIsFullScreen

            if giantBadgePanel.contentViewController != nil {
                giantBadgeController.animationFlag.toggle()
            } else {
                let giantBadgeView = GiantBadgeView(controller: giantBadgeController) { [weak self] in
                    guard let self = self else { return }
                    self.onIconClicked(sender: self)
                }
                giantBadgePanel.contentViewController = NSHostingController(rootView: giantBadgeView)
                giantBadgePanel.setContentSize(giantBadgeSize)
            }

            repositionGiantBadge()
            giantBadgePanel.level = .popUpMenu
            giantBadgePanel.setIsVisible(true)
            giantBadgePanel.orderFrontRegardless()
        }
    }

    func repositionGiantBadge() {
        guard let activeScreen = NSScreen.screenWithMouse,
           let iconFrame = statusItem.button?.window?.frame else {
            return
        }

        var menubarOffset: CGFloat = 0
        if Utils.currentActiveWindowIsFullScreen {
            // In mac with notch, the menubar didn't affect window's size
            menubarOffset = activeScreen.hasTopNotchDesign ? 0 : Utils.menubarHeight
        }

        giantBadgePanel.setFrameOrigin(NSPoint(x: iconFrame.midX - giantBadgeSize.width / 2, y: activeScreen.visibleFrame.maxY - giantBadgeSize.height + menubarOffset + giantBadgeYOffset))
    }

    func hideGiantBadge() {
        giantBadgePanel.setIsVisible(false)
    }

    func tryShowTheNewNotificationPopover(newText: String) {
        if Utils.currentActiveWindowIsFullScreen {

            let notificationPopover = createNotificationPopover(newText: newText)
            showPopover(popover: notificationPopover)
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                self?.hidePopover(popover: notificationPopover)
            }
        }
    }

    /// Retira el ícono de la barra sin tocar la lista de apps guardada.
    /// A diferencia de `destroy()`, esto NO deja de monitorear la app: lo usa el cambio
    /// entre modo campanita y modo un-ícono-por-app.
    func teardown() {
        if let monitoredApp = monitoredApp {
            MonitorService.unObserve(appName: monitoredApp.appName)
        }
        hideGiantBadge()
        statusBar.removeStatusItem(statusItem)
    }

    func destroy() {
        if let monitoredApp = monitoredApp {
            MonitorService.unObserve(appName: monitoredApp.appName)
            MonitorEngine.shared.unMonitor(app: monitoredApp)
            statusBar.removeStatusItem(statusItem)
            AppSettings.toggleGiantBadge(for: monitoredApp.appName, value: false)
        }
    }

    private func createNotificationPopover(newText: String) -> NSPopover {
        let notificationPopover = NSPopover()
        let textWidth = newText
                .width(withConstrainedHeight: defaultIconSize, font: .systemFont(ofSize: 14))
        let horizonPadding: CGFloat = 32
        let verticalPadding: CGFloat = 16
        notificationPopover.contentSize = NSSize(width: defaultIconSize + textWidth + horizonPadding, height: defaultIconSize + verticalPadding)
        notificationPopover.behavior = .transient
        notificationPopover.setValue(true, forKeyPath: "shouldHideAnchor")

        let targetApp = monitoredApp
        let view = NotificationView(icon: monitoredAppIcon ?? defaultIcon, badgeText: newText) {
            if let monitoredAppName = targetApp?.appName {
                MonitorService.openMonitoredApp(appName: monitoredAppName)
            }
        }
        notificationPopover.contentViewController = NSHostingController(rootView: view)

        return notificationPopover
    }
}


// MARK: - Modo campanita

/// Un único ícono en la barra de menús para TODAS las apps monitoreadas.
///
/// - Sin pendientes en ninguna app, el ícono se oculta y la barra queda limpia.
/// - Con pendientes, aparece una campana con punto rojo, sin número.
/// - Al hacer clic, un menú lista solo las apps con pendientes, con su contador.
///
/// No habla con la capa de accesibilidad: se apoya entero en `MonitorService`.
final class BellStatusBarController: NSObject, NSMenuDelegate {

    private let statusBar: NSStatusBar = .system
    private var statusItem: NSStatusItem!
    private let apps: [MonitoredApp]
    private var counts: [String: BadgeCount] = [:]
    /// Texto crudo que devolvió el Dock por app. Solo para el diagnóstico.
    private var rawBadges: [String: String] = [:]

    /// Ancho de la columna de nombres del menú; el contador se alinea a la derecha de ahí.
    private static let menuNameColumnWidth: CGFloat = 180

    /// El atajo reveló el ícono para poder abrir el menú y hay que volver a esconderlo al cerrarlo.
    private var revealedForHotkey = false

    init(apps: [MonitoredApp]) {
        self.apps = apps
        super.init()

        statusItem = statusBar.statusItem(withLength: defaultIconSize)
        statusItem.button?.imagePosition = .imageOnly
        statusItem.button?.title = ""
        statusItem.button?.image = BellStatusBarController.makeBellIcon()
        statusItem.button?.image?.size = NSSize(width: defaultIconSize, height: defaultIconSize)
        statusItem.button?.toolTip = "Doll"

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        apps.forEach { app in
            counts[app.appName] = .none
            MonitorService.observe(appName: app.appName) { [weak self] badge in
                guard let self = self else { return }
                let parsed = BadgeCount.parse(badge)
                self.rawBadges[app.appName] = badge ?? ""
                guard self.counts[app.appName] != parsed else { return }
                self.counts[app.appName] = parsed
                self.render()
            }
        }

        // El ícono lleva un color fijo (el punto rojo), así que hay que redibujarlo
        // cuando el sistema cambia entre claro y oscuro.
        DistributedNotificationCenter.default.addObserver(
            self,
            selector: #selector(onSystemThemeChanged),
            name: NSNotification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil)

        render()
    }

    deinit {
        DistributedNotificationCenter.default.removeObserver(self)
    }

    func teardown() {
        DistributedNotificationCenter.default.removeObserver(self)
        apps.forEach { MonitorService.unObserve(appName: $0.appName) }
        statusBar.removeStatusItem(statusItem)
    }

    // MARK: Estado

    /// Apps con algo pendiente, las de mayor cuenta primero. El punto «•» va al final
    /// del grupo con pendientes porque no se puede comparar con un número.
    private var pendingApps: [(app: MonitoredApp, badge: BadgeCount)] {
        apps.compactMap { app -> (MonitoredApp, BadgeCount)? in
            guard let badge = counts[app.appName], badge.isPending else { return nil }
            return (app, badge)
        }
        .sorted { lhs, rhs in
            let lhsValue = lhs.1.sortWeight
            let rhsValue = rhs.1.sortWeight
            if lhsValue != rhsValue { return lhsValue > rhsValue }
            return lhs.0.appName.localizedCompare(rhs.0.appName) == .orderedAscending
        }
        .map { (app: $0.0, badge: $0.1) }
    }

    @objc private func onSystemThemeChanged() {
        DispatchQueue.main.async { [weak self] in
            self?.render()
        }
    }

    private func render() {
        let hasPending = !pendingApps.isEmpty

        statusItem.length = defaultIconSize
        statusItem.button?.image = BellStatusBarController.makeBellIcon()
        statusItem.button?.image?.size = NSSize(width: defaultIconSize, height: defaultIconSize)
        // `revealedForHotkey` manda mientras el menú está abierto: si un badge cambia en ese
        // momento, esconder el ítem bajo el menú desplegado lo cerraría de golpe.
        statusItem.isVisible = hasPending || revealedForHotkey

        dumpDiagnostics()
    }

    /// Vuelca a disco lo que la campanita está viendo. Existe porque el estado real solo se
    /// puede inspeccionar desde la máquina: una sesión SSH no tiene acceso de accesibilidad
    /// ni de grabación de pantalla, así que sin esto el diagnóstico es adivinanza.
    private func dumpDiagnostics() {
        var lines: [String] = []
        lines.append("fecha: \(ISO8601DateFormatter().string(from: Date()))")
        lines.append("accesibilidad: \(AXIsProcessTrusted())")
        // Si el Dock se reinicia (p. ej. `killall Dock` al cambiar de tema), los observers
        // quedan atados al PID muerto. Dejarlo a la vista hace que ese fallo se note.
        lines.append("dock pid observado: \(MonitorService.currentObservedDockPid.map(String.init) ?? "-")")
        lines.append("modo campanita: \(AppSettings.bellMode)")
        lines.append("visible: \(statusItem.isVisible)  length: \(statusItem.length)")
        lines.append("apps: \(apps.count)  con pendientes: \(pendingApps.count)")
        lines.append("")

        apps.forEach { app in
            let raw = rawBadges[app.appName].map { $0.isEmpty ? "(vacio)" : $0 } ?? "(sin callback)"
            let parsed = counts[app.appName] ?? .none
            lines.append("  \(app.bundleId)\n    nombre buscado: \(app.appName)\n    dock: \(raw)  ->  \(parsed)")
        }

        let text = lines.joined(separator: "\n") + "\n"
        try? FileManager.default.createDirectory(at: Storage.applicationDirectory,
                                                 withIntermediateDirectories: true)
        try? text.write(to: BellStatusBarController.diagnosticsURL, atomically: true, encoding: .utf8)
    }

    static var diagnosticsURL: URL {
        Storage.applicationDirectory.appendingPathComponent("bell-state.txt")
    }

    /// Color de aviso del theme Meseta. El rojo del sistema no pega con la paleta:
    /// Meseta usa una terracota apagada de día y un coral claro de noche (los mismos
    /// `Error` / `ErrorMsg` de meseta-dia.lua y meseta-noche.lua).
    private static var accentColor: NSColor {
        let isDark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua

        return isDark
                ? NSColor(srgbRed: 0xef / 255.0, green: 0x66 / 255.0, blue: 0x61 / 255.0, alpha: 1)
                : NSColor(srgbRed: 0x95 / 255.0, green: 0x4b / 255.0, blue: 0x47 / 255.0, alpha: 1)
    }

    private static func makeBellIcon() -> NSImage {
        if #available(macOS 12.0, *) {
            // El orden importa y no es el intuitivo: la capa 0 de `bell.badge.fill` es el
            // PUNTO y la capa 1 es la campana. Verificado renderizando ambos órdenes.
            let configuration = NSImage.SymbolConfiguration(paletteColors: [accentColor, .labelColor])
            if let bell = NSImage(systemSymbolName: "bell.badge.fill", accessibilityDescription: "Doll")?
                .withSymbolConfiguration(configuration) {
                return bell
            }
        }

        // macOS 11 no tiene configuración por paleta: campana monocroma que el sistema tiñe sola.
        if let bell = NSImage(systemSymbolName: "bell.fill", accessibilityDescription: "Doll") {
            bell.isTemplate = true
            return bell
        }

        return defaultIcon
    }

    // MARK: Menú

    /// Despliega el menú desde el atajo global.
    ///
    /// Sin pendientes `render()` deja el ícono oculto, y sobre un `NSStatusItem` invisible
    /// `performClick` no hace nada: el atajo parecería roto. Por eso se revela mientras dura
    /// el menú — que aunque esté sin apps sigue dando acceso a «Configurar…» y «Salir».
    func openMenuFromHotkey() {
        guard let button = statusItem.button else { return }

        if !statusItem.isVisible {
            statusItem.isVisible = true
            revealedForHotkey = true
        }

        button.performClick(nil)
    }

    func menuDidClose(_ menu: NSMenu) {
        guard revealedForHotkey else { return }
        revealedForHotkey = false
        // Se recalcula en vez de esconder a ciegas: pudo llegar un badge con el menú abierto,
        // y en ese caso el ícono tiene que quedarse.
        statusItem.isVisible = !pendingApps.isEmpty
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        pendingApps.forEach { entry in
            let item = NSMenuItem(title: entry.app.appName,
                                  action: #selector(onAppSelected(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.representedObject = entry.app
            item.attributedTitle = BellStatusBarController.menuTitle(name: entry.app.appName,
                                                                    badge: entry.badge.displayText)

            let icon = Storage.appIcon(for: entry.app.bundleId)
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon

            menu.addItem(item)
        }

        menu.addItem(.separator())

        let config = NSMenuItem(title: "Configurar…", action: #selector(onConfig), keyEquivalent: "")
        config.target = self
        menu.addItem(config)

        let quit = NSMenuItem(title: "Salir", action: #selector(onQuit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    private static func menuTitle(name: String, badge: String) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.tabStops = [NSTextTab(textAlignment: .right, location: menuNameColumnWidth)]

        return NSAttributedString(
            string: "\(name)\t\(badge)",
            attributes: [
                .paragraphStyle: paragraph,
                .font: NSFont.menuFont(ofSize: 0)
            ])
    }

    @objc private func onAppSelected(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? MonitoredApp else { return }

        if MonitorService.isMonitoredAppRunning(bundleIdentifier: app.bundleId) {
            MonitorService.openMonitoredApp(appName: app.appName)
        } else if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleId) {
            NSWorkspace.shared.open(appURL)
        }
    }

    @objc private func onConfig() {
        MonitorEngine.shared.showConfigWindow()
    }

    @objc private func onQuit() {
        NSApp.terminate(nil)
    }
}

private extension BadgeCount {
    /// Peso para ordenar el menú: los números mandan, el punto va después de todos ellos.
    var sortWeight: Int {
        switch self {
        case .none: return -1
        case .dot: return 0
        case .count(let value): return value
        }
    }
}

extension String {
    func width(withConstrainedHeight height: CGFloat, font: NSFont) -> CGFloat {
        let constraintRect = CGSize(width: .greatestFiniteMagnitude, height: height)
        let boundingBox = self.boundingRect(with: constraintRect, options: .usesLineFragmentOrigin, attributes: [NSAttributedString.Key.font: font], context: nil)

        return ceil(boundingBox.width)
    }
}

extension NSScreen {
    static var screenWithMouse: NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        let screens = NSScreen.screens
        let screenWithMouse = (screens.first {
            NSMouseInRect(mouseLocation, $0.frame, false)
        })

        return screenWithMouse
    }
    var hasTopNotchDesign: Bool {
        guard #available(macOS 12, *) else { return false }
        return safeAreaInsets.top != 0
    }
}
