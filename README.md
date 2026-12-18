# BetterAHDB

Escáner de la casa de subastas para **WoW Forever** (`## Interface: 16001`, API de subastas moderna).

La idea: lo simple de [AHDB](https://github.com/mooreatv/AuctionDB) (un addon sin librerías que guarda precios
por casa de subastas y los muestra en el tooltip) con el scan completo de
[Auctionator](https://www.curseforge.com/wow/addons/auctionator) (`C_AuctionHouse.ReplicateItems`, leído en lotes
por frame para no congelar el juego).

## Uso

- Al abrir la casa de subastas se lanza un scan completo si pasaron 15 min desde el anterior (Shift al abrir lo
  evita). Arriba de la ventana de subastas hay una barra con lo que está haciendo el scan y el tiempo que lleva
  (pasando el mouse, más detalle), y el botón para escanear (o cuánto falta para poder).
- Los tooltips de ítems muestran el precio mínimo y la mediana del último scan en la casa de tu facción y en la
  neutral. En equipo con sufijo aleatorio ("of the Monkey"): el precio de ese sufijo y una línea "any suffix" con
  todos los sufijos del ítem juntos (o solo esa, si ese sufijo todavía no se vio).
- **Alt-click en cualquier ítem** (bolsas, banco, links del chat, mercader, listas de la casa de subastas) o
  `/bahdb price <ítem>` (link, itemID, nombre o parte del nombre) abre el historial de precios: una barra del mínimo a
  la mediana por scan (Recent) o por día (30 / 180 días), la cantidad listada debajo, el precio de vendedor como línea
  verde, y las medianas de 7 y 30 días. Pasando el mouse por una barra, sus valores. Botones por casa (Alliance,
  Horde, Neutral); en equipo con sufijo, "This suffix only" alterna entre ese sufijo y todos juntos. Se mueve, cambia
  de tamaño desde la esquina y se cierra con Escape.
- El tooltip agrega el rango típico de 30 días (mediana de los mínimos - mediana de las medianas diarias) cuando hay
  al menos 3 días con precios.
- El tooltip también muestra el precio de venta al vendedor ("Vendor"). Todos los precios del tooltip son por unidad;
  manteniendo Shift sobre una pila (bolsas, banco) se muestran multiplicados por la pila ("Vendor x10", "AH x10").
- **Precios compartidos:** los jugadores con el addon comparten precios por un canal de chat oculto
  (`BetterAHDB<mundo>`, p. ej. `BetterAHDBnapve`). Cada uno manda cada ~20 s un mensaje con unos 30 precios: primero
  los de su último scan, después todo lo que tiene de los últimos 7 días (propio o recibido) en orden mezclado; uno de
  cada 4 mensajes es de variantes de sufijo. Lo que llega entra al historial, los gráficos y el tooltip (como mucho un
  punto cada 3 h por ítem). Nunca se comparte historial viejo. `/bahdb share` muestra qué se mandó y recibió en la
  sesión; `/bahdb share off` deja de participar (sale del canal); `/bahdb share debug` abre una ventana
  (movible, de tamaño ajustable) con cada mensaje enviado y recibido, decodificado; registra hasta el fin de la sesión.
  Quien no tiene nada nuevo para mandar manda igual un mensaje sin precios, para que se sepa que está conectado; un
  jugador del que no llega nada en 75 s cuenta como desconectado.
- **Opciones:** en Opciones → AddOns → BetterAHDB (o `/bahdb config`), una casilla por opción; cada plugin tiene la
  suya debajo. Las mismas se cambian por comando (`/bahdb autoscan off`).
- `/bahdb` lista los comandos: `scan [force]`, `status`, `price`, `share`, `config`, `autoscan`, `tooltip`, `vendor`,
  `debug`, y los plugins instalados.

## Plugins

Cada uno es un addon aparte, con su propio repo y su propio proyecto de CurseForge (el zip de BetterAHDB no los
trae).

- **[BetterAHDB_Broker](https://github.com/alvarocastro/BetterAHDB-Broker)** — en **Titan Panel** (o cualquier addon que muestre LibDataBroker: ChocolateBar, Bazooka,
  ElvUI): un bloque "AH peers" con cuántos otros jugadores están compartiendo ahora; el tooltip dice quiénes y hace
  cuánto mandaron algo, y el click abre la ventana de `/bahdb share debug`.
- **[BetterAHDB_Crafting](https://github.com/alvarocastro/BetterAHDB-Crafting)** — en la ventana de profesiones, debajo de los materiales de la receta elegida (y debajo de
  las líneas de Auctionator, si está): cuánto cuestan los materiales de un crafteo, en cuánto se vende lo que hace
  (mínimo del último scan de la casa de tu facción, por la cantidad que hace) y la ganancia después del 5% de la casa
  (sin el depósito). Cada material cuesta lo más barato entre la casa y el mercader. Los precios de los mercaderes
  (hilo, viales, fundente) se anotan al hablarles, con el descuento por reputación del personaje (en WoW Forever, 10%
  desde Honorable): cada personaje usa el precio más bajo que vio él, o el precio sin descuento que vio otro personaje
  de la cuenta en un mercader de su bando o neutral. Pasando el mouse, el detalle por material: de dónde sale el
  precio, el descuento y el precio de la otra fuente. `/bahdb crafting [on|off]`.

## Escribir un plugin

Un addon con `## Dependencies: BetterAHDB` en el `.toc`, en su propio repo. Su primer línea de código:

```lua
local B = BetterAHDB
if not B:RegisterPlugin(..., 1) then return end -- 1: la versión de la API para la que está escrito
```

Si la versión no coincide con `B.API_VERSION`, BetterAHDB avisa en el chat qué actualizar y el plugin no hace nada.
`API_VERSION` sube solo cuando algo de esta lista cambia de forma que rompe plugins; agregar cosas no la cambia. Lo
que no está en la lista es interno y puede cambiar sin aviso.

- Eventos propios, `B:Listen(nombre, fn)` (fn recibe `B` y los argumentos): `LOADED` (saved variables listas),
  `LOGIN`, `AH_SHOW`, `AH_CLOSED`, `SCAN_STATE`, `SCAN_PROGRESS`, `SCAN_DONE(houseKey, ts, stats)`, `SCAN_FAILED`,
  `HISTORY_CHANGED(houseKey)`, `SHARE_PEERS`, `SHARE_STATE`, `SETTING_CHANGED(dueño, key, valor)`. `LOADED` y `LOGIN` llegan aunque el plugin cargue después.
- Eventos de Blizzard: `B:On(evento, fn)`. Un error en un `fn` no corta a los demás.
- Precios: `B:LastPrice(key, houseKey)`, `B:RecentHistory`, `B:DailyHistory`, `B:Typical(key, houseKey, días)`,
  `B:LastScan(houseKey)`; `B:HouseKey(facción)`, `B:PlayerFaction()`, `B:SuffixKey(link)`, `B:IsGear(itemID)`.
- Útiles: `B:Print`, `B:Debug`, `B:Money`, `B:Age`, `B:Num`, `B:ItemIDFromLink`, `B:VendorPrice`, `B:LoadItems`,
  `B:AddCommand(nombre, fn, ayuda)`, `B:ParseOnOff`, `B:ShowGraph(itemID, link)`.
- Opciones: `B:AddSettings(addonName, título, tabla, specs)` desde el `ADDON_LOADED` del plugin (la tabla ya cargada)
  agrega una subcategoría "título" al panel de BetterAHDB con una casilla por spec
  (`{key, label, tooltip, default, onChange = fn(B, valor), command}`); el valor vive en `tabla[key]` (las
  SavedVariables del plugin), `default` se escribe si falta, y `command` crea `/bahdb <command> [on|off]`. Devuelve la
  categoría de `Settings` para agregar otros controles. `B:SetSetting(addonName, key, valor)` cambia uno como el panel
  (corre `onChange`); evento `SETTING_CHANGED(dueño, key, valor)`. `B:OpenSettings()`.
- Precios compartidos: `B.db.share`, `B:SharePeers()`, `B:ShareStatus()`, `B:ToggleShareLog()`.

Cada plugin guarda lo suyo en sus propias SavedVariables (no en `BetterAHDBDB`), así desinstalarlo no deja datos.

## Desarrollo

Los repos de BetterAHDB y de cada plugin, clonados uno al lado del otro en una misma carpeta:

```
BetterAHDB/            # carpeta de trabajo (no es un repo): .editorconfig, .luacheckrc y link.sh compartidos
├── BetterAHDB/
├── BetterAHDB_Broker/
└── BetterAHDB_Crafting/
```

```sh
./link.sh   # symlinks en /Applications/World of Warcraft/_forever_/Interface/AddOns: cada carpeta con su .toc
```

Luego `/reload` en el juego recarga los cambios (archivos nuevos en el `.toc` requieren reiniciar el cliente).

| Archivo | Qué hace |
|---|---|
| `Core.lua` | Namespace, eventos, callbacks internos, registro de plugins, saved variables, clave de la casa (`na-pve Horde`), comandos |
| `Settings.lua` | Panel de opciones (API `Settings` de Blizzard) y comandos on/off, para BetterAHDB y los plugins |
| `Util.lua` | Formato de dinero y tiempo, min/mediana ponderada |
| `Database.lua` | Historial por casa: cada scan de los días recientes (últimos 30 scans, hasta 7 días) y un resumen por día durante 180 días, como texto; compactación en lotes por frame |
| `Suffix.lua` | Sufijos aleatorios: clave `itemID:bonusIDs` del link, reintento de links que faltan |
| `Scan.lua` | Scan completo, cooldown de 15 min (en un CVar: dura lo mismo que el límite del servidor) |
| `UI.lua` | Barra de progreso del scan y botón, arriba de la ventana de subastas |
| `Tooltip.lua` | Precios en el tooltip |
| `Graph.lua` | Ventana del historial, Alt-click, `/bahdb price` |
| `Sync.lua` | Precios compartidos: canal, qué mandar, formato binario de los mensajes (cada uno de 255 bytes, independiente), recepción |
| `ShareLog.lua` | Ventana de debug de los precios compartidos (`/bahdb share debug`) |
| `NetTest.lua` | Prototipo temporal para compartir scans entre jugadores: `/bahdb nettest size` (tamaño de un scan comprimido) y `nettest send [channel\|whisper\|guild] [segundos]` (límite de envío de mensajes de addon, medido con el eco propio) |
| `Libs/` | LibStub y LibDeflate 1.0.2 (solo para `NetTest.lua`), copiadas tal cual |

Lint: `luacheck .` (configurado en `.luacheckrc`). El empaquetado usa el BigWigs packager (`.pkgmeta`), que
reemplaza `@project-version@` por el tag.

## Pendiente

- Corregir commodities: `ReplicateItems` omite parte de sus subastas (8-20% según AHDB). Un browse vacío paginado
  (el otro scan de Auctionator) trae la cantidad total y el mínimo de cada ítem.
- Control de tamaño de los datos guardados: con muchas casas y meses de historial el archivo puede crecer hasta lo
  que WoW no carga ("constant table overflow", visto en AHDB). AHDB borra primero el historial de las variantes de
  sufijo que hace más tiempo no se ven.
- Precios compartidos, confianza: hoy se acepta todo lo que llega con formato válido. Falta descartar precios que se
  alejan mucho de los propios o de lo que mandan otros, e ignorar a un jugador (`/bahdb share ignore`).
- Precios compartidos, alcance: falta probar con dos personajes a la vez si el límite del canal (1 mensaje/s) es por
  jugador o del canal entero, y si el canal cruza facciones.
