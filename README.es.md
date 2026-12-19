# capataz (Claude Code + OpenCode + NVIDIA)

> Antes se llamaba `empresa-orquestador` (renombrado en la 0.7.0). Si lo instalaste con el nombre antiguo, ejecuta `claude plugin marketplace remove empresa-orquestador` y vuelve a instalarlo como se indica abajo.

[English](README.md) · **Español**

## Qué es

Un orquestador para Claude Code. Tú das tareas a Claude (con el modelo que uses); Claude **no las ejecuta**: redacta un prompt autocontenido y un script de aceptación, y lanza el trabajo en **OpenCode** con el modelo grande de NVIDIA (`nvidia/nvidia/nemotron-3-ultra-550b-a55b`). Si ese modelo se satura o falla, la tarea baja sola al siguiente de la cadena (ver "Modelos y límites"). Dentro de OpenCode, el agente `direccion` segmenta la tarea y la reparte entre departamentos (desarrollo, comités, etc.). Al terminar, Claude verifica **fuera de OpenCode** con el script de aceptación: solo `ACEPTACION=OK` cuenta como completado.

Los 322 agentes (29 de núcleo + 283 de catálogo + 10 del pack opcional `extras`) viajan dentro del plugin como carga útil para OpenCode (`opencode/agents/`). **No se cargan en Claude Code**, así que no consumen contexto allí.

## Requisitos obligatorios

Sin esto el plugin no funciona: el control de arranque bloquea la skill y `oc-tarea.ps1` se niega a lanzar.

- **OpenCode 2 instalado** (`npm i -g @opencode/cli@latest`). OpenCode 1.x, el paquete `opencode-ai`, no sirve: no entiende los permisos de estos agentes y dejaría de arrancar. El instalador lo comprueba antes de tocar nada.
- **Un proveedor de modelos funcionando en OpenCode.** Por defecto, la API de NVIDIA con tu clave (por ejemplo la variable `NVIDIA_API_KEY` o el método de credenciales de OpenCode). No se incluye ninguna clave. Para usar otros, ver "Otros modelos".
- **Agentes instalados en OpenCode** con `scripts/instalar-agentes-opencode.ps1` (ver abajo).
- Windows con PowerShell 5.1 o superior, o macOS/Linux con PowerShell 7 (`pwsh`). En macOS y Linux cambia `powershell` por `pwsh` en los comandos.

## Instalación en Claude Code

```powershell
claude plugin marketplace add andreumullor-lgtm/capataz   # o una ruta local
claude plugin install capataz@capataz
```

## Instalar los agentes en OpenCode

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/instalar-agentes-opencode.ps1 [-Destino <dir>] [-SinCatalogo] [-ConReserva] [-ConExtras] [-Limpiar] [-Simular]
```

**Este script MODIFICA la configuración de OpenCode** (copia los agentes a `<config>\agents\`; la config por defecto es `OPENCODE_CONFIG_DIR` o `~/.config/opencode`). Claude debe pedirte permiso antes de ejecutarlo. Si un agente ya existe con contenido distinto, lo respalda antes en `<config>\_respaldo-borrados\<fecha>\agents\`; si `opencode.json` no existe se copia la plantilla; si existe, se respalda y solo se fusiona su bloque `agents` (modelo y permisos de los agentes instalados), sin tocar el resto. `-SinCatalogo` instala solo el núcleo (29), `-ConReserva` añade los 115 agentes de departamentos y ramas de reserva (`opencode/agents/reserva.txt`), `-ConExtras` añade el pack `extras`, `-Limpiar` retira con respaldo los agentes del plugin instalados que no se hayan seleccionado y `-Simular` no escribe nada. El instalador guarda la versión del plugin junto a los agentes y el control de arranque avisa si los agentes han cambiado desde entonces.

**Pack `extras`** (no se instala por defecto): agentes muy específicos de España y de unas webs concretas (`comite-web-*`, `proteccion-datos-es`, `cumplimiento-financiero-es`, `normativa-electrica-rebt`, `copywriter-es-es`, `motion-engineer`). Si no están, `direccion` usa sustitutos genéricos del catálogo.

## El flujo

1. Instalas el plugin (requiere OpenCode 2 y un proveedor operativos).
2. Mandas tareas a Claude.
3. Claude redacta el prompt (`templates/prompt-tarea.md`) y el script de aceptación (`templates/aceptacion-ejemplo.ps1`) y los lanza con `scripts/oc-tarea.ps1` (modelo ultra por defecto; `-TiempoMax <s>`, por defecto 1800 en total, mata el proceso hijo y su árbol y sale con 124; `-TiempoSinSalida <s>`, por defecto 180, mata el hijo si pasa ese tiempo sin ninguna salida; `-Reintentos <n>`, por defecto 3 intentos con el mismo modelo, esperando 20 s y 60 s, solo si no hubo salida del agente; ante un error recuperable (429, 401, 5xx, timeout) pasa al siguiente modelo de la cadena; `-MaxReintentos429 <n>`, por defecto 3 (o la variable `OC_MAX_REINTENTOS_429`; 0 lo desactiva), corta los reintentos internos de OpenCode por 429 y pasa al siguiente modelo; `-Ligera` usa el modelo ligero y solo debe usarse si el usuario lo pide expresamente). La salida del agente se escribe en el registro en directo.
4. `direccion` reparte entre departamentos según el contexto.
5. Claude verifica con el script de aceptación: solo `ACEPTACION=OK` cuenta.

Reparto: tarea **simple** = un proyecto y menos de 3 archivos (un único ejecutor más script); **compuesta** = 2 o más proyectos o 3 o más archivos (Dirección reparte con subagentes: jefe del departamento, ramas, y valida un departamento distinto). Los `comite-*` son de **consulta**: debaten y votan, no ejecutan. Los `council-*` no están incluidos (ver `EXCLUIDOS.md`).

El registro de cada tarea va a `%LOCALAPPDATA%\capataz\registros` (en macOS/Linux, `~/.local/state/capataz/registros`), fuera de la carpeta del plugin, que cambia con cada actualización. La variable `CAPATAZ_DATOS` cambia la carpeta de datos (registros, cola y bucles) y `-Registros <ruta>`, solo la de registros.

## Ver el progreso en directo

`scripts/ver-tareas.ps1` muestra el registro de las tareas en tiempo real y resalta en color los cambios de modelo, los cortes 429 y los avisos. Con `-Log <archivo>` sigue una sola tarea y termina al acabar (pensado para una pestaña de terminal por tarea); sin `-Log` sigue siempre la tarea más reciente de `scripts/registros/` o `%LOCALAPPDATA%\capataz\registros` (o la carpeta de `-Registros <dir>`).

## Modelos y límites (v0.2.4)

Cadena de fallback (orden): `nvidia/nvidia/nemotron-3-ultra-550b-a55b` → `nvidia/nvidia/nemotron-3.5-super-vl-120b-a12b` → `nvidia/stepfun-ai/step-5-preview` → `nvidia/nvidia/nemotron-3.5-lightning-30b-a3b` → `opencode/deepseek-v4.1-flash-free` → `opencode/nemotron-3.5-super-vl-free` → `opencode/big-pickle`.

Límites medidos (2026-12-11): ultra y lightning, máx. 4 peticiones simultáneas; mantener cada modelo por debajo de 20 peticiones/min.

Reparto por agente (según posición en la cadena):
- Dirección y jefes D01, D05 y D15 = modelo actual de la cadena
- `OC_M_MEDIO` = modelo en índice max(2, índice_actual) → step-5 por defecto
- `OC_M_PRUEBAS` = modelo en índice max(1, índice_actual) → super-vl por defecto

El script detecta errores recuperables (429, 401, 500-504 con contexto; rate limit, quota, timeout, overloaded, usage limit, ECONNRESET, ECONNREFUSED) en las **últimas 40 líneas** del registro para evitar falsos positivos.

Simulaciones para pruebas: `OC_TAREA_SIMULAR_FALLO` (lista de modelos a simular fallo HTTP 429) y `OC_TAREA_SIMULAR_REINTENTOS`.

`-Modelo auto` usa el primer modelo principal con hueco libre en la cola (los principales son los de la cadena, menos los gratuitos `opencode/*`).

Si el modelo que falla ya había trabajado, el siguiente continúa la misma sesión de OpenCode, con todo el historial, y no empieza de cero.

### Otros modelos

Para usar otros proveedores, crea `capataz.json` en la carpeta de configuración de OpenCode (`~/.config/opencode`):

```json
{
  "modelos": ["anthropic/claude-sonnet-5-5", "openrouter/some/model"],
  "ligero": "anthropic/claude-haiku-5-5"
}
```

`modelos` es la cadena, en orden: el primero trabaja y los demás lo relevan si falla. Usa los nombres que muestra `opencode models`. `ligero` es opcional y solo se usa con `-Ligera`. **Los proveedores de pago te cobrarán cada tarea.**

Dirección y los jefes D01, D05 y D15 usan el modelo de la tarea; D08 y sus ramas, `OC_M_PRUEBAS`; el resto de subagentes, `OC_M_MEDIO` (en `opencode.json`, `"model": "{env:OC_M_MEDIO}"`).

## Cambios

- **0.9.0**:
  - Cualquier proveedor: la cadena de modelos se puede cambiar con `capataz.json`.
  - Al cambiar de modelo, el nuevo continúa la misma sesión de OpenCode en lugar de repetir la tarea.
  - Iniciar una sesión de Claude Code ya no llama a ningún modelo (podía retrasarla hasta 2 minutos). Esa comprobación se hace al lanzar una tarea.
  - Con OpenCode 1.x, el instalador dejaba OpenCode sin arrancar. Ahora se detecta y no se cambia nada.
  - El corte de reintentos no saltaba si el proveedor respondía «Too Many Requests» sin el número 429.
  - Registros, cola y bucles se guardan fuera de la carpeta del plugin: antes se perdían al actualizar. **Los de versiones anteriores no se mueven solos.**
  - El aviso para reinstalar los agentes solo sale si han cambiado, no con cada versión del plugin.
  - `-TiempoAceptacion` (1800 s por defecto) corta una aceptación colgada.
  - `tools/prueba-opencode-real.ps1`: prueba completa con el OpenCode instalado y un proveedor falso.
- **0.8.0**: corrección de fallos, con pruebas automáticas (`tools/prueba-scripts.ps1`).
  - Respaldos: cada tarea tiene su carpeta (`_respaldo-borrados\<fecha_hora>\`); antes, la segunda tarea del día pisaba la copia buena de la primera. Se puede respaldar el proyecto entero con `.` y se rechazan las carpetas que contienen el proyecto, cuya copia no acababa nunca.
  - Con OpenCode instalado por npm, el agente solo recibía la primera línea del prompt.
  - Una aceptación correcta se daba por fallida en PowerShell 5.1 si algún programa escribía en stderr.
  - El instalador estropeaba los acentos de `opencode.json` en PowerShell 5.1. Si no puede leer ese archivo, ahora avisa y no cambia nada.
  - La configuración de una instalación nueva ya no incluye servidores MCP, rutas ni claves de relleno.
  - El control de arranque comprueba primero lo local, sin gastar llamadas, y distingue la conexión rechazada de la saturación.
  - El visor espera al resultado de la aceptación y se cierra también cuando la tarea falla.
  - `oc-bucle.ps1`: `PAUSA` dejaba de pausar a los 36 segundos; `-MinutosRonda` y `-MinutosSinSalida` no tenían efecto por encima de 30 y 3 minutos; un `PARAR` antiguo terminaba el bucle siguiente nada más empezar.
- **0.7.0**: el plugin pasa a llamarse `capataz` (antes `empresa-orquestador`). Cambian el nombre de instalación, la carpeta de registros y la marca de versión de los agentes; la funcionalidad es la misma.
- **0.6.0**: nueva skill `generar-shorts`: método para producir vídeos cortos verticales con voz local (Chatterbox), Remotion y control de calidad automático. No incluye los scripts de vídeo, la plantilla ni los modelos.
- **0.5.0**: filtro por departamento: `direccion` solo lanza jefes y comités, y cada jefe solo sus ramas, otros jefes y comités (permisos `subagent` en `opencode.json`). Los comités siguen viendo todo el catálogo.
- **0.4.0**: los especialistas (catálogo y extras) no pueden lanzar subagentes (permiso `subagent` denegado en `opencode.json`); los agentes de reserva no se instalan por defecto (`-ConReserva`); el instalador fusiona el bloque `agents` en el `opencode.json` existente y guarda la versión; el control de arranque avisa si los agentes instalados están desactualizados; nuevo `secrets-credential-hygiene-engineer`.
- **0.3.0**: soporte de macOS y Linux con PowerShell 7 (`scripts/comun.ps1`); agentes personales al pack opcional `extras` (`-ConExtras`); README en inglés.
- **0.2.6**: la prueba de aceptación vuelve a pasar (agentes siempre en LF; recuento real de 321 agentes).
- **0.2.5**: monitor de tareas en directo (`scripts/ver-tareas.ps1`), una pestaña por tarea.
- **0.2.4**: cadena de fallback de modelos; corte de reintentos 429 (`-MaxReintentos429`); reparto de modelos por agente; salida en directo en el registro; el control de arranque ya no bloquea si ultra está saturado; puertas de comité y lecciones en Dirección, jefes y comités.
- **0.2.3**: automejora (Dirección y jefes leen lecciones aprobadas y proponen nuevas).

## Limitaciones honestas

- Control **blando**: un plugin no puede impedir su instalación y se pueden desactivar los hooks; el lanzador `oc-tarea.ps1` sí se niega a funcionar sin los requisitos.
- Con modelos reales solo se ha usado en Windows. En macOS y Linux (PowerShell 7) los scripts pasan las pruebas automáticas, que usan un OpenCode falso.
- El reparto Dirección -> departamentos se ha probado con una tarea compuesta pequeña (dos proyectos; el registro mostró llamadas a jefe-d05, jefe-d11 y jefe-d08), no con tareas grandes.
- Si se mata una tarea por silencio mientras ejecuta un comando, ese comando puede terminar en segundo plano (se observó con una versión anterior de OpenCode). Redacta tareas idempotentes.
- Al lanzar una tarea se prueban los modelos principales en orden (30 s como máximo cada uno) y basta con que responda uno. Una clave inválida (401) sigue bloqueando. No se puede garantizar la disponibilidad de la capa gratuita de NVIDIA; al llegar a los modelos `opencode/*` el registro avisa con `AVISO TITULAR`.
- El corte de reintentos, el relevo entre modelos y el reparto por agente se han probado con OpenCode 2.5 y un proveedor falso, todavía no con un 429 real en una tarea grande.
- Solo se comprueba que un modelo responde, no que sea gratuito (depende de tu cuenta).
- El coste de contexto de los 322 agentes ya no aplica en Claude, porque no se cargan allí.

## Licencia (resumen)

MIT. El catálogo deriva en gran parte de [msitarzewski/agency-agents](https://github.com/msitarzewski/agency-agents) (MIT); ver `THIRD-PARTY-NOTICES.md` en la raíz del repositorio y `opencode/agents/catalogo/LICENSE-agency-agents.txt`.
## Estructura del repositorio

- `.claude-plugin/marketplace.json`: marketplace `capataz` con un único plugin.
- `plugins/capataz/`: el plugin (skill, hook de control, scripts, plantillas y agentes de OpenCode). Nada referencia rutas fuera de esta carpeta.
- `docs/estructura.md`: mapa Dirección > jefes > ramas > agentes.
- `tools/`: `aceptacion-plugin.ps1` (comprobaciones del repositorio; exit 0 solo si todo pasa), `prueba-gate.ps1`, `prueba-scripts.ps1` (scripts con un OpenCode falso, sin gastar modelos; necesita Node.js), `prueba-opencode-real.ps1` (OpenCode instalado con un proveedor falso), `convertir-agentes.mjs`.

## Mantenimiento

Los agentes de `plugins/capataz/opencode/agents/` se editan directamente. `tools/convertir-agentes.mjs` normaliza el frontmatter (name, description, mode) de un directorio de agentes; el paso de limpieza de datos privados del autor no se publica. Antes de aceptar cambios, ejecuta `powershell -NoProfile -ExecutionPolicy Bypass -File tools/aceptacion-plugin.ps1` (debe dar `ACEPTACION=OK`).

Nota: `convertir-agentes.mjs` viene de la versión previa del repositorio; sus rutas por defecto apuntan a ese diseño y habrá que adaptarlas (la salida de agentes ahora va a `plugins/capataz/opencode/agents/{nucleo,catalogo}`).

Avisos y terceros: ver `THIRD-PARTY-NOTICES.md` y `EXCLUIDOS.md`. Licencia MIT (`LICENSE`).