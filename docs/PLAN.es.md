# Stoky para iOS — el plan

Escrito el 2026-10-08 contra `stoky` en `9213aba`. Es la versión en español de
[`PLAN.md`](PLAN.md), que sigue siendo el documento propietario: si los dos
discrepan, manda el inglés y este es el que tiene el error. Las decisiones se
argumentan en §2; la evidencia está en [`RESEARCH.md`](RESEARCH.md) y el
comportamiento real del servidor en [`API_CONTRACT.md`](API_CONTRACT.md).
Cuando dice "la web hace X", la referencia es el repositorio de Stoky, que
sigue siendo la fuente de verdad del producto.

---

## 0. Resumen en una pantalla

- **Qué es:** una app nativa iOS en Swift para un hogar que ejecuta su propio
  servidor Stoky. Sin backend propio, sin nube, sin telemetría.
- **Cómo habla con el servidor:** tRPC 11 + superjson directamente, con un
  cliente Swift propio (~400 líneas). Sin fachada REST ni código generado.
- **Cómo se autentica:** tokens de dispositivo emitidos por el servidor
  (Fase 0, un PR en `stoky`); el flujo de cookie de Auth.js queda como
  respaldo para servidores sin actualizar.
- **Con qué está hecha:** SwiftUI, Swift 6 estricto, iOS 18 mínimo, GRDB para
  caché y cola, XcodeGen, cadenas generadas desde los `messages/*.json` de la
  web, sistema de diseño portado como gramática.
- **Qué hay hecho:** paquetes `StokyAPI` (22 tests) y `StokyCore` (27 tests)
  verdes en Linux; esqueleto de la app en `App/` sin compilar (no hay Mac).
- **Qué sigue:** remoto en GitHub, primera compilación en un Mac, PR de
  Fase 0 en `stoky`, y las cinco preguntas de §7.

## 1. Qué es esto

Una app nativa iOS, en Swift, para un hogar que ejecuta su propio servidor
Stoky. El mismo producto que la web: el stock en la estantería, una lista de
la compra que se usa con el carro en una mano (Pantalla A), una pantalla de
cocina que se lee desde un metro (Pantalla B), escaneo de tickets, precios,
códigos de barras. Español primero, inglés segundo, EUR por defecto. Habla con
el servidor que el hogar ya tiene, por la API que ese servidor ya expone, y
sigue funcionando sin señal con la misma semántica offline que implementa la
web, porque dos clientes que discrepan sobre qué pasa con un toque hecho en un
sótano son un problema de soporte que el propietario no aceptará dos veces.

Lo que **no** es: un segundo backend, un servicio de sincronización, una nube.
La app no tiene servidor propio y nunca lo tendrá: un producto autoalojado
cuyo cliente móvil llama a casa no es autoalojado.

## 2. Decisiones

Cada una nombra las alternativas consideradas y por qué perdieron. La
investigación que produjo las comparaciones está en `RESEARCH.md` §1 y §5; su
síntesis se reproduce en §8 de este documento.

### 2.1 Hablar tRPC directamente; no añadir una fachada REST

**Elegido:** un cliente tRPC 11 escrito a mano en Swift (`Packages/StokyAPI`,
~400 líneas con modelos) que habla exactamente el formato de cable que el
servidor habla hoy: GET para consultas con `?input=`, POST para mutaciones,
sobre superjson con las etiquetas `Date` y `undefined`, una petición por
llamada como el propio emisor offline de la web. Compilado y testeado en
Linux en este repositorio.

**Rechazado: `trpc-to-openapi` + `swift-openapi-generator`.** Es el patrón
que siguen Swiftfin, MoeMemos y Gourmet, y sobre el papel es atractivo: una
especificación, un cliente generado, sin modelos a mano. En contra, para
Stoky:

- Es una **segunda API**. Cada uno de los 63 procedimientos necesita
  anotaciones `meta.openapi`, un segundo manejador de ruta y dos formatos de
  cable que mantener al paso. Los parámetros de consulta y de ruta deben ser
  primitivos, lo que rompe las entradas que no lo son (la unión discriminada
  de `confirmItem`, el sobre `replayable` fusionado, los filtros anidados).
- Descarta superjson, así que las fechas vuelven como cadenas que el
  generador tipa como `String`, y el hash de idempotencia que el servidor
  calcula sobre la entrada superjson canónica diferiría entre clientes.
- El generador de Apple ignora `securitySchemes`, emite código
  deliberadamente verboso y ralentiza las compilaciones incrementales con
  especificaciones grandes (`RESEARCH.md` §2).
- El `@trpc/openapi` oficial (alfa, 2026-03) documenta el formato de cable
  *nativo*, que es el que hablamos de todas formas, pero exige Zod 4; Stoky
  está en Zod 3.25. Merece revisarse cuando Stoky actualice, como
  documentación, no como cambio de transporte.

**Rechazado: un generador tRPC para Swift (`trpc-swift`).** 44 estrellas,
tRPC 10 en `main`, una rama para la RC de 11 sin tocar desde 2025-04. No es
una dependencia sobre la que construir un producto.

**El riesgo que acarrea esta elección** es la deriva del contrato: los tipos
del router solo existen en TypeScript, así que un cambio del servidor que los
modelos Swift no conocen falla en ejecución, no en compilación. Mitigación,
Fase 1: un directorio `contracts/` con respuestas reales capturadas de un
servidor en marcha, decodificadas en `StokyAPITests`, y un script en el
repositorio de Stoky que las regenera en CI para que una forma cambiada se
ponga en rojo allí, donde se hace el cambio. Zod 3.25 puede emitir JSON
Schema mediante `zod-to-json-schema`; una segunda comprobación, más barata,
compara las formas de entrada de `Inputs.swift` con esa salida.

### 2.2 Tokens de dispositivo emitidos por el servidor; la sesión web como respaldo

Toda app iOS autoalojada bien considerada se autentica con un **token que el
servidor emite para el dispositivo** (Jellyfin, Paperless, Memos, Grocy,
Mealie, Linkwarden, Audiobookshelf) o con un flujo OIDC que termina en uno.
Ninguna reutiliza la cookie de sesión web. Auth.js dice en su propia FAQ que
"no está pensado para usarse en aplicaciones nativas", y la sesión de Stoky
es un JWE deslizante de 15 minutos que solo `GET /api/auth/session`
refresca: un teléfono que ha pasado una tarde en un sótano vuelve con un 401
en cada operación encolada.

**Elegido, Fase 0, en el repositorio de Stoky:**

- Un modelo `DeviceToken`: `id`, `userId`, `name` ("iPhone de Noel"), `hash`
  (SHA-256 del secreto), `lastUsedAt`, `createdAt`, `revokedAt?`. El texto en
  claro se muestra una vez y nunca se guarda.
- `auth.createDeviceToken` (mutación pública): `{email, password, deviceName}`
  pasando por **la misma comprobación Argon2 y el mismo limitador por IP y por
  cuenta que el login**, devolviendo `{token: "stk_<id>_<secret>", userId}`.
  Los rechazos por límite llevan `Retry-After` como cualquier otro
  estrangulamiento tRPC.
- `auth.listDeviceTokens` / `auth.revokeDeviceToken` (protegidos) para que la
  página de ajustes los muestre y los corte, y los `revokeMySessions` /
  `revokeMemberSessions` existentes revocan también tokens de dispositivo.
- La ruta tRPC lee `Authorization: Bearer stk_…` **antes** de `auth()`, busca
  el token por id, compara el hash en tiempo constante y construye el mismo
  objeto `Session` que construye la vía de la cookie. `householdProcedure` ya
  relee `householdId` y `role` de la base de datos en cada llamada, así que un
  token no lleva afirmaciones que puedan caducar.
- `/api/health` crece con `version` y `capabilities: ["deviceTokens"]` para
  que la pantalla de alta distinga un servidor actualizado de uno antiguo.

Es aditivo: cookies, CSRF y la web quedan intactos, y tiene la misma forma
que los tokens de larga duración de Home Assistant y los tokens de acceso de
Memos. Es también lo que hace la app usable contra un servidor que el hogar
actualiza a su ritmo: la app detecta la capacidad y, donde falta, recurre al
**flujo de cookie** ya implementado en `StokyAPI/Auth/CredentialsSignIn.swift`
(CSRF, envío de formulario, sondeo de sesión), reautenticándose en silencio
desde el Llavero cuando una llamada responde 401. El respaldo es
deliberadamente de segunda clase: funciona, está testeado, y la pantalla de
alta dice a la persona que su servidor estaría mejor actualizado.

**Rechazado:** enviar el JWE de sesión como bearer (Auth.js lee
`Authorization` sin documentarlo; el CVE de julio de 2026 estaba en esa vía),
capturar la cookie con `ASWebAuthenticationSession` (frágil; Apple recomienda
tokens), OIDC (Stoky no tiene proveedor de identidad y un hogar no debería
necesitar uno). **Aplazado:** emparejamiento por QR o código de dispositivo
desde la página de ajustes de la web (Nextcloud Login Flow v2, Jellyfin
Quick Connect) es la mejor experiencia; es una página en la web y un escáner
aquí, construidos sobre la misma fila `DeviceToken`, Fase 6.

### 2.3 SwiftUI, Swift 6 en modo de lenguaje, iOS 18

- **SwiftUI** en todo, con UIKit solo donde SwiftUI no tiene primitiva (el
  escáner de cámara es `DataScannerViewController` de VisionKit).
- **Swift 6 con concurrencia estricta**, fijado explícitamente
  (`SWIFT_VERSION = 6` en el xcconfig; la plantilla de Xcode sigue en 5 por
  defecto). Swift-Paperless, el par más cercano, se distribuye así; los
  paquetes de aquí ya compilan bajo él.
- **Mínimo iOS 18.** Alcanza más del 95 % de los iPhone en uso; el suelo que
  eligieron MoeMemos, Actuali y Swiftfin. iOS 26 compraría Liquid Glass y
  `BGContinuedProcessingTask` a costa del teléfono viejo del hogar, que es
  justo el que vive en la cocina. Revisar para una versión de 2027.
- **Paquetes Swift locales** en lugar de un solo target de app: `StokyAPI`
  (cable), `StokyCore` (reglas de dominio y la cola), `StokyPersistence`
  (GRDB) y la app. Los dos primeros no dependen de Apple y **se testean en
  Linux**, que es donde corre la CI de Stoky; un runner macOS solo hace
  falta para la app.

**Rechazado: Flutter, React Native, Capacitor.** Immich, Linkwarden y
Audiobookshelf los eligieron para sacar Android desde un código, y los
propios mantenedores de Immich describen el coste (puentes Pigeon, una
reescritura del motor de almacenamiento, una reescritura del manejo de
certificados). Stoky tiene una PWA para todos los demás; lo que se pide aquí
es una app iOS nativa, y lo que hace que un cliente nativo merezca existir
(cámara, Llavero, refresco en segundo plano, un VoiceOver que funciona) es
justo lo que un puente diluye.

### 2.4 GRDB para la caché y la cola

La web guarda dos cosas en el dispositivo: una caché de lectura persistida de
TanStack con siete consultas (24 h) y la cola de escritura. Aquí las dos van
en **un archivo SQLite por cuenta de servidor mediante GRDB 7**. HA,
Nextcloud, Swift-Paperless y Actuali usan GRDB; SwiftData aparece solo en los
dos pares más pequeños y aún arrastra regresiones documentadas en contextos
de fondo. La cola necesita escribirse desde una tarea en segundo plano y
leerse desde cada pantalla, y `ValueObservation` de GRDB da eso a SwiftUI
gratis.

Las lecturas cacheadas se guardan como **la carga `json` superjson cruda por
clave de consulta**, no como un espejo relacional del esquema: el servidor
posee el modelo de datos y la app es cliente de él, como la web. Una tabla
por entidad sería un segundo esquema que migrar cada vez que cambie
`prisma/schema.prisma`.

### 2.5 Una URL, el almacén de confianza del sistema, HTTP plano solo en la LAN

- La pantalla de alta toma **una URL**, antepone `https://`, sondea
  `/api/health` y muestra lo que encontró (estado, versión, capacidades).
  mDNS no aplica: Stoky está detrás de Traefik en un nombre de host.
- **TLS es el del sistema operativo.** Sin interruptor de "confiar en este
  certificado": Immich quitó el suyo en 2026 porque saltaba la validación
  por completo. Un hogar con CA privada la instala en el teléfono, y la
  documentación dice cómo (la página de Swift-Paperless es el modelo). La
  única cortesía: cuando el sondeo falla por confianza, el error lo dice con
  palabras llanas y enlaza el documento.
- **HTTP plano solo para direcciones de red local** (`NSAllowsLocalNetworking`),
  no `NSAllowsArbitraryLoads`: el servidor de desarrollo en `:3000` y una IP
  de LAN funcionan; un nombre público debe ser HTTPS. Más estricto que la
  mayoría de pares, coherente con el despliegue de Stoky donde Traefik
  redirige HTTP de todos modos.
- **Varias cuentas desde el primer día** (URL de servidor + usuario), porque
  el propietario tiene un servidor de desarrollo junto al real y porque cada
  par que lo omitió arrastra una petición de años. Cada cuenta tiene su
  propio archivo de base de datos y su propio elemento del Llavero.
- **Conmutación de URL interna/externa** (Immich, HA, Actuali) aplazada a la
  Fase 6: Tailscale y un nombre público cubren la mayoría de hogares; el
  modelo de datos deja sitio para una segunda URL.

### 2.6 Offline es el diseño de la web, portado

`REDESIGN_PLAN.md` §5.5 y §5.7 del repositorio de Stoky describen la cola;
`StokyCore/Offline` es ese diseño en Swift, función por función: conjunto
encolable de seis, id de operación UUID como clave de idempotencia, ids de
entidad acuñados por el servidor, drenaje ordenado de una operación con
persistencia antes de cada envío, la tabla de clasificación, retroceso con
jitter completo, ocho strikes del servidor, ventana de retención para
deshacer, "permitir y reconciliar, nunca descartar". Los tests reflejan las
aserciones de la web, para poder comprobar los dos clientes contra los mismos
vectores.

### 2.7 Sin push; refresco en segundo plano y notificaciones locales

APNs necesita la clave del editor, así que toda app autoalojada con push
remoto opera un relé (HA, Nextcloud, Bitwarden). Un relé es un servidor, y §1
dice que no. `BGAppRefreshTask` refresca las lecturas cacheadas de forma
oportunista y una notificación **local** dice qué caduca esta semana,
calculada desde el `getExpiringItems` cacheado. Si un hogar quiere alertas en
tiempo real, el Web Push de la PWA con las claves VAPID del propietario es la
vía sin relé, en el lado web.

### 2.8 Tickets: reducir en el dispositivo, sondear el OCR

El servidor recibe base64 en JSON, limita el cuerpo a 15 MiB, rechaza HEIC y
recodifica a JPEG. Así que la app convierte el HEIC de la cámara a JPEG,
escala a 2000 px de lado largo con calidad 0,8 (bastante menos de 1 MiB,
suficiente para Tesseract) y sube en primer plano con barra de progreso; una
`URLSession` de fondo no compensa su ceremonia basada en archivos para un
cuerpo de menos de un megabyte. No hay señal de finalización, así que la app
sondea `getStatus` con retroceso hasta que el estado se asienta, y entonces
abre la revisión. El servidor nunca devuelve la imagen, así que la pantalla
de revisión muestra la foto que hizo el dispositivo, desde su propia caché.

### 2.9 XcodeGen, GitHub Actions, TestFlight desde CI

- **XcodeGen** `project.yml` + xcconfig, sin `.pbxproj` versionado:
  Swift-Paperless y Bitwarden lo hacen así; los diffs se leen y un agente sin
  Xcode puede cambiar el proyecto. Tuist no aparece en ningún par.
- **CI:** job Linux para los paquetes en cada push (gratis, rápido); job
  `macos-26` para la compilación y los tests del simulador; un carril de
  TestFlight en etiquetas, con la clave de App Store Connect en secretos
  (Actuali y Paperless cortan betas así).
- **Distribución:** App Store con enlace público de TestFlight, más una
  página "cómpilalo tú" para una cuenta de desarrollador gratuita. La
  directriz 2.1(a) de App Review exige una demo para una app con login: un
  **modo demo** que ejecuta la app contra fixtures (Fase 7), que además da
  sus datos a las previsualizaciones y a los tests de UI.

### 2.10 Las cadenas vienen de los catálogos de la web

`messages/es.json` y `messages/en.json` del repositorio de Stoky son el texto
del producto, revisado palabra por palabra (los últimos tres commits allí
fueron exactamente eso). Un script genera `Localizable.xcstrings` desde
ellos, manteniendo el espacio de nombres como clave con puntos
(`inventory.lowStock`). Las cadenas solo de iOS (avisos de permisos, alta)
viven en un pequeño catálogo propio. Una sola fuente de verdad, para que "un
sustantivo por cada cosa que guarda el hogar" se cumpla en ambos clientes.

### 2.11 El sistema de diseño es la misma gramática

`src/components/ui/` tiene `ItemRow`, `Badge`, `Button`, `BackLink`,
`StockStatus`; los tokens viven en `globals.css`. La app porta la gramática,
no los píxeles: `ItemRow(title, status, meta, actions)` con las mismas tres
densidades, `Badge(tone:)` con `ok`/`warn`/`danger` reservados para estado,
el estado del stock derivado en **un** sitio (`StokyCore.Stock`), objetivos
mínimos de 48 pt (por encima de los 44 de las HIG, igual que el suelo de la
web), colores como conjuntos de catálogo de recursos generados desde los
tokens CSS en ambas apariencias. Donde SwiftUI tiene un idioma nativo
(navegación, hojas, acciones de deslizamiento, Dynamic Type), gana el idioma
nativo; la regla es paridad de significado, no de maquetación.

## 3. Arquitectura

```
stoky-ios/
├── App/                      target SwiftUI (iOS 18+)
│   ├── Sources/
│   │   ├── StokyApp.swift            entrada, escena, registro de tareas de fondo
│   │   ├── Accounts/                 cuentas servidor+usuario, Llavero, alta/inicio de sesión
│   │   ├── Session/                  TRPCClient + autorizador por cuenta, manejo de 401
│   │   ├── Sync/                     disparadores de drenaje (red, primer plano, BGTask)
│   │   ├── DesignSystem/             tokens, ItemRow, Badge, StockStatus, BackLink
│   │   ├── Screens/
│   │   │   ├── Dashboard/  Inventory/  Products/  Scan/
│   │   │   ├── Shopping/   Kitchen/    Receipts/  Prices/  Settings/
│   │   └── Localization/             .xcstrings generado + cadenas solo iOS
│   └── Resources/                    recursos, claves de Info.plist (vía project.yml)
├── Packages/
│   ├── StokyAPI/                     cable: JSONValue, SuperJSON, TRPCClient, Procedures, Models, Inputs, CredentialsSignIn
│   ├── StokyCore/                    reglas: Units, Stock, Rating, Offline (Classify, Backoff, WriteQueue, Projection)
│   └── StokyPersistence/             GRDB: bases por cuenta, caché de lectura, QueueStore   (Fase 2)
├── contracts/                        respuestas reales capturadas de un servidor             (Fase 1)
├── scripts/                          sync-messages, sync-tokens, capture-contracts
├── docs/                             PLAN, API_CONTRACT, RESEARCH, STATUS
└── project.yml                       XcodeGen
```

**Dirección de dependencias:** App → Persistence → Core → API. Nada por
debajo de la app importa SwiftUI; nada por debajo de Persistence importa
GRDB.

**Flujo de una lectura:** la pantalla pide `ReadCache.observe(query)` → la
`ValueObservation` de GRDB emite la carga cacheada de inmediato → `Sync`
vuelve a pedir si está rancia (30 s, el `staleTime` de la web) → se sustituye
la fila → la pantalla se redibuja. Las proyecciones de la cola se aplican en
el modelo de vista, como hace `project.ts`, para que un consumo pendiente
baje el número antes de que el servidor lo sepa.

**Flujo de una escritura:** la pantalla construye la entrada tipada →
`Composer` acuña la operación (UUID, etiqueta, hogar) → `WriteQueue.enqueue`
(persistido) → `drain()` si hay red → `TRPCClient.mutate(path, json,
dateKeys)` con el sobre `Replayable` → en éxito se invalidan las lecturas
cacheadas afectadas; en fallo decide la tabla de clasificación (ver
`StokyCore/Offline`).

**Autenticación:** `AccountSession` posee un `TRPCClient` por cuenta con un
`RequestAuthorizer`: `BearerAuthorizer` (token de dispositivo del Llavero)
cuando el servidor tiene la capacidad, `CookieAuthorizer` (jarra de cookies
de URLSession + cookie guardada en el Llavero, reautenticación silenciosa en
401) en caso contrario. La cola nunca sabe cuál.

## 4. Fases

Cada fase termina con sus puertas en verde y `docs/STATUS.md` actualizado
con resultados medidos. Las fases están ordenadas para que la app sea útil
pronto (lecturas antes que escrituras, escrituras antes que cámara) y para
que la única pieza de backend llegue primero, donde su revisión es más
barata.

### Fase 0 — Backend: tokens de dispositivo y capacidades *(en el repositorio de Stoky)*

Un pull request en `stoky` desde una rama `feat/device-tokens-<fecha>`, con
commits atómicos, como prescribe su `CLAUDE.md` para trabajo de agentes.

- Migración: modelo `DeviceToken` (§2.2). Hash, nunca texto en claro.
- `auth.createDeviceToken` pasando por el limitador y la comprobación Argon2
  del login; `listDeviceTokens`, `revokeDeviceToken`; la revocación cableada
  en los dos procedimientos de revocación existentes y en `sessionsValidFrom`.
- Resolución del bearer en `src/app/api/trpc/[trpc]/route.ts` antes de
  `auth()`; comparación en tiempo constante; `lastUsedAt` actualizado como
  mucho una vez por minuto; línea de registro de evento de seguridad ante un
  token malo (ASVS V7.1.3, como hacen los middlewares).
- `/api/health`: `version` desde `package.json`, `capabilities`.
- Página de ajustes: listar y revocar dispositivos, con `ItemRow` y `Button`.
- Tests: integración (el token se emite, autentica un `householdProcedure`,
  la revocación da 401, un hash erróneo da 401, el limitador da 429 con
  `Retry-After`), unitarios (formato del token, hash), e2e (listar/revocar en
  ajustes). Cada uno con prueba de que puede fallar.
- Docs: fila del modelo de amenazas en `SECURITY.md`, `STATUS.md`,
  `ISSUES.md` si aparece algo.

**Hecho significa:** `bun run verify:ci` y `bunx playwright test` en verde en
la rama; un `curl` con token bearer llama a `auth.me` en un servidor local y
uno revocado recibe 401; PR abierto.

### Fase 1 — Cimientos *(este repositorio; en gran parte hecha en los primeros commits)*

- `StokyAPI`: cliente, sobre, modelos, entradas, procedimientos,
  constructores del inicio de sesión por cookie. **Hecho**, 22 tests en Linux.
- `StokyCore`: unidades, estado de stock, rating, clasificación, retroceso,
  cola, proyección. **Hecho**, 27 tests en Linux; mutaciones con prueba de
  rojo.
- `docs/API_CONTRACT.md`, `docs/RESEARCH.md`, este plan. **Hecho.**
- CI: job Linux para los paquetes; job macOS para el simulador. **Escrito,
  sin ejercitar** hasta que el repositorio tenga remoto.
- Pendiente: fixtures en `contracts/` capturados de un servidor en marcha con
  `scripts/capture-contracts.ts` (Bun, inicia sesión con el flujo de cookie,
  llama a cada procedimiento de lectura contra la base de desarrollo
  sembrada, escribe `contracts/<path>.json`), decodificados en
  `StokyAPITests`; el script gemelo en la CI de Stoky que los compara.
  `BearerAuthorizer` cuando el formato de token de la Fase 0 sea definitivo.

**Hecho significa:** ambos paquetes en verde en la CI de Linux; cada salida
tipada de `Procedure` decodifica un fixture capturado.

### Fase 2 — Esqueleto de la app, cuentas, persistencia, sistema de diseño

- Proyecto XcodeGen, xcconfigs (Debug/Release, bundle id, `SWIFT_VERSION 6`,
  `IPHONEOS_DEPLOYMENT_TARGET 18.0`), claves de Info.plist: cámara, red
  local, `NSAllowsLocalNetworking`, identificadores de tareas de fondo.
- `StokyPersistence`: una base GRDB por cuenta bajo Application Support;
  tablas `read_cache(query_key, payload, fetched_at)`, `queue_pending`,
  `queue_failed`; `GRDBQueueStore: QueueStore`.
- Cuentas: pantalla de alta (URL → sondeo → resultado), inicio de sesión
  (bearer si `capabilities` contiene `deviceTokens`, si no cookie con el
  aviso de actualización), almacenamiento en el Llavero
  (`kSecAttrAccessibleAfterFirstUnlock` para que un drenaje en segundo plano
  pueda leerlo), selector de cuentas, cierre de sesión que **purga** la cola
  y la caché (el `purgeAll` de la web).
- Sistema de diseño: tokens generados desde `globals.css` por
  `scripts/sync-tokens.ts` a un catálogo de recursos (claro + oscuro),
  `Badge`, `ItemRow` (tres densidades), `StockStatus`, `BackLink`, roles de
  botón; un test de instantánea por primitiva y un **test de tamaño de
  objetivo** que falla si alguna primitiva baja de 48 pt (el
  `target-size.test.tsx` de la web, mismo propósito).
- Localización: `scripts/sync-messages.ts` → `Localizable.xcstrings`; español
  como idioma de desarrollo.
- Modelo de roles: `Me.role` decide el conjunto de pestañas (KITCHEN ve solo
  Cocina + Compra) y oculta cada acción de escritura o administración en vez
  de dejar que dé 403.

**Hecho significa:** una instalación limpia llega a la raíz autenticada
contra un `bun run dev` local por `http://<ip-lan>:3000` y contra un
despliegue HTTPS; al relanzar se restaura la cuenta sin preguntar; VoiceOver
lee el nombre y el estado de cada primitiva; tests del simulador en verde en
el runner macOS.

### Fase 3 — Leer el hogar

Pantallas, en el orden en que las lista `SMOKE_JOURNEYS.md` de la web, todas
respaldadas por la caché de lectura para que cada una se dibuje offline
desde su última descarga:

- Panel (`getStockOverview` con needsRestock + `getExpiringItems`),
- Lista de inventario con búsqueda/filtro/orden/paginación (offset, como el
  servidor),
- Lista de productos (cursor) y detalle de producto (`getById`, precios,
  historial, **rating** desde `StokyCore.Rating`),
- Compra: lista de compra (gramática de Pantalla A: densidad táctil,
  objetivos grandes de marcado), listas y detalle de lista,
- Cocina (Pantalla B: densidad táctil, legible a un metro, sin adornos),
- Lista de tickets, Precios, Ubicaciones y Tiendas (solo lectura), Ajustes.
- Tirar para refrescar, línea honesta de "actualizado hace", banda de sin
  conexión, 412 (sin hogar) manejado con el flujo de crear hogar.

**Hecho significa:** cada pantalla se dibuja desde caché con la red apagada
en el simulador; Dynamic Type en los tamaños de accesibilidad no recorta;
los recorridos de humo que son lecturas pasan como XCUITests contra los
fixtures del modo demo.

### Fase 4 — Escribir, con la cola

- Composer: acuña operaciones con etiquetas y ventana de retención;
  `WriteQueue` cableada a `GRDBQueueStore` y `TRPCClient.mutate`; drenaje al
  cambiar la conectividad, al pasar a primer plano, tras encolar y desde
  `BGAppRefreshTask`.
- Escrituras: añadir stock, consumir (cocina, con la vía de confirmación en
  lote), ajustar (con `expectedStock`), compra añadir/marcar/desmarcar/
  cantidad (siempre enviando `quantityUnit`)/quitar, crear lista, generar
  desde stock bajo, crear producto, registrar precio.
- Proyecciones en cada lectura que la web proyecta; insignia de pendiente en
  las filas; indicador de sincronización con los ocho estados de `status.ts`.
- UX de fallo: deshacer dentro de la retención; **hoja de reconciliación**
  para un consumo rechazado (se convierte en `adjustStock` con
  `expectedStock`; oculta para KITCHEN); **hoja de revisión** para un código
  desconocido (alta prellenada); reintentar/descartar para el resto;
  "necesita iniciar sesión" detiene el drenaje y lo conserva todo.
- Manejo de 401: bearer → pedir una vez, conservar la cola; cookie →
  reautenticación silenciosa desde el Llavero y, si no, pedir.

**Hecho significa:** recorrido en modo avión en el simulador: diez
operaciones mezcladas, reconexión, el estado del servidor es igual al de la
web para la misma secuencia (comprobado contra un servidor local por un
script); un cierre forzado a mitad de drenaje no repite nada (responde la
fila de replay); la cola sobrevive al relanzamiento; todos los tests de la
cola en verde.

### Fase 5 — Cámara: códigos de barras y tickets

- Escaneo de códigos con `DataScannerViewController` de VisionKit (EAN-8/13,
  UPC, Code 128), linterna, el mismo flujo que `/products/scan` de la web:
  local → OFF → crear; sin red → `resolveScan` encolado, deduplicado por
  código.
- Captura de ticket: cámara o selector de Fotos, HEIC → JPEG, 2000 px,
  calidad 0,8, comprobación de tamaño contra el límite de 10 MiB
  decodificados, subida con progreso, copia local guardada por id de ticket.
- Sondeo de estado con retroceso hasta asentarse; pantalla de revisión
  (candidatos, MATCH/CREATE/SKIP por línea, confirmar todo), aplicar, resumen
  de aplicado.
- UX de límite: un 429 en la subida muestra el `Retry-After` como cuenta
  atrás.

**Hecho significa:** la foto de un ticket real de supermercado va de la
cámara a APPLIED contra un servidor local con el modelo OCR español
incluido; un EAN escaneado se resuelve desde OFF con red y se encola sin
red; ambos cubiertos por XCUITests con fotogramas inyectados donde el
simulador lo permite y pasos manuales documentados donde no.

### Fase 6 — Acabado

- Refresco en segundo plano (`BGAppRefreshTask`) de las siete consultas
  cacheadas y una notificación local para lo que caduca en la ventana que
  elija el hogar.
- URL interna/externa por cuenta con respaldo automático.
- Emparejamiento por QR desde la página de ajustes de la web (necesita un
  pequeño cambio web en Stoky: una página que renderiza
  `stoky://pair?url=…&token=…` para un token emitido allí).
- Widget de pantalla de inicio para la lista de compra; indexación de
  productos en Spotlight.
- Pasada de accesibilidad contra el `SCREEN_READER_PASS.md` de la web,
  adaptado a VoiceOver; revisión del texto en español con el propietario.
- Rendimiento: arranque en frío por debajo de un segundo hasta contenido
  cacheado en el dispositivo más antiguo soportado; una lista de 2 000
  productos se desplaza a 60 fps.

**Hecho significa:** cada elemento tiene una medición en `STATUS.md`.

### Fase 7 — Publicación

- Firma: equipo, bundle id, clave de la API de App Store Connect en los
  secretos de CI; carril fastlane o `asc` que sube en etiquetas `v*`; enlace
  público de TestFlight en el README.
- Modo demo: fixtures de `contracts/` tras una pulsación larga en el logo de
  la pantalla de alta, para App Review 2.1(a), previsualizaciones y tests de
  UI.
- Manifiesto de privacidad (`PrivacyInfo.xcprivacy`): sin rastreo, sin SDK
  de terceros; etiqueta "No se recopilan datos".
- Página "cómpilalo tú": cuenta de desarrollador gratuita, firma de 7 días,
  pasos de XcodeGen. Notas de versión extraídas de los Conventional Commits.
- Ficha de la App Store en español e inglés; capturas desde el modo demo.

**Hecho significa:** una compilación instalada desde TestFlight en el
teléfono del propietario completa `SMOKE_JOURNEYS.md` contra el servidor real
del hogar.

## 5. Lista de deseos de backend más allá de la Fase 0

Cada uno es un PR pequeño y separado en Stoky; ninguno bloquea las fases de
arriba.

| Necesidad | Por qué | Forma |
|---|---|---|
| consulta `receipt.image` | la pantalla de revisión puede mostrar la copia del servidor en otro dispositivo | consulta autenticada que devuelve base64, mismas comprobaciones de pertenencia que `getStatus` |
| `auth.setLocale` | la web fija el idioma solo mediante una Server Action | mutación protegida que refleja `setLocalePreference` |
| 413 limpio en subidas grandes | hoy el cuerpo se trunca y falla como error de análisis JSON | comprobar `Content-Length` antes de analizar, responder `PAYLOAD_TOO_LARGE` |
| señal de fin de OCR | sondear está bien, una suscripción es mejor | suscripción SSE de tRPC `receipt.onStatus`; el cliente ya tiene la lógica de reintento |
| Zod 4 + `@trpc/openapi` | documenta el formato de cable que hablamos | cuando Stoky actualice Zod |

## 6. Reglas de este repositorio

Son las reglas del repositorio de Stoky, reformuladas donde el medio difiere
(`AGENTS.md` tiene la versión corta, siempre cierta):

- **Conventional Commits**, ámbitos `api`, `core`, `persistence`, `app`,
  `ui`, `accounts`, `sync`, `scan`, `receipts`, `shopping`, `kitchen`,
  `inventory`, `i18n`, `ci`, `docs`.
- **Trunk-based** en `master`; el trabajo de agentes sin supervisión va en
  una rama con fecha y un PR; un commit, un cambio; compila solo; se revierte
  solo; el mensaje dice por qué.
- **Tests que pueden fallar.** Romper el código y verlo en rojo antes de
  commitear; decirlo en el mensaje.
- **Medir y luego escribirlo.** `docs/STATUS.md` solo contiene afirmaciones
  reproducibles con el comando que las reproduce.
- **Español primero.** Cada cadena visible existe en `es` antes que en `en`.
- **Nada llama a casa.** Sin analítica, sin informe de fallos que salga del
  dispositivo, sin SDK de terceros. El manifiesto de privacidad dice "No se
  recopilan datos" y sigue siendo cierto.
- **El servidor posee el modelo de datos.** La app cachea cargas, no refleja
  el esquema.
- **Sistema de diseño primero.** Mirar en `App/Sources/DesignSystem` antes de
  dibujar nada; una segunda fila de lista o píldora es una regresión.

## 7. Preguntas abiertas para el propietario

Decisiones que cambian el trabajo y no me corresponden. Se indican valores
por defecto para que nada se bloquee; otra respuesta es un cambio pequeño en
esta etapa.

1. **Bundle identifier y equipo.** Por defecto `es.accn.stoky`; necesario
   antes de la Fase 7, nada antes.
2. **Licencia.** El repositorio de Stoky no tiene `LICENSE`; este lo hereda
   hasta que se diga otra cosa. Los pares son MIT (Paperless, Actuali) o
   GPL-3 (Nextcloud, Grocy Mobile). Distribuir código GPL en la App Store
   necesita la cláusula de "excepción App Store" que usa Nextcloud.
3. **Mínimo iOS 18 o 26.** Por defecto 18 (§2.3).
4. **Alcance de la Fase 0.** Solo tokens de dispositivo (por defecto), o
   también la página de emparejamiento QR ahora, ya que ambas tocan la misma
   tabla.
5. **Nombre en la tienda.** "Stoky" por defecto; la disponibilidad en la
   App Store no está comprobada.

## 8. Qué hacen los proyectos autoalojados modernos (síntesis de `RESEARCH.md`)

Se compararon 20 proyectos con fuentes primarias: Swift-Paperless, Swiftfin,
MoeMemos, Actuali, Home Assistant, Nextcloud, Bitwarden, Immich, Linkwarden,
Audiobookshelf, Grocy, Mealie, Jellyfin, Memos y otros. Los patrones comunes a
los mejor valorados:

1. SwiftUI + async/await + actores, divididos en paquetes SPM locales.
   Flutter, Capacitor y Expo son lo que eligen los proyectos que deben sacar
   Android con el mismo equipo, y después aparecen reescrituras comunitarias
   en Swift a su lado.
2. **Autenticación por token, nunca la sesión web.** Pegar un PAT o dejar que
   el servidor emita un token de dispositivo guardado en el Llavero; OIDC +
   PKCE como añadido; flujos de emparejamiento (QR, Quick Connect) como cota
   alta.
3. Campo de URL con `https://` antepuesto y un sondeo de capacidades. El
   descubrimiento es raro (HA, Swiftfin). La URL doble (interna/externa) es
   lo que piden los usuarios de LAN y Tailscale.
4. **TLS: confiar en el sistema, no saltárselo.** "Instala tu CA" es el
   consenso; Immich quitó su bypass en 2026. HTTP plano en LAN mediante
   `NSAllowsArbitraryLoads` es casi universal; Actuali es la excepción
   estricta (y aquí se sigue a Actuali).
5. Varios servidores y cuentas desde el primer día.
6. Caché SQLite local + bandeja de salida; **GRDB es el estándar de hecho**;
   SwiftData solo en las dos apps pequeñas más nuevas; Realm en retirada.
7. Cliente generado cuando el servidor publica una especificación; URLSession
   a mano en caso contrario (Paperless, HA, Nextcloud, Bitwarden, Actuali).
8. App Store + enlace público de TestFlight; GitHub Actions en
   `macos-26`/`xcode-27` con fastlane o `asc`; `.xcodeproj` versionado +
   xcconfig en la mayoría, **XcodeGen** en Paperless y Bitwarden, Tuist en
   ninguno.
9. Sin push remoto sin relé; `BGAppRefreshTask` + notificaciones locales.

**Puntos de dolor conocidos:** el TLS autofirmado o de LAN es el primer tema
de soporte en todos, con el permiso de Red Local de iOS como segunda capa;
los cupos de TestFlight se llenan; App Review exige una demo; los proyectos
sin cuenta de desarrollador nunca publican en iOS; regresiones de SwiftData
en contextos de fondo; el generador de Apple ignora `securitySchemes` y
choca con el aislamiento MainActor por defecto; Auth.js no tiene historia
para clientes nativos.

## 9. Estado medido a 2026-10-08

Reproducido de `docs/STATUS.md`, que es el propietario de estas cifras.

| Puerta | Comando | Resultado |
|---|---|---|
| Tests de StokyAPI | `docker run --rm -v "$PWD":/work -w /work/Packages/StokyAPI swift:6.2 swift test` | **22 / 22**, Swift 6.2.4 Linux x86_64 |
| Tests de StokyCore | `… -w /work/Packages/StokyCore swift:6.2 swift test` | **27 / 27** |
| Mutación, clasificación | cambiar `status == 401` por `402` en `Classify.swift`, repetir StokyCore | 3 tests fallan, como deben; restaurado |
| Mutación, etiquetas de fecha | vaciar `AddStockInput.dateKeys`, repetir StokyAPI | 2 tests fallan, como deben; restaurado |
| Reglas de URL de ServerProbe | casos de `App/Tests/ServerProbeTests.swift` en un paquete Linux de prueba | 4 / 4 |
| Compilación del target iOS | `xcodegen generate && xcodebuild test -scheme Stoky -destination 'platform=iOS Simulator,name=iPhone 17'` | **no ejecutada: no hay macOS.** El Swift de `App/` no se ha compilado |
| Generación del String Catalog | `bun scripts/sync-messages.ts ../stoky App/Resources` | 913 claves, 23 variaciones de plural, 129 con argumentos |
| CI de Linux | `.github/workflows/packages.yml` | escrita, **sin ejercitar**: el repositorio no tiene remoto |

**Huecos conocidos:** nada bajo `App/` está compilado y tendrá errores que
un compilador detecta en un minuto; los modelos de `Models.swift` se
derivaron del código de los resolvers, no de respuestas capturadas;
`sync-messages.ts` mapea `=1`/`=2` de ICU a `one`/`two`, correcto para
español e inglés y no para cualquier idioma; `CookieAuthorizer` conserva solo
la cookie `authjs.session-token` entre lanzamientos.

## 10. Siguientes pasos, en orden

1. **Remoto.** `gh repo create NGarate/stoky-ios --private --source ~/Proyectos/stoky-ios --push`.
   Al primer push se ejercita la CI de Linux.
2. **Primera sesión con Mac.** `brew install xcodegen && xcodegen generate`,
   compilar, corregir lo que el compilador señale en `App/`, anotar el
   resultado en `STATUS.md`.
3. **Fase 0 en `stoky`.** Rama `feat/device-tokens-<fecha>`, PR con los
   criterios de "hecho" de §4.
4. **Cerrar la Fase 1.** `scripts/capture-contracts.ts`, fixtures en
   `contracts/`, `BearerAuthorizer`.
5. **Responder §7.** Con los valores por defecto nada está bloqueado.
