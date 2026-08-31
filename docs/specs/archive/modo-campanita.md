# Modo campanita — un solo ícono en la barra de menús

## Contexto

`Pit-CL/Doll` es un fork de [`xiaogdgenuine/Doll`](https://github.com/xiaogdgenuine/Doll), una app
de macOS que lee el badge de no leídos que cada aplicación pinta en el Dock (atributo de
accesibilidad `AXStatusLabel` sobre el proceso Dock) y lo replica en la barra de menús. Existe
porque el usuario tiene el Dock oculto y por eso no ve los contadores.

Hoy Doll crea **un `NSStatusItem` por app monitoreada**. Con 4 apps la barra queda con 4 íconos
permanentes, que es justo lo que el usuario quiere evitar. Este spec reemplaza ese
comportamiento por una **campanita única**.

Estado de partida: branch `fix/tahoe`, release `v0.0.9.4` instalada en el Mac del usuario.
El Mac **no tiene Xcode** (solo Command Line Tools), así que la compilación ocurre en GitHub
Actions (`.github/workflows/build.yml`, runner `macos-latest`) y el `.app` se baja como artifact.

## Objetivo

Cuando esté listo, el usuario ve en su barra de menús:

- **Sin no leídos en ninguna app monitoreada:** nada. Ningún ícono de Doll.
- **Con no leídos en al menos una app:** un único ícono de campana con un punto rojo. Sin número.
- **Al hacer clic en la campana:** un menú que lista solo las apps con pendientes, cada una con su
  ícono, su nombre y su contador. Al elegir una, esa app pasa al frente.
- El menú incluye siempre `Configurar…` y `Salir`.

El modo actual (un ícono por app) sobrevive detrás de un interruptor en la configuración, apagado
por defecto.

## Archivos e interfaces

### Nuevo: modo campanita

- **`Doll/Views/StatusBarController.swift`** — al final del archivo, `final class BellStatusBarController: NSObject, NSMenuDelegate`.
  No se crea un archivo `.swift` nuevo **a propósito**: agregar un archivo obliga a editar a mano
  `Doll.xcodeproj/project.pbxproj` (referencia + grupo + fase de compilación), que es la parte más
  frágil de todo el cambio. Todo el código nuevo vive dentro de archivos ya declarados en el target.

  Contrato:
  - `init(apps: [MonitoredApp])` — crea **un** `NSStatusItem` de `variableLength` y se suscribe a
    `MonitorService.observe(appName:onUpdate:)` para cada app.
  - Mantiene el estado `appName -> BadgeCount` y lo re-renderiza en cada cambio.
  - `statusItem.isVisible` es `false` mientras no haya ninguna app con pendientes.
  - `statusItem.menu` es un `NSMenu` persistente con `delegate = self`; el contenido se reconstruye
    en `menuNeedsUpdate(_:)`, nunca se cachea.
  - `destroy()` — `unObserve` de todas las apps y remueve el status item. Lo usa el cambio de modo
    en caliente.

- **`MonitorCore/Sources/Monitor/MonitorService.swift`** — `public enum BadgeCount`, con
  `public static func parse(_ raw: String?) -> BadgeCount`. Es **lógica pura y sin dependencias de
  AppKit**, y vive aquí porque `MonitorCore` es un paquete SwiftPM: es lo único de este cambio que
  se puede verificar con `swift test` sin abrir Xcode.

  Casos: `nil`/vacío → sin pendientes · texto con dígitos (`"3"`, `"12"`, `"99+"`) → número ·
  texto sin dígitos (`"•"`, `"●"`) → pendiente sin número. Debe exponer `isPending` y un
  `displayText` (`"12"` o `"•"`).

### Modificado: cableado y persistencia

- **`Doll/Source/AppSettings.swift`** — nueva propiedad `bellMode` sobre la clave
  `SETTINGS_Bell_Mode`, **default `true`**.

- **`Doll/Source/MonitorEngine.swift`**
  - `var bellStatusBar: BellStatusBarController?`.
  - `setup()` — si `AppSettings.bellMode`, crea el `BellStatusBarController` con la lista completa
    y **no** crea ningún `StatusBarController`. Si no, el camino actual queda intacto.
  - `monitor(newApp:at:statusBar:)` y `unMonitor(app:)` — en modo campanita actualizan
    `monitoredApps`, llaman a `saveSelectedApps()` y reconstruyen la campana. Hoy manipulan
    `statusBars`, que en modo campanita está vacío.
  - **Corrección de nombre de app (obligatoria, ver más abajo):** el nombre con el que se observa
    una app debe salir de `kMDItemDisplayName`, no de `CFBundleName`.

- **`Doll/Views/ConfigView.swift`** — un `Toggle("Modo campanita (un solo ícono)", isOn:)` arriba
  del grupo de interruptores existente. Al cambiar, destruye los controladores del modo saliente y
  crea los del entrante, sin reiniciar la app. Los interruptores que solo aplican al modo por app
  (`Hide icon if monitored app isn't running`, `Hide icons when there are no new notifications`,
  `Grayout icons…`, `Show as red badge`, `Show only app icon`) quedan deshabilitados en modo
  campanita.

### Reutilizar, no reescribir

- `MonitorService.observe / unObserve / getBadgeText / openMonitoredApp / isMonitoredAppRunning`
  ya resuelven todo el acceso al Dock. La campanita **no toca la capa de accesibilidad**.
- `Storage.appIcon(for: bundleId)` da el ícono de cada app (respeta los íconos personalizados que
  el usuario haya puesto). Se usa para los ítems del menú, a 16×16.
- `MonitorEngine.shared.showConfigWindow()` es la acción del ítem `Configurar…`.
- El atajo `⌘⇧D` (`KeyboardShortcuts.toggleConfigWindow`) ya existe y ya está configurado en el
  Mac del usuario.

## El bug de nombres que hay que arreglar sí o sí

`MonitorService` busca la app dentro del Dock comparando contra el **`kAXTitleAttribute` del ítem
del Dock**, que es el nombre **localizado**. Hay dos fuentes de nombre en el código y no coinciden:

| Camino | Fuente del nombre | Resultado para `com.apple.MobileSMS` |
|---|---|---|
| Agregar una app desde la ventana de config (`AppListService`) | `kMDItemDisplayName` | `Mensajes` ✅ |
| Restaurar las apps guardadas al arrancar (`MonitorEngine.setup()`) | `CFBundleName` del bundle | `Messages` ❌ |

Verificado en el Mac del usuario (macOS 26.6.2, sistema en español) con un script Swift:

```
com.apple.MobileSMS   CFBundleName=Messages         kMDItemDisplayName=Mensajes
com.microsoft.teams2  CFBundleName=Microsoft Teams  kMDItemDisplayName=Microsoft Teams (work or school)
```

Consecuencia actual: **Mensajes y Teams se agregan bien y dejan de funcionar en el siguiente
reinicio de Doll**, en silencio. Como este spec incorpora ambas apps, el arreglo entra aquí:
`MonitorEngine.setup()` debe resolver el nombre con `kMDItemDisplayName`
(`MDItemCreateWithURL` + `MDItemCopyAttribute`, síncrono, sin esperar la `NSMetadataQuery`), con
`CFBundleName` como último recurso.

## Configuración inicial de apps monitoreadas

Se escribe con `defaults write com.xiaogd.Doll SETTING_MONITORED_APP_IDS` (lista separada por
comas) con Doll cerrada. No es código: cambiarla después cuesta un comando.

**Nativas:** `net.whatsapp.WhatsApp` · `ru.keepcoder.Telegram` · `com.tinyspeck.slackmacgap` ·
`com.hnc.Discord` · `com.microsoft.teams2` · `com.tencent.xinWeChat` · `com.apple.MobileSMS` ·
`com.apple.mail`

**Web apps de Chrome:** `com.google.Chrome.app.hnpfjngllnobngcgfapefoaidbinmjnm` (WhatsApp Web) ·
`com.google.Chrome.app.pommaclcbfghclhalboakcipcmmndhcj` (Google Chat) ·
`com.google.Chrome.app.fmgjjmmmlfnkbppncabfkddbjimcfncm` (Gmail) ·
`com.google.Chrome.app.clngoepldbipgkocajgohdobomhbnjnf` (Chatwoot)

**Dos duplicaciones a decidir por el usuario al revisar este spec**: WhatsApp nativo y WhatsApp Web
cuentan el mismo buzón; Mail de Apple y Gmail web también, si la cuenta de Gmail está configurada
en Mail. Quedan las dos de cada par salvo que el usuario tache una.

Outlook (`com.microsoft.Outlook`) sale de la lista, a pedido del usuario.

## Fuera de alcance

- **Número total en la campana.** Se descartó a favor del punto rojo: menos ruido, y el desglose
  está a un clic.
- **Campana visible en reposo.** Se descartó: la barra queda limpia. Costo aceptado: con cero
  pendientes no hay dónde hacer clic, así que la ventana de configuración se abre con **⌘⇧D** o
  abriendo Doll desde `/Applications`. Si Doll no está corriendo, ⌘⇧D no hace nada.
- **Listar en el menú las apps sin pendientes.** Se descartó: el menú es un resumen, no un lanzador.
  Con cero pendientes no hay menú porque no hay ícono.
- **Aviso grande en pantalla (`giant badge`) al llegar algo nuevo.** Se descartó: el usuario no lo
  quiere. El código existente no se toca, simplemente no se invoca desde la campanita.
- **Eliminar el modo de un ícono por app.** Se conserva detrás del interruptor.
- **Agrupar por categoría, sonidos, historial de notificaciones, badge por cuenta.** No se pidieron.
- **Firmar y notarizar la app.** Sigue con firma ad-hoc. Consecuencia conocida y aceptada: cada
  recompilación cambia el hash y macOS vuelve a pedir el permiso de Accesibilidad.

## Casos borde acordados

| Caso | Comportamiento esperado |
|---|---|
| Badge sin número (`•` de Slack o WhatsApp) | **Cuenta como pendiente.** La campana aparece y el menú lista la app con `•` en la columna del contador. Nota: esto revierte a propósito el comportamiento del cherry-pick `wwelder@13064d8`, que trataba el punto como "sin notificación" — ese criterio sigue vigente para el modo de un ícono por app. |
| Todas las apps en cero | `statusItem.isVisible = false`. No queda un hueco ni un ícono transparente en la barra. |
| Una app monitoreada no está instalada o no está corriendo | No aparece en el menú y no suma. No es un error: no se muestra ningún aviso. |
| El usuario elige una app del menú | Si está corriendo, pasa al frente vía `MonitorService.openMonitoredApp(appName:)`. Si no, se abre con `NSWorkspace.shared.open(appURL)`. Mismo criterio que `StatusBarController.onIconClicked`. |
| Se agrega o quita una app desde la ventana de configuración | La campana se reconstruye en caliente. No hace falta reiniciar Doll. |
| El usuario apaga el modo campanita | La campana se destruye y aparecen los íconos por app, en caliente. Al encenderlo, al revés. |
| Doll arranca sin ninguna app configurada | Se abre la ventana de configuración, como hoy. |
| El badge cambia mientras el menú está abierto | El menú **no** se re-arma bajo el cursor. La reconstrucción ocurre solo en `menuNeedsUpdate`. |
| Contador de dos o más dígitos | El `NSStatusItem` es `variableLength`, así que el ancho lo calcula AppKit. El cálculo manual que causaba el truncado del release anterior no aplica a este modo. |
| Barra de menús clara y oscura | El ícono de campana es un SF Symbol con `isTemplate = true`, así que macOS lo invierte solo. El punto rojo se dibuja encima y no es template. |

## Verificación end-to-end

**Automatizable — tiene que pasar antes de instalar nada:**

1. Lógica de parseo de badges, en el paquete SwiftPM (hay que declarar el `testTarget` en
   `MonitorCore/Package.swift`; el directorio `MonitorCore/Tests/` ya existe pero no está
   declarado). Debe cubrir `nil`, `""`, `"1"`, `"12"`, `"99+"`, `"•"`:
   ```bash
   cd MonitorCore && swift test
   ```
   Esperado: exit 0, 0 fallos.

2. Compilación completa de la app en CI:
   ```bash
   git push && gh run watch $(gh run list -R Pit-CL/Doll -L1 --json databaseId -q '.[0].databaseId') -R Pit-CL/Doll --exit-status
   ```
   Esperado: exit 0.

3. Los nombres con los que se van a observar las 12 apps calzan con lo que muestra el Dock:
   ```bash
   ssh mac 'for b in <los 12 bundle ids>; do p=$(mdfind "kMDItemCFBundleIdentifier == $b" | head -1); printf "%s -> %s\n" "$b" "$(mdls -name kMDItemDisplayName -raw "$p")"; done'
   ```
   Esperado: 12 líneas, ninguna con `(null)` ni vacía. En particular `com.apple.MobileSMS -> Mensajes`.

4. Tras instalar, la configuración quedó escrita y la app corre:
   ```bash
   ssh mac 'defaults read com.xiaogd.Doll SETTINGS_Bell_Mode; defaults read com.xiaogd.Doll SETTING_MONITORED_APP_IDS; pgrep -lf /Applications/Doll.app'
   ```
   Esperado: `1`, la lista de 12 bundle ids, y un PID.

**No automatizable — lo confirma el usuario mirando la pantalla.** Una sesión SSH no tiene permiso
de Grabación de Pantalla, así que `screencapture` falla con *"could not create image from rect"*:
ya se intentó. Los tres puntos a confirmar a ojo son: (a) con todo leído no hay ningún ícono de
Doll en la barra; (b) con un mensaje sin leer aparece **una** campana con punto rojo; (c) el menú
lista solo las apps con pendientes y al elegir una, esa app pasa al frente.

## Entrega

Commits sobre `fix/tahoe` en `Pit-CL/Doll`, release nuevo con el `.app` compilado en CI, y la app
instalada en `/Applications` del Mac vía `scp` (no aplica quarantine, Gatekeeper no la evalúa).
El PR [#1](https://github.com/Pit-CL/Doll/pull/1) sigue abierto esperando el merge del usuario;
este trabajo se suma a esa misma rama.

Antes de abrir el PR final, mover este spec a `docs/specs/archive/modo-campanita.md`.
