# oc-tarea.ps1 - Lanza una tarea en OpenCode sin interfaz y guarda el registro (PowerShell 5.1; fichero solo ASCII).
# Uso:
#   .\oc-tarea.ps1 -Proyecto <carpeta> -Prompt <prompt.md> [-Titulo x] [-Agente direccion] [-Modelo proveedor/modelo|auto] [-Ligera]
#                  [-Respaldar ruta1,ruta2] [-Aceptacion <script.ps1>] [-TiempoAceptacion 1800] [-TiempoMax 1800]
#                  [-TiempoSinSalida 180] [-Reintentos 3] [-MaxReintentos429 3] [-Registros <carpeta>]
# Requisitos: OpenCode instalado, un proveedor de modelos operativo y agentes instalados en OpenCode. Antes de nada se ejecuta
#   gate-opencode.ps1 -Modo tarea; si bloquea, este script se niega a lanzar (exit 1).
# Modelos: la cadena por defecto es de NVIDIA. Para usar otros proveedores, <config de OpenCode>/capataz.json (ver Obtener-Modelos
#   en comun.ps1): { "modelos": ["proveedor/modelo", ...], "ligero": "proveedor/modelo" }.
# -Modelo: por defecto el primero de la cadena. "auto" usa el primero de los principales que tenga hueco libre en la cola.
# -Ligera: usa el modelo ligero. Solo si el usuario lo pide expresamente.
# -TiempoMax: segundos maximos TOTALES, reintentos, esperas y cambios de modelo incluidos (por defecto 1800). Si se supera, se mata SOLO el
#   proceso hijo lanzado por este script y todo su arbol (taskkill /T /F en Windows; Kill de arbol en macOS/Linux), se escribe "[oc-tarea] TIEMPO AGOTADO" en el registro y se sale
#   con exit 124.
# -TiempoSinSalida: segundos (por defecto 180) sin NINGUNA salida nueva del hijo (stdout/stderr). Si se supera se mata SOLO ese
#   hijo y su arbol y el intento cuenta como "sin respuesta del proveedor" (cola del proveedor).
# -Reintentos: intentos en TOTAL con el MISMO modelo (por defecto 3), con espera de 20 s tras el 1.o y 60 s tras los siguientes. Se reintenta
#   con el mismo modelo solo si el intento acabo por silencio o con 'queue max_wait_ms' / 'retrying (attempt' Y no produjo salida real
#   del agente (si hubo acciones ya ejecutadas, no se repite). Nunca se reintenta tras 401, errores de modelo, fallo de
#   aceptacion ni exit != 0 con salida real. Agotados: exit 125 (NO COMPLETO).
# -MaxReintentos429: reintentos internos (429, 5xx, red) que hace OpenCode antes de cortar (por defecto 3; env OC_MAX_REINTENTOS_429; 0 = desactivado).
#   OpenCode NO sale ante un 429: reintenta el solo y escribe lineas "! retrying (attempt N): <motivo>" con prefijo ANSI. El motivo lo
#   pone el proveedor ("Provider request failed with HTTP 429", "Too Many Requests"...), asi que no se mira. Al alcanzar el limite se mata SOLO el arbol del hijo lanzado por este script y se pasa al siguiente modelo de la cadena.
# -Cadena de fallback (en el orden de la cadena de modelos). Si el intento acaba
#   con exit != 0 y un error recuperable (429, 401, 5xx, timeout, rate limit...) en las ULTIMAS 40 lineas, se baja un modelo de la cadena.
#   Al llegar a un modelo "opencode/*" se avisa en el registro de que los principales han caido. Con fallo no recuperable no se cambia de modelo.
# -Continuacion: si el modelo que falla ya habia trabajado, el siguiente continua LA MISMA sesion de OpenCode (--session), con todo el
#   historial, y no repite lo hecho. Si OpenCode no lo admite, se le avisa de que revise lo ya hecho antes de seguir.
# -Reparto por agente: en cada intento se fijan OC_M_MEDIO y OC_M_PRUEBAS segun la posicion del modelo en la cadena (los subagentes leen
#   "model": "{env:OC_M_MEDIO}" / "{env:OC_M_PRUEBAS}" de opencode.json); queda una linea "[oc-tarea] reparto:" en el registro.
# -Simulaciones sin gastar modelos: OC_TAREA_SIMULAR_FALLO=<modelo[,modelo...]> falla esa tarea con un 429 simulado;
#   OC_TAREA_SIMULAR_REINTENTOS=<modelo...]> lanza un hijo que imprime los reintentos 429 reales de OpenCode, para probar el corte.
# -Respaldar: rutas (ficheros o carpetas, absolutas o relativas a -Proyecto) que la tarea va a tocar. Antes de lanzar se
#   copian a <Proyecto>\_respaldo-borrados\<yyyy-MM-dd_HHmmss>\<ruta relativa>: una carpeta por tarea, nunca se pisa una copia
#   anterior. Con "." se copia el proyecto entero menos _respaldo-borrados y node_modules. Si una copia falla, se aborta.
# -Aceptacion: script .ps1 que se ejecuta FUERA de OpenCode tras la tarea con -Proyecto <Proyecto>. Solo ACEPTACION=OK
#   cuenta como COMPLETO. Si la aceptacion falla, exit 1 aunque opencode devuelva 0.
# -TiempoAceptacion: segundos maximos de la aceptacion (por defecto 1800; 0 = sin limite). Si se superan, cuenta como FALLIDA.
# -Registros: carpeta del registro (.log). Por defecto <datos>\registros, con <datos> = CAPATAZ_DATOS o %LOCALAPPDATA%\capataz
#   (fuera de Windows, ~/.local/state/capataz).
param(
  [Parameter(Mandatory)] [string]$Proyecto,
  [Parameter(Mandatory)] [string]$Prompt,
  [string]$Agente = "direccion",
  [string]$Modelo = "",
  [switch]$Ligera,
  [string]$Titulo = "tarea-claude",
  [string[]]$Respaldar = @(),
  [string]$Aceptacion = "",
  [int]$TiempoAceptacion = 1800,
  [int]$TiempoMax = 1800,
  [int]$TiempoSinSalida = 180,
  [int]$Reintentos = 3,
  [int]$MaxReintentos429 = 3,
  [string]$Registros = ""
)
$ErrorActionPreference = "Stop"

# --- Guardia anti-bucle: una tarea lanzada por otra tarea NO puede lanzar mas tareas con este script ---
# (Un agente de OpenCode que llamaba a oc-tarea.ps1 creaba otra "direccion" que llamaba otra vez: bucle de decenas de procesos.)
# Los agentes deben repartir el trabajo con subagentes (herramienta subagent), no con oc-tarea.ps1.
# La variable OC_TAREA_NIVEL solo se pasa al proceso hijo (OpenCode); este proceso no la fija.
# Excepcion explicita del usuario: variable de entorno OC_PERMITIR_ANIDADA=1.
if ($env:OC_TAREA_NIVEL -and $env:OC_PERMITIR_ANIDADA -ne "1") {
  Write-Host "[oc-tarea] RECHAZADO: llamada anidada (nivel $($env:OC_TAREA_NIVEL)). Una tarea de OpenCode no debe lanzar otras con oc-tarea.ps1: usa subagentes. Si lo necesitas, el usuario puede fijar OC_PERMITIR_ANIDADA=1."
  exit 3
}
# Tope global de seguridad: no mas de 12 lanzadores a la vez en esta maquina.
. (Join-Path $PSScriptRoot 'comun.ps1')
$activos = Contar-Procesos 'oc-tarea.ps1'
if ($activos -gt 12) {
  Write-Host "[oc-tarea] RECHAZADO: demasiados lanzadores activos ($activos). Posible bucle; espera o revisa los procesos."
  exit 4
}

# --- 1. Modelos ---
try { $modelos = Obtener-Modelos } catch { Write-Host "[oc-tarea] ABORTADO: $($_.Exception.Message)"; exit 2 }
if ($Ligera) { $Modelo = $modelos.Ligero }
if (-not $Modelo) { $Modelo = $modelos.Cadena[0] }
if ($Modelo -ne "auto" -and -not (Es-Modelo $Modelo)) {
  Write-Host "[oc-tarea] ABORTADO: -Modelo debe tener el formato proveedor/modelo, o ser 'auto'. Recibido: '$Modelo'"
  exit 2
}
# Corte de reintentos 429: parametro explicito > variable de entorno > 3. Con 0 se desactiva el corte.
if (-not $PSBoundParameters.ContainsKey('MaxReintentos429')) {
  if ($env:OC_MAX_REINTENTOS_429) { $MaxReintentos429 = [int]$env:OC_MAX_REINTENTOS_429 } else { $MaxReintentos429 = 3 }
}

function Ejecutar-Script([string[]]$Argumentos, [int]$Segundos = 0) {
  $linea = (@('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File') + $Argumentos | ForEach-Object { Citar-Arg $_ }) -join ' '
  return (Ejecutar-Corto (Obtener-PsExe) $linea $Segundos)
}

# --- 2. Control de requisitos (OpenCode + proveedor + agentes instalados) ---
$gate = Join-Path $PSScriptRoot "gate-opencode.ps1"
if (-not (Test-Path -LiteralPath $gate)) { Write-Host "[oc-tarea] ABORTADO: falta gate-opencode.ps1 junto a este script"; exit 1 }
$argsGate = @($gate, "-Modo", "tarea")
if ($Modelo -ne "auto") { $argsGate += @("-Modelo", $Modelo) }
$salidaGate = (Ejecutar-Script $argsGate 600).Salida
if ($salidaGate -match "BLOQUEO") {
  $motivo = $salidaGate
  try { $motivo = [string]((($salidaGate | ConvertFrom-Json).hookSpecificOutput).additionalContext) } catch { }
  Write-Host "[oc-tarea] ABORTADO por el control de requisitos: $motivo"
  exit 1
}

# --- 3. Localizar OpenCode, powershell, proyecto y prompt ---
$oc = Buscar-OpenCodeCli
if (-not $oc) { throw "No encuentro el CLI de OpenCode (opencode)" }
$psExe = Obtener-PsExe
if (-not (Test-Path -LiteralPath $Proyecto)) { throw "No existe el proyecto $Proyecto" }
$sep = [IO.Path]::DirectorySeparatorChar
$Proyecto = (Resolve-Path -LiteralPath $Proyecto).Path.TrimEnd('\', '/')
if (-not (Test-Path -LiteralPath $Prompt)) { throw "No existe el prompt $Prompt" }
$promptAbs = (Resolve-Path -LiteralPath $Prompt).Path
$texto = Get-Content -Raw -Encoding UTF8 -LiteralPath $promptAbs
if ($Aceptacion -and -not (Test-Path -LiteralPath $Aceptacion)) { throw "No existe el script de aceptacion $Aceptacion" }

# --- 4. Respaldo previo (antes de lanzar opencode) ---
function Nueva-CarpetaRespaldo([string]$Raiz) {
  # Carpeta nueva por tarea. Sin -Force, New-Item falla si ya existe: dos tareas en el mismo segundo no la comparten.
  New-Item -ItemType Directory -Force $Raiz | Out-Null
  $base = Get-Date -Format "yyyy-MM-dd_HHmmss"
  for ($i = 1; $i -le 50; $i++) {
    $d = Join-Path $Raiz $(if ($i -eq 1) { $base } else { "$base-$i" })
    try { New-Item -ItemType Directory $d -ErrorAction Stop | Out-Null; return $d } catch { if (-not (Test-Path -LiteralPath $d)) { throw } }
  }
  throw "no se pudo crear una carpeta de respaldo nueva en $Raiz"
}
function Copiar-Respaldo([string]$Origen, [string]$Destino, [string[]]$Excluir = @()) {
  # Una carpeta se copia por contenido: Copy-Item la anidaria (src\src) si el destino ya existe.
  if (-not (Test-Path -LiteralPath $Origen -PathType Container)) { Copy-Item -LiteralPath $Origen -Destination $Destino -Force -ErrorAction Stop; return }
  New-Item -ItemType Directory -Force $Destino | Out-Null
  Get-ChildItem -LiteralPath $Origen -Force | Where-Object { $Excluir -notcontains $_.Name } |
    ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination $Destino -Recurse -Force -ErrorAction Stop }
}
# Con "powershell -File" una lista a,b llega como un solo texto: se separa por comas.
$Respaldar = @($Respaldar | ForEach-Object { $_ -split ',' } | Where-Object { $_.Trim() } | ForEach-Object { $_.Trim() })
if ($Respaldar.Count -eq 0) {
  Write-Host "[oc-tarea] AVISO: sin -Respaldar; la tarea no tiene respaldo previo declarado"
} else {
  $raizResp = Join-Path $Proyecto "_respaldo-borrados"
  $destBase = ""
  foreach ($r in $Respaldar) {
    try {
      $abs = if ([System.IO.Path]::IsPathRooted($r)) { $r } else { Join-Path $Proyecto $r }
      if (-not (Test-Path -LiteralPath $abs)) { Write-Host "[oc-tarea] AVISO: no existe '$r', se salta (puede ser nuevo)"; continue }
      $abs = (Resolve-Path -LiteralPath $abs).Path.TrimEnd('\', '/')
      if (($raizResp + $sep).StartsWith($abs + $sep, [System.StringComparison]::OrdinalIgnoreCase) -and $abs -ne $Proyecto) {
        throw "contiene la carpeta de respaldos del proyecto (se copiaria dentro de si misma); indica rutas mas concretas"
      }
      if (-not $destBase) { $destBase = Nueva-CarpetaRespaldo $raizResp }
      if ($abs -eq $Proyecto) {
        Copiar-Respaldo $abs $destBase @("_respaldo-borrados", "node_modules")
        Write-Host "[oc-tarea] respaldo: proyecto entero (sin _respaldo-borrados ni node_modules)"
        continue
      }
      if ($abs.StartsWith($Proyecto + $sep, [System.StringComparison]::OrdinalIgnoreCase)) {
        $rel = $abs.Substring($Proyecto.Length + 1)
      } else {
        $rel = ("_externo" + $sep) + ($abs -replace '^[A-Za-z]:', '' -replace '^[\\/]+', '')
      }
      $dest = Join-Path $destBase $rel
      New-Item -ItemType Directory -Force (Split-Path $dest) | Out-Null
      Copiar-Respaldo $abs $dest
      Write-Host "[oc-tarea] respaldo: $rel"
    } catch {
      throw "[oc-tarea] FALLO de respaldo en '$r': $($_.Exception.Message). Abortado antes de lanzar opencode."
    }
  }
}

# --- 5. Carpeta de registros ---
function Probar-Escritura([string]$dir) {
  try {
    New-Item -ItemType Directory -Force $dir | Out-Null
    $t = Join-Path $dir (".prueba-" + [guid]::NewGuid().ToString("N"))
    [IO.File]::WriteAllText($t, "x")
    Remove-Item -LiteralPath $t -Force
    return $true
  } catch { return $false }
}
$logs = $Registros
if (-not $logs) { $logs = Join-Path (Obtener-DirDatos) "registros" }
if (-not (Probar-Escritura $logs)) { throw "No se puede escribir en la carpeta de registros $logs (usa -Registros o CAPATAZ_DATOS)" }
$sello = Get-Date -Format "yyyy-MM-dd_HHmmss"
# El titulo forma parte del nombre del registro: fuera los caracteres que no valen en un archivo.
$tituloArchivo = $Titulo -replace '[^\w.-]+', '_'
if ($tituloArchivo.Length -gt 80) { $tituloArchivo = $tituloArchivo.Substring(0, 80) }
$log = Join-Path $logs "$sello-$tituloArchivo.log"
$w = New-Object System.IO.StreamWriter($log, $false, (New-Object System.Text.UTF8Encoding($false)))
$w.AutoFlush = $true
function Escribir-Registro([string]$m) { Write-Host $m; $w.WriteLine($m) }
function Terminar([int]$Codigo) {
  # Ultima linea del registro en todos los finales: ver-tareas.ps1 -Log se cierra al verla.
  Escribir-Registro "[oc-tarea] FIN exit=$Codigo"
  try { $w.Flush(); $w.Close(); $w.Dispose() } catch { }
  exit $Codigo
}

# --- 6. Cadena de fallback y deteccion de errores recuperables ---
# Orden fijo: se baja de modelo solo cuando el proveedor devuelve un error recuperable.
$cadenaFallback = @($modelos.Cadena)
$patronesTextuales = @("rate limit","rate_limit","too many requests","quota","unauthorized","timed out","timeout","overloaded","ECONNRESET","ECONNREFUSED","unable to connect","usage limit")
function EsErrorRecuperable {
  param([string]$textoRegistro)
  # Solo se miran las ULTIMAS 40 lineas: un "500" puede ser un puerto o un numero de linea, no un fallo del proveedor.
  $lineas = @($textoRegistro -split "`n" | Where-Object { $_ -match '.' })
  if ($lineas.Count -gt 40) { $lineas = $lineas | Select-Object -Last 40 }
  foreach ($linea in $lineas) {
    $lineaLower = $linea.ToLower()
    # Codigos numericos (429, 401, 500-504): solo si la misma linea da contexto de error.
    if (($linea -match '\b(429|401)\b' -or $linea -match '\b(50[0234])\b') -and ($lineaLower -match '(error|status|http|api|statuscode|failed)')) {
      return $true
    }
    # Patrones textuales: busqueda literal, sin distinguir mayusculas.
    foreach ($p in $patronesTextuales) {
      if ($lineaLower -like "*$($p.ToLower())*") { return $true }
    }
  }
  return $false
}
function ObtenerPatronFallo {
  param([string]$textoRegistro)
  # Mismo criterio que EsErrorRecuperable; devuelve el patron que coincidio (o cadena vacia).
  $lineas = @($textoRegistro -split "`n" | Where-Object { $_ -match '.' })
  if ($lineas.Count -gt 40) { $lineas = $lineas | Select-Object -Last 40 }
  foreach ($linea in $lineas) {
    $lineaLower = $linea.ToLower()
    if (($linea -match '\b(429|401)\b' -or $linea -match '\b(50[0234])\b') -and ($lineaLower -match '(error|status|http|api|statuscode|failed)')) {
      if ($linea -match '\b(429|401)\b') { return $Matches[1] }
      if ($linea -match '\b(50[0234])\b') { return $Matches[1] }
    }
    foreach ($p in $patronesTextuales) {
      if ($lineaLower -like "*$($p.ToLower())*") { return $p }
    }
  }
  return ""
}

# --- 7. Lanzar opencode como proceso hijo ---
$mensaje = $texto
$ocPorCmd = $oc -match '\.(cmd|bat)$'
if ($mensaje.Length -gt 24000 -or $ocPorCmd) {
  # La linea de comandos de Windows tiene limite, y cmd.exe (OpenCode instalado con npm) corta el texto en el primer salto de
  # linea: se le pide a OpenCode que lea el prompt del archivo.
  $mensaje = "Lee el archivo " + $promptAbs + " y ejecuta exactamente las instrucciones que contiene."
}
# cmd.exe interpreta comillas, % y otros signos aunque vayan entre comillas.
$tituloOc = $(if ($ocPorCmd) { ($Titulo -replace '["%^&|<>!\r\n]+', ' ').Trim() } else { $Titulo })
if (-not $tituloOc) { $tituloOc = "tarea-claude" }
# --- Cola por modelo (los proveedores limitan las peticiones por modelo: HTTP 429) ---
# Huecos en <datos>\cola\<modelo>-N.lock con bloqueo exclusivo (se liberan solos al morir el proceso).
# -Modelo auto: usa el primer modelo principal con hueco libre. Con un modelo concreto,
# espera hueco de ESE modelo y NO cambia de modelo. El hueco se obtiene una sola vez y se mantiene toda la tarea,
# incluidos los cambios de modelo de la cadena de fallback. Maximo por modelo: env OC_MAX_CONCURRENTES (por defecto 2).
$maxConc = 2
if ($env:OC_MAX_CONCURRENTES -and [int]$env:OC_MAX_CONCURRENTES -gt 0) { $maxConc = [int]$env:OC_MAX_CONCURRENTES }
if ($Modelo -eq "auto") {
  $candidatos = @($modelos.Principales)
} else { $candidatos = @($Modelo) }
$colaDir = Join-Path (Obtener-DirDatos) "cola"
New-Item -ItemType Directory -Force $colaDir | Out-Null
$hueco = $null
$t0cola = Get-Date
$avisadoCola = $false
while (-not $hueco) {
  foreach ($cand in $candidatos) {
    $nomCand = ($cand -replace '[^A-Za-z0-9.-]', '_')
    for ($ih = 1; $ih -le $maxConc; $ih++) {
      try {
        $hueco = [System.IO.File]::Open((Join-Path $colaDir "$nomCand-$ih.lock"), 'OpenOrCreate', 'ReadWrite', 'None')
        $Modelo = $cand
        break
      } catch { $hueco = $null }
    }
    if ($hueco) { break }
  }
  if ($hueco) { break }
  if (-not $avisadoCola) { Write-Host "[oc-tarea] EN COLA: todos los huecos ocupados; espero ($Titulo)"; $avisadoCola = $true }
  if (((Get-Date) - $t0cola).TotalSeconds -gt 7200) { Escribir-Registro "[oc-tarea] ABORTADO: espera en cola superior a 2 h"; Terminar 5 }
  Start-Sleep -Seconds 5
}
Write-Host "[oc-tarea] modelo: $Modelo"
$patronCola = 'queue max_wait_ms|retrying \(attempt'
$patronCabecera = '^>\s+' + [regex]::Escape($Agente) + '\s+\S+\s+\S+'
# Solo las lineas reales de OpenCode llevan este prefijo ANSI exacto: evita cortar por texto de herramientas.
$patronCorte429 = '^\x1b\[93m\x1b\[1m! \x1b\[0mretrying \(attempt (\d+)\)'
$maxIntentos = [Math]::Max(1, $Reintentos)
$relojTotal = [System.Diagnostics.Stopwatch]::StartNew()

function Invocar-Intento {
  # Un intento = un proceso hijo (opencode real o simulacion). Vigila silencio y tiempo, corta los reintentos 429.
  # Devuelve @{ Estado = fin|silencio|tiempomax; Codigo; ConSalida; Trabajo; Cola; Mod401; Corte; Num429; Texto }
  # Trabajo: el modelo llego a responder o a usar herramientas (ConSalida incluye tambien los mensajes de error).
  param([int]$NumIntento, [string]$ModeloHijo, [string]$Simulacion, [string]$IdSesion, [string]$MensajeHijo)
  $res = @{ Estado = 'fin'; Codigo = 0; ConSalida = $false; Trabajo = $false; Cola = $false; Mod401 = $false; Corte = $false; Num429 = 0; Texto = '' }
  if ($Simulacion -eq 'fallo') {
    # Camino rapido de simulacion: mismo resultado que un 429 del proveedor, sin gastar modelos.
    $res.Codigo = 1; $res.ConSalida = $true; $res.Texto = "HTTP 429 Too Many Requests (simulado)"
    return $res
  }
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  if ($Simulacion -eq 'reintentos') {
    # Hijo reconocible que imprime los reintentos 429 reales de OpenCode (con el prefijo ANSI exacto).
    $archHijo = Join-Path ([IO.Path]::GetTempPath()) ("sim429-{0}-{1}.ps1" -f $PID, $NumIntento)
    '$i=0; while($i -lt 10){ $i++; Write-Output "$([char]27)[93m$([char]27)[1m! $([char]27)[0mretrying (attempt $i): Provider request failed with HTTP 429"; Start-Sleep -Seconds 1 }; Write-Output "OK"' |
      Set-Content -LiteralPath $archHijo -Encoding utf8
    $psi.FileName = $psExe
    $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -File " + (Citar-Arg $archHijo)
  } else {
    $ocArgs = @("run", "--auto", "--archived", "--title", $tituloOc, "--agent", $Agente, "--model", $ModeloHijo)
    if ($IdSesion) { $ocArgs += @("--session", $IdSesion) }
    $ocArgs += $MensajeHijo
    $lineaArgs = ($ocArgs | ForEach-Object { Citar-Arg $_ }) -join " "
    if ($ocPorCmd) { $psi.FileName = $env:ComSpec; $psi.Arguments = '/c ""' + $oc + '" ' + $lineaArgs + '"' }
    else { $psi.FileName = $oc; $psi.Arguments = $lineaArgs }
  }
  $psi.WorkingDirectory = $Proyecto
  $psi.EnvironmentVariables["OC_TAREA_NIVEL"] = "1"
  $psi.EnvironmentVariables["OC_M_MEDIO"] = $mMedioActual
  $psi.EnvironmentVariables["OC_M_PRUEBAS"] = $mPruebasActual
  $psi.UseShellExecute = $false
  $psi.RedirectStandardInput = $true
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
  $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
  $psi.CreateNoWindow = $true
  $salidaInt = New-Object System.Collections.ArrayList
  $cortado = $false
  $hijo = [System.Diagnostics.Process]::Start($psi)
  try { $hijo.StandardInput.Close() } catch { }
  $tOut = $hijo.StandardOutput.ReadLineAsync()
  $tErr = $hijo.StandardError.ReadLineAsync()
  $finOut = $false; $finErr = $false
  $ultima = [System.Diagnostics.Stopwatch]::StartNew()
  while (-not ($finOut -and $finErr)) {
    $hubo = $null
    if (-not $finOut -and $tOut.IsCompleted) {
      $l = $tOut.Result
      if ($null -eq $l) { $finOut = $true } else { $hubo = $l; $tOut = $hijo.StandardOutput.ReadLineAsync() }
    } elseif (-not $finErr -and $tErr.IsCompleted) {
      $l = $tErr.Result
      if ($null -eq $l) { $finErr = $true } else { $hubo = $l; $tErr = $hijo.StandardError.ReadLineAsync() }
    }
    if ($null -ne $hubo) {
      # Salida en directo: pantalla, registro y memoria, linea a linea.
      $w.WriteLine($hubo); Write-Host $hubo
      [void]$salidaInt.Add($hubo)
      $ultima.Restart()
      $limpia = ([regex]::Replace($hubo, '\x1b\[[0-9;?]*[A-Za-z]', '')).Trim()
      if ($limpia -match $patronCola) { $res.Cola = $true }
      elseif ($limpia -match '\b401\b|Unauthorized') { $res.Mod401 = $true; $res.ConSalida = $true }
      elseif ($limpia -ne '' -and $limpia -notmatch $patronCabecera) { $res.ConSalida = $true; if ($limpia -notmatch '^Error: ') { $res.Trabajo = $true } }
      # Corte de reintentos 429: se compara la linea CRUDA (sin limpiar el ANSI) y se guarda el motivo en una bandera.
      if (-not $cortado -and $hubo -match $patronCorte429) {
        $n429 = [int]$Matches[1]
        if ($n429 -ge $MaxReintentos429 -and $MaxReintentos429 -gt 0) {
          $cortado = $true
          $res.Corte = $true
          $res.Num429 = $n429
          # Solo el hijo lanzado por este script y su arbol; nunca otros procesos opencode.
          Detener-Arbol $hijo.Id
        }
      }
      continue
    }
    if ($finOut -and $finErr) { break }
    if ($relojTotal.Elapsed.TotalSeconds -ge $TiempoMax) { $res.Estado = 'tiempomax'; break }
    if ($ultima.Elapsed.TotalSeconds -ge $TiempoSinSalida) { $res.Estado = 'silencio'; break }
    Start-Sleep -Milliseconds 100
  }
  if ($res.Estado -ne 'fin') {
    # Solo el hijo lanzado por este script y su arbol; nunca otros procesos opencode.
    Detener-Arbol $hijo.Id
    try { [void]$hijo.WaitForExit(10000) } catch { }
    $res.Texto = ($salidaInt -join "`n")
    return $res
  }
  $hijo.WaitForExit()
  $res.Codigo = $hijo.ExitCode
  $res.Texto = ($salidaInt -join "`n")
  if ($Simulacion -eq 'reintentos') {
    try { Remove-Item -LiteralPath $archHijo -Force -ErrorAction SilentlyContinue } catch { }
  }
  return $res
}

# Sesion de OpenCode: con un identificador propio, otro modelo puede continuar el trabajo a medias. Solo si "run" sabe crearla.
$conSesion = $false
try {
  $conSesion = (Ejecutar-OpenCode $oc 'run --help' 20).Salida -match '--session.*create if it does not exist'
} catch { }
$idSesion = ''
$hayTrabajo = $false
$mensajeActual = $mensaje

# Lista de candidatos: empieza en el modelo pedido; si no esta en la cadena, despues de el se recorre la cadena completa.
$pedido = $Modelo
if (-not $pedido) {
  $candidatosFallback = $cadenaFallback
} elseif ($cadenaFallback -contains $pedido) {
  $idx0 = [Array]::IndexOf($cadenaFallback, $pedido)
  $candidatosFallback = $cadenaFallback[$idx0..($cadenaFallback.Count - 1)]
} else {
  $candidatosFallback = @($pedido) + $cadenaFallback
}

$codigoSalida = 1
$modeloFinal = $null
$completado = $false
$totalIntentos = 0
foreach ($m in $candidatosFallback) {
  # Reparto por grupo segun la posicion en la cadena de fallback: pesado -> tarea, medio -> subagentes, pruebas -> D08.
  $idxModelo = [Array]::IndexOf($cadenaFallback, $m)
  if ($idxModelo -ge 0) {
    $ultimoIdx = $cadenaFallback.Count - 1
    $mPruebas = $cadenaFallback[[Math]::Min($ultimoIdx, [Math]::Max(1, $idxModelo))]
    $mMedio = $cadenaFallback[[Math]::Min($ultimoIdx, [Math]::Max(2, $idxModelo))]
  } else {
    $mPruebas = $m
    $mMedio = $m
  }
  $mMedioActual = $mMedio
  $mPruebasActual = $mPruebas
  $env:OC_M_MEDIO = $mMedio
  $env:OC_M_PRUEBAS = $mPruebas
  Escribir-Registro ("[oc-tarea] reparto: pesado=$m medio=$mMedio pruebas=$mPruebas")

  # Simulaciones para probar sin gastar modelos.
  $simulacion = ''
  if ($env:OC_TAREA_SIMULAR_FALLO) {
    if (@($env:OC_TAREA_SIMULAR_FALLO -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }) -contains $m) { $simulacion = 'fallo' }
  }
  if (-not $simulacion -and $env:OC_TAREA_SIMULAR_REINTENTOS) {
    if (@($env:OC_TAREA_SIMULAR_REINTENTOS -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }) -contains $m) { $simulacion = 'reintentos' }
  }

  # Intentos con el MISMO modelo: solo por silencio o cola del proveedor.
  $intento = 0
  $motivoFallback = ""
  $r = $null
  while ($true) {
    $intento++
    $totalIntentos++
    if ($conSesion -and -not $hayTrabajo) { $idSesion = "ses_capataz" + [guid]::NewGuid().ToString("N").Substring(0, 20) }
    if ($idSesion) { Escribir-Registro "[oc-tarea] sesion: $idSesion$(if ($hayTrabajo) { ' (continua el trabajo del modelo anterior)' })" }
    $r = Invocar-Intento -NumIntento $totalIntentos -ModeloHijo $m -Simulacion $simulacion -IdSesion $idSesion -MensajeHijo $mensajeActual
    if ($r.Trabajo) { $hayTrabajo = $true }
    if ($r.Estado -eq 'tiempomax') {
      Escribir-Registro "[oc-tarea] TIEMPO AGOTADO (limite $TiempoMax s); proceso hijo y su arbol terminados; no se marca COMPLETO"
      "[oc-tarea] registro=$log"; Terminar 124
    }
    if ($r.Corte) {
      Escribir-Registro "[oc-tarea] CORTE: opencode llevaba $($r.Num429) reintentos con $m; se mata y se pasa al siguiente modelo"
      $motivoFallback = "reintentos del proveedor"
      break
    }
    if ($r.Estado -eq 'silencio') {
      Escribir-Registro "[oc-tarea] intento ${intento}: $TiempoSinSalida s sin salida con $m; hijo y su arbol terminados"
      if ($r.ConSalida) {
        Escribir-Registro "[oc-tarea] el agente ya habia producido salida: NO se reintenta (podria repetir acciones). No se marca COMPLETO"
        "[oc-tarea] registro=$log"; Terminar 125
      }
    } else {
      $codigo = $r.Codigo
      if ($r.Mod401 -or $codigo -eq 0 -or $r.ConSalida -or -not $r.Cola) { break }
      Escribir-Registro "[oc-tarea] intento ${intento}: cola del proveedor (exit $codigo con $m, sin salida del agente)"
    }
    # Intento sin respuesta del proveedor: reintento con el MISMO modelo.
    if ($intento -ge $maxIntentos) {
      Escribir-Registro "[oc-tarea] el proveedor no responde con el modelo $m tras $intento intentos (silencio o cola del proveedor). No se marca COMPLETO"
      "[oc-tarea] registro=$log"; Terminar 125
    }
    $espera = $(if ($intento -eq 1) { 20 } else { 60 })
    if (($relojTotal.Elapsed.TotalSeconds + $espera) -ge $TiempoMax) {
      Escribir-Registro "[oc-tarea] TIEMPO AGOTADO (limite $TiempoMax s) esperando el reintento; no se marca COMPLETO"
      "[oc-tarea] registro=$log"; Terminar 124
    }
    Escribir-Registro "[oc-tarea] intento ${intento}: sin respuesta del proveedor con $m, reintento en $espera s"
    Start-Sleep -Seconds $espera
  }

  if ($r.Codigo -eq 0 -and -not $r.Corte) {
    $completado = $true
    $modeloFinal = $m
    break
  }

  # Fallo: se puede bajar de modelo?
  if (-not $motivoFallback) {
    if (EsErrorRecuperable -textoRegistro $r.Texto) {
      $motivoFallback = ObtenerPatronFallo -textoRegistro $r.Texto
      if (-not $motivoFallback) { $motivoFallback = "error recuperable" }
    } else {
      Escribir-Registro "[oc-tarea] fallo no recuperable con $m (exit $($r.Codigo)); no se cambia de modelo. NO COMPLETO"
      $codigoSalida = $r.Codigo
      $modeloFinal = $m
      break
    }
  }
  $idxAct = [Array]::IndexOf($candidatosFallback, $m)
  if ($idxAct -ge 0 -and $idxAct -lt ($candidatosFallback.Count - 1)) {
    $siguiente = $candidatosFallback[$idxAct + 1]
    Escribir-Registro "[oc-tarea] FALLBACK: $m -> $siguiente (motivo: $motivoFallback)"
    if ($siguiente -like "opencode/*" -and $m -notlike "opencode/*") {
      Escribir-Registro "[oc-tarea] AVISO TITULAR: los modelos principales no responden, usando modelo gratuito de OpenCode"
    }
    if ($hayTrabajo) {
      $mensajeActual = "Otro modelo empezo esta tarea y se corto ($motivoFallback). Continuala desde donde se quedo: comprueba primero que esta ya hecho y no lo repitas. Las instrucciones completas de la tarea estan en el archivo $promptAbs"
    }
  } else {
    Escribir-Registro "[oc-tarea] FALLBACK AGOTADO (motivo: $motivoFallback)"
    $codigoSalida = $r.Codigo
    $modeloFinal = $m
    break
  }
}

Remove-Item Env:OC_M_MEDIO -ErrorAction SilentlyContinue
Remove-Item Env:OC_M_PRUEBAS -ErrorAction SilentlyContinue
if ($hueco) { try { $hueco.Close(); $hueco.Dispose() } catch { } }
if (-not $modeloFinal) {
  Escribir-Registro "[oc-tarea] FALLBACK AGOTADO: ningun modelo de la cadena ha respondido"
  $codigoSalida = 1
} elseif ($completado) {
  $codigoSalida = 0
}
# Un proceso matado puede devolver un codigo negativo o enorme: se normaliza a 1 para el llamador (no COMPLETO).
$codigoCrudo = $codigoSalida
if ($codigoSalida -lt 0 -or $codigoSalida -gt 255) {
  Escribir-Registro "[oc-tarea] exit real $codigoCrudo fuera del rango 0-255; se devuelve 1"
  $codigoSalida = 1
}
Escribir-Registro "[oc-tarea] modelo final: $modeloFinal (intentos $totalIntentos)"
"`n[oc-tarea] salida=$codigoSalida intentos=$totalIntentos modelo=$modeloFinal registro=$log"
$w.WriteLine("[oc-tarea] salida=$codigoSalida intentos=$totalIntentos")

if ($codigoSalida -ne 0) {
  $msg = "[oc-tarea] opencode fallo (exit $codigoSalida); no se marca COMPLETO"
  Escribir-Registro $msg
  Terminar $codigoSalida
}

# --- 8. Aceptacion fuera de OpenCode ---
if (-not $Aceptacion) {
  $msg = "[oc-tarea] ACEPTACION=NO_DEFINIDA (no cuenta como COMPLETO)"
  Escribir-Registro $msg
  Terminar 0
}
$ra = Ejecutar-Script @($Aceptacion, "-Proyecto", $Proyecto) $TiempoAceptacion
$salida = $ra.Salida
$ac = $ra.Codigo
if ($ra.Agotado) { $salida += "`n[oc-tarea] la aceptacion ha superado el limite de $TiempoAceptacion s; proceso y su arbol terminados" }
$w.WriteLine("`n[oc-tarea] --- salida literal de aceptacion ---`n" + $salida + "`n[oc-tarea] aceptacion exit=$ac")
$salida
"[oc-tarea] aceptacion exit=$ac"
if ($ac -eq 0) {
  $msg = "[oc-tarea] ACEPTACION=OK"
  Escribir-Registro $msg
  Terminar 0
} else {
  $msg = "[oc-tarea] ACEPTACION=FALLIDA (exit $ac)"
  Escribir-Registro $msg
  Terminar 1
}