# oc-bucle.ps1 - Bucle de analisis de seguridad de larga duracion con OpenCode (PowerShell 5.1, fichero solo ASCII).
# Ejecuta RONDAS secuenciales y acotadas en el tiempo de oc-tarea.ps1, cada una con un enfoque distinto de seguridad.
# Nunca se queda colgado: cada ronda tiene tiempo maximo y vigilante de silencio (mata el arbol de procesos); si una ronda
# se cuelga o falla, se registra y se pasa a la siguiente.
# EL BUCLE NO SE CIERRA SOLO: solo termina cuando el usuario lo ordena desde Claude Code (Claude crea el archivo PARAR).
# Ni el plazo, ni las pasadas, ni la falta de novedades ni los fallos lo terminan: en esos casos baja el ritmo o espera.
# Cuando recibe PARAR escribe FIN.json y VERIFICAR-OPUS.md; solo entonces Claude lanza la verificacion con Opus.
# Uso:
#   powershell -NoProfile -ExecutionPolicy Bypass -File oc-bucle.ps1 -Nombre mi-web -Proyecto "<carpeta del proyecto>" [-HorasMax 10]
#     [-MinutosRonda 40] [-MinutosSinSalida 12] [-Modelo proveedor/modelo]
#     [-MaxFallosSeguidos 3] [-MaxRondasSinNovedad 6] [-Enfoques <archivo con un enfoque por linea>]
#   -HorasMax (0 = sin limite): al llegar, NO termina: deja de lanzar rondas y espera la orden del usuario (estado 'esperando orden').
#   Con -MaxFallosSeguidos fallos seguidos o -MaxRondasSinNovedad rondas sin novedades baja el ritmo (espera 15 min entre rondas).
# Control: crear el archivo PAUSA en la carpeta del bucle lo pausa; borrarlo lo reanuda. Crear el archivo PARAR lo detiene
#   limpiamente tras la ronda en curso (o ya, si se mata la ronda). Estado en <datos>\bucles\<Nombre>\, con <datos> = Obtener-DirDatos de comun.ps1 (estado.json, latido.txt,
#   bucle.log, hallazgos.md, ronda-N.out).
param(
  [Parameter(Mandatory)] [string]$Nombre,
  [Parameter(Mandatory)] [string]$Proyecto,
  [double]$HorasMax = 0,
  [int]$MinutosRonda = 40,
  [int]$MinutosSinSalida = 12,
  [string]$Modelo = "",
  [int]$MaxFallosSeguidos = 3,
  [int]$MaxRondasSinNovedad = 6,
  [string]$Enfoques = ""
)
$ErrorActionPreference = "Stop"
if ($env:OC_TAREA_NIVEL) { Write-Host "[oc-bucle] RECHAZADO: no se puede lanzar un bucle desde dentro de una tarea de OpenCode."; exit 3 }
if (-not (Test-Path -LiteralPath $Proyecto)) { throw "No existe el proyecto $Proyecto" }
$Proyecto = (Resolve-Path -LiteralPath $Proyecto).Path.TrimEnd('\', '/')
. (Join-Path $PSScriptRoot 'comun.ps1')
$ocTarea = Join-Path $PSScriptRoot "oc-tarea.ps1"
if (-not (Test-Path -LiteralPath $ocTarea)) { throw "Falta oc-tarea.ps1 junto a este script" }

$dir = Join-Path (Join-Path (Obtener-DirDatos) "bucles") (($Nombre -replace '[^A-Za-z0-9._-]', '_'))
New-Item -ItemType Directory -Force $dir | Out-Null
$logB = Join-Path $dir "bucle.log"
$hall = Join-Path $dir "hallazgos.md"
$estadoF = Join-Path $dir "estado.json"
$latido = Join-Path $dir "latido.txt"
if (-not (Test-Path -LiteralPath $hall)) {
  Set-Content -LiteralPath $hall -Encoding utf8 -Value ("# Hallazgos de seguridad - " + $Nombre + "`r`nFormato: cada hallazgo empieza por una linea '### VULN-NNN | titulo | severidad | archivo:linea | estado: sin verificar'.`r`n")
}
function Log([string]$m) { $l = "[{0}] {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $m; Write-Host $l; Add-Content -LiteralPath $logB -Value $l -Encoding utf8 }
function Latido { Set-Content -LiteralPath $latido -Value (Get-Date -Format "o") -Encoding ascii }
function Contar-Hallazgos { @(Select-String -LiteralPath $hall -Pattern '^### VULN-' -ErrorAction SilentlyContinue).Count }
function Hay-Parar { return (Test-Path -LiteralPath (Join-Path $dir "PARAR")) }
function Matar-Arbol([int]$procId) { Detener-Arbol $procId }

# Evitar que Windows suspenda el equipo durante el bucle (solo Windows).
if ($script:EsWindows) { try {
  Add-Type -Namespace OcB -Name Pw -MemberDefinition '[System.Runtime.InteropServices.DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint f);' -ErrorAction Stop
  [void][OcB.Pw]::SetThreadExecutionState([uint32]2147483649)
} catch { } }

# Enfoques de la ronda (rotan; una pasada = todos).
$lista = @(
  "Cabeceras de seguridad y CSP: _headers, Content-Security-Policy, HSTS, X-Frame-Options, Referrer-Policy, Permissions-Policy; reglas duplicadas, directivas laxas (unsafe-inline/unsafe-eval), cache de rutas sensibles",
  "Inyeccion en el cliente (XSS): innerHTML/outerHTML/insertAdjacentHTML/document.write/eval/new Function, dangerouslySetInnerHTML, plantillas con datos no escapados, uso de location/hash/search sin sanear, open redirects",
  "Autenticacion, sesion y control de acceso: cookies (HttpOnly/Secure/SameSite), tokens en localStorage, gates y middleware, comprobacion de Cloudflare Access (Cf-Access-Jwt-Assertion) en el origen, rutas que lo esquivan",
  "Funciones de servidor / API (functions/, workers/): validacion de entrada, autorizacion por endpoint, metodos HTTP permitidos, CORS, errores que filtran informacion, inyeccion en consultas, SSRF, limites de tamano y de frecuencia",
  "Secretos y datos sensibles expuestos: claves, tokens, contrasenas, cadenas de conexion en codigo, historial, builds (dist), mapas de fuentes, logs, PROGRESO.md y documentos publicados; metadatos personales",
  "Dependencias y cadena de suministro: package.json y lockfile, versiones con CVE conocidos (npm audit si hay red), scripts de instalacion, dependencias abandonadas, integridad de recursos externos (SRI), CDNs",
  "Service worker, cache y PWA: alcance del SW, que se cachea (respuestas autenticadas, /api/), envenenamiento de cache, manifest, actualizacion y rollback, almacenamiento local (localStorage/IndexedDB) con datos sensibles",
  "Base de datos y Supabase/Redis/KV: politicas RLS, funciones RPC, permisos de la clave anon, migraciones, exposicion de tablas, validaciones en servidor frente a cliente, bindings de KV",
  "Despliegue y configuracion de Cloudflare Pages/Workers: wrangler.toml, variables, rutas, bypass de Access, previews publicos (*.pages.dev), cabeceras _redirects, Functions publicas no previstas",
  "Privacidad y cumplimiento tecnico: cookies y almacenamiento no esencial, terceros, fuentes externas, formularios y datos personales, avisos legales coherentes con lo que hace el codigo (RGPD/LSSI)",
  "Logica de negocio y abuso: condiciones de carrera, doble envio, manipulacion de precios o cantidades en cliente, escalada de privilegios entre roles (jefe/empleado/lector), enumeracion de identificadores",
  "Robustez del frontend: manejo de errores que filtra informacion, depuracion activa en produccion, rutas de administracion olvidadas, archivos de prueba o backups publicados (.map, .bak, test_output, docs internos) en la carpeta publica",
  "Subida y manejo de archivos / PDFs / documentos y generacion de contenido: validacion de tipo y tamano, nombres de archivo, inyeccion en PDF/CSV (formulas), almacenamiento y permisos",
  "Revision transversal de lo ya encontrado: busca cadenas de vulnerabilidades (varias de baja severidad que juntas son graves), falsos positivos y huecos que las rondas anteriores no cubrieron"
)
if ($Enfoques -and (Test-Path -LiteralPath $Enfoques)) { $lista = @(Get-Content -LiteralPath $Enfoques -Encoding utf8 | Where-Object { $_.Trim() }) }

# Un PARAR de una ejecucion anterior terminaria este bucle nada mas empezar.
if (Hay-Parar) { Remove-Item -LiteralPath (Join-Path $dir "PARAR") -Force; Log "Retirado un archivo PARAR de una ejecucion anterior" }

Log "Carpeta del bucle (PAUSA, PARAR, hallazgos.md): $dir"
$inicio = Get-Date
$limite = $inicio.AddHours([Math]::Max($HorasMax, 0.01))
$ronda = 0; $fallosSeg = 0; $sinNovedad = 0; $motivo = ""
Log ("INICIO bucle '{0}' proyecto={1} horasMax={2} minRonda={3} silencio={4} modelo={5} sinLimiteDeRondas" -f $Nombre, $Proyecto, $HorasMax, $MinutosRonda, $MinutosSinSalida, $Modelo)

while ($true) {
  Latido
  if (Test-Path -LiteralPath (Join-Path $dir "PARAR")) { $motivo = "parado por el usuario (archivo PARAR)"; break }
  # Sin -HorasMax no hay plazo: la pausa dura hasta que se borre PAUSA o se cree PARAR.
  while ((Test-Path -LiteralPath (Join-Path $dir "PAUSA")) -and -not (Hay-Parar) -and -not ($HorasMax -gt 0 -and (Get-Date) -ge $limite)) { Latido; Start-Sleep -Seconds 5 }
  if (Hay-Parar) { continue }
  # Nada de esto termina el bucle: solo PARAR. Se baja el ritmo o se espera la orden del usuario.
  if ($HorasMax -gt 0 -and (Get-Date) -ge $limite) {
    Log "PLAZO de $HorasMax h alcanzado: no lanzo mas rondas; espero la orden del usuario (archivo PARAR)"
    while (-not (Test-Path -LiteralPath (Join-Path $dir "PARAR"))) { Latido; Start-Sleep -Seconds 30 }
    $motivo = "parado por el usuario tras el plazo (archivo PARAR)"; break
  }
  if ($fallosSeg -ge $MaxFallosSeguidos -or $sinNovedad -ge $MaxRondasSinNovedad) {
    Log ("Ritmo reducido (fallosSeguidos={0}, sinNovedad={1}): espero 15 min antes de la siguiente ronda" -f $fallosSeg, $sinNovedad)
    $espera = Get-Date
    while (((Get-Date) - $espera).TotalMinutes -lt 15 -and -not (Test-Path -LiteralPath (Join-Path $dir "PARAR"))) { Latido; Start-Sleep -Seconds 20 }
    if (Test-Path -LiteralPath (Join-Path $dir "PARAR")) { continue }
  }

  $enfoque = $lista[$ronda % $lista.Count]
  $ronda++
  $minTope = $MinutosRonda
  if ($HorasMax -gt 0) { $minTope = [Math]::Min($MinutosRonda, [Math]::Max(5, [Math]::Floor(($limite - (Get-Date)).TotalMinutes))) }
  $antes = Contar-Hallazgos
  $titulosPrevios = (@(Select-String -LiteralPath $hall -Pattern '^### VULN-' -ErrorAction SilentlyContinue | ForEach-Object { $_.Line }) | Select-Object -Last 60) -join "`r`n"
  $promptF = Join-Path $dir ("ronda-{0}-prompt.md" -f $ronda)
  $txt = @"
# Ronda $ronda de analisis de vulnerabilidades (bucle '$Nombre')

Proyecto: $Proyecto (sitio propio del titular, tras Cloudflare Access). Eres Direccion: NO hagas el trabajo tu: reparte con subagentes (jefe-d09-seguridad, jefe-d05-ingenieria, jefe-d06-infraestructura, jefe-d10-legal segun el enfoque), EN PARALELO por archivo cuando no se pisen, y varias instancias del mismo agente si son archivos distintos. NO lances oc-tarea.ps1 ni opencode run.

## Enfoque de esta ronda
$enfoque

## Reglas (obligatorias)
- SOLO LECTURA sobre el proyecto: no modifiques, crees ni borres NADA dentro de $Proyecto. Solo analisis de codigo y de configuracion y comprobaciones locales no destructivas.
- Prohibido atacar produccion: nada de fuerza bruta, DoS, escaneos agresivos, exploits contra los dominios ni tocar Access/DNS/secretos. No imprimas valores de secretos: si encuentras uno, cita solo archivo:linea y el tipo.
- Nada que toque dinero (pagos, trading real, cripto real).
- Tienes un maximo de $minTope minutos. Termina antes si agotas el enfoque. No te quedes esperando procesos en segundo plano: al acabar escribe el resultado y finaliza.

## Donde escribir
Anade los hallazgos NUEVOS al final de $hall (usa Add-Content o escribe al final; no borres lo existente). Un hallazgo por bloque:
### VULN-NNN | titulo corto | severidad (critica/alta/media/baja/info) | archivo:linea | estado: sin verificar
- Evidencia: fragmento minimo o descripcion exacta (sin secretos).
- Impacto y escenario de explotacion realista.
- Recomendacion concreta.
Numera VULN-NNN continuando desde el ultimo existente. NO repitas hallazgos ya listados (titulos recientes abajo). Si no hay nada nuevo, no anadas nada.

Hallazgos ya registrados (ultimos):
$titulosPrevios

## Informe final de la ronda (max. 8 lineas)
Que revisaste, cuantos hallazgos nuevos (IDs), que quedo sin revisar.
"@
  Set-Content -LiteralPath $promptF -Value $txt -Encoding utf8
  $outF = Join-Path $dir ("ronda-{0}.out" -f $ronda)
  $errF = Join-Path $dir ("ronda-{0}.err" -f $ronda)
  Log ("RONDA {0} enfoque='{1}' tope={2} min" -f $ronda, ($enfoque.Substring(0, [Math]::Min(60, $enfoque.Length))), $minTope)
  $argl = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -Proyecto "{1}" -Prompt "{2}" -Titulo "bucle-{3}-r{4}" -TiempoMax {5} -TiempoSinSalida {6}' -f $ocTarea, $Proyecto, $promptF, ($Nombre -replace '[^A-Za-z0-9._-]', '_'), $ronda, [int]($minTope * 60), ($MinutosSinSalida * 60)
  if ($Modelo) { $argl += ' -Modelo "' + $Modelo + '"' }
  $opcVentana = @{}; if ($script:EsWindows) { $opcVentana.WindowStyle = "Hidden" }
  $p = Start-Process -FilePath (Obtener-PsExe) -ArgumentList $argl -PassThru @opcVentana -RedirectStandardOutput $outF -RedirectStandardError $errF
  $null = $p.Handle   # sin esto, PowerShell 5.1 no devuelve ExitCode al terminar
  $t0 = Get-Date; $ultimoTam = -1; $ultimoCambio = Get-Date; $estadoR = "ok"
  while (-not $p.HasExited) {
    Start-Sleep -Seconds 15
    Latido
    $tam = 0; foreach ($f in @($outF, $errF)) { if (Test-Path -LiteralPath $f) { $tam += (Get-Item -LiteralPath $f).Length } }
    if ($tam -ne $ultimoTam) { $ultimoTam = $tam; $ultimoCambio = Get-Date }
    if (((Get-Date) - $t0).TotalMinutes -gt $minTope) { $estadoR = "tiempo agotado"; Matar-Arbol $p.Id; break }
    if (((Get-Date) - $ultimoCambio).TotalMinutes -gt $MinutosSinSalida) { $estadoR = "sin salida $MinutosSinSalida min (colgada)"; Matar-Arbol $p.Id; break }
    if (Test-Path -LiteralPath (Join-Path $dir "PARAR")) { $estadoR = "PARAR"; Matar-Arbol $p.Id; break }
  }
  if ($p.HasExited) { try { $codigo = $p.ExitCode } catch { $codigo = -1 } } else { $codigo = -9 }
  # Tras matar, limpiar cualquier opencode-cli huerfano de ESTA ronda (titulo bucle-<nombre>-rN).
  try {
    Detener-ProcesosConPatron ("bucle-" + ($Nombre -replace '[^A-Za-z0-9._-]', '_') + "-r" + $ronda)
  } catch { }
  $despues = Contar-Hallazgos
  $nuevos = $despues - $antes
  $salidaTexto = ""; if (Test-Path -LiteralPath $outF) { $salidaTexto = Get-Content -LiteralPath $outF -Raw -ErrorAction SilentlyContinue }
  $terminoBien = ($estadoR -eq "ok" -and $codigo -eq 0) -or ($salidaTexto -match 'salida=0')
  if ($estadoR -eq "PARAR") { $motivo = "parado por el usuario (archivo PARAR)"; Log ("RONDA {0} interrumpida por PARAR" -f $ronda); break }
  # Una ronda que se cuelga pero produjo hallazgos o termino su informe cuenta como util.
  if ($terminoBien -or $nuevos -gt 0) { $fallosSeg = 0 } else { $fallosSeg++ }
  if ($nuevos -gt 0) { $sinNovedad = 0 } else { $sinNovedad++ }
  Log ("RONDA {0} fin: estado='{1}' exit={2} nuevos={3} totalHallazgos={4} fallosSeguidos={5} sinNovedad={6} duracion={7:N1} min" -f $ronda, $estadoR, $codigo, $nuevos, $despues, $fallosSeg, $sinNovedad, ((Get-Date) - $t0).TotalMinutes)
  $est = @{ nombre = $Nombre; proyecto = $Proyecto; ronda = $ronda; hallazgos = $despues; fallosSeguidos = $fallosSeg; sinNovedad = $sinNovedad; inicio = $inicio.ToString("o"); limite = $limite.ToString("o"); ultimaActualizacion = (Get-Date).ToString("o"); estado = "en marcha" }
  ($est | ConvertTo-Json) | Set-Content -LiteralPath $estadoF -Encoding utf8
}

$fin = Get-Date
$res = @{ nombre = $Nombre; proyecto = $Proyecto; motivo = $motivo; rondas = $ronda; hallazgos = (Contar-Hallazgos); inicio = $inicio.ToString("o"); fin = $fin.ToString("o"); horas = [Math]::Round(($fin - $inicio).TotalHours, 2); hallazgosArchivo = $hall }
($res | ConvertTo-Json) | Set-Content -LiteralPath (Join-Path $dir "FIN.json") -Encoding utf8
$ver = @"
# Verificar con Claude Opus: bucle '$Nombre'
Motivo de fin: $motivo. Rondas: $ronda. Hallazgos: $(Contar-Hallazgos). Duracion: $([Math]::Round(($fin - $inicio).TotalHours, 2)) h.
Archivo de hallazgos: $hall
Proyecto analizado: $Proyecto
Que debe hacer Opus (solo lectura, sin atacar produccion): para cada hallazgo, abrir el archivo:linea citado y confirmar si es REAL, FALSO POSITIVO o EXAGERADO; ajustar la severidad; anotar el veredicto al lado de cada VULN. Descartar lo que no se pueda reproducir en el codigo. Al final, resumen priorizado y lista de arreglos.
"@
Set-Content -LiteralPath (Join-Path $dir "VERIFICAR-OPUS.md") -Value $ver -Encoding utf8
Log ("FIN bucle '{0}': {1}. rondas={2} hallazgos={3}" -f $Nombre, $motivo, $ronda, (Contar-Hallazgos))
try { [void][OcB.Pw]::SetThreadExecutionState([uint32]2147483648) } catch { }
exit 0
