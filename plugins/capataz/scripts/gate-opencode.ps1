# gate-opencode.ps1 - Control de requisitos del plugin (PowerShell 5.1; fichero solo ASCII).
# Exige: (1) OpenCode 2 instalado, (2) agentes instalados en OpenCode (existe direccion.md en <config>\agents) y (3) ALGUN modelo
#         principal respondiendo (llamada minima real, 30 s como maximo por modelo). Las dos primeras son locales, se
#         miran siempre y no pasan por la cache. La tercera solo se mira al lanzar una tarea (-Modo tarea).
# Modelos: los principales de Obtener-Modelos (comun.ps1), en orden; vale el PRIMERO que responda. Si se indica -Modelo, va antes. La saturacion (429, "retrying (attempt", cola/queue) pasa al
# siguiente modelo; 401/Unauthorized (clave mala) y la conexion rechazada (sin red o proxy parado) descartan
# de inmediato todos los modelos de ese proveedor. Solo si NINGUNO responde hay BLOQUEO por saturacion.
#
#   -Modo sesion : hook SessionStart. Solo comprobaciones locales: no llama a ningun modelo ni retrasa el inicio de la sesion. Si todo va bien no imprime nada; si falla imprime el JSON SessionStart con el bloqueo.
#   -Modo tarea : lo mismo y ademas la llamada real. Lo usa oc-tarea.ps1 antes de lanzar.
#   -SimularResultado ok|fallo : SOLO PARA PRUEBAS. Salta la comprobacion real y no toca la cache.
#   -Modelo : modelo de la tarea, para probarlo el primero.
#   Las capas gratuitas pueden encolar los modelos (fallo transitorio): el motivo lo indica y la cache de FALLO dura 2 min.
#
# Config de OpenCode = $env:OPENCODE_CONFIG_DIR o $HOME\.config\opencode.
# Cache: $env:TEMP\capataz-gate.json con {ok, motivo, epoch, modelos}. OK vale 15 min; FALLO vale 2 min.
# No imprime ni registra claves ni lee archivos de credenciales de OpenCode.
param(
  [ValidateSet('sesion', 'tarea')][string]$Modo = 'sesion',
  [ValidateSet('', 'ok', 'fallo')][string]$SimularResultado = '',
  [string]$Modelo = ''
)
$ErrorActionPreference = 'Stop'
$tmp = [IO.Path]::GetTempPath()
$cacheFile = Join-Path $tmp 'capataz-gate.json'
$ttlOk = 900      # 15 min
$ttlFallo = 120   # 2 min

function Limpiar([string]$s, [int]$max = 200) {
  # Solo ASCII imprimible, sin comillas ni barras (seguro para JSON), sin claves de proveedores (se ocultan).
  $pref = 'nv' + 'api-'
  $s = [regex]::Replace($s, [regex]::Escape($pref) + '\S*', '[oculto]', 'IgnoreCase')
  $s = [regex]::Replace($s, '\b(sk|gsk|key|xai|pk)[-_][\w-]{8,}', '[oculto]', 'IgnoreCase')
  $s = [regex]::Replace($s, '\x1b\[[0-9;]*[A-Za-z]', '')
  $s = [regex]::Replace($s, '[^\x20-\x7E]', ' ')
  $s = $s.Replace('"', "'").Replace('\', '/')
  $s = [regex]::Replace($s, '\s+', ' ').Trim()
  if ($s.Length -gt $max) { $s = $s.Substring(0, $max) }
  return $s
}

. (Join-Path $PSScriptRoot 'comun.ps1')
function Buscar-OpenCode { return (Buscar-OpenCodeCli) }
function Config-OpenCode { return (Obtener-ConfigOpenCode) }

function Probar-Modelo {
  # Una llamada minima real a un modelo concreto. Devuelve @{ estado; codigo; salida; motivo }
  # estado: ok | saturado | conexion | clave | error | noarranca
  param([string]$cli, [string]$mod)
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $args2 = 'run --model ' + $mod + ' "Responde solo OK"'
  if ($cli -match '\.(cmd|bat)$') { $psi.FileName = $env:ComSpec; $psi.Arguments = '/c ""' + $cli + '" ' + $args2 + '"' }
  else { $psi.FileName = $cli; $psi.Arguments = $args2 }
  $psi.UseShellExecute = $false
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $psi.RedirectStandardInput = $true
  $psi.CreateNoWindow = $true
  try {
    $proc = [System.Diagnostics.Process]::Start($psi)
  } catch {
    return @{ estado = 'noarranca'; codigo = -1; salida = ''; motivo = 'fallo de OpenCode (no arranca el CLI)' }
  }
  try { $proc.StandardInput.Close() } catch { }
  $tOut = $proc.StandardOutput.ReadToEndAsync()
  $tErr = $proc.StandardError.ReadToEndAsync()
  $patronConexion = 'ECONNREFUSED|ConnectionRefused|Unable to connect'
  $rConexion = @{ estado = 'conexion'; codigo = -1; salida = ''; motivo = 'conexion rechazada al llamar al proveedor: comprueba la red y, si usas un proxy o limitador local, que este arrancado' }
  if (-not $proc.WaitForExit(30000)) {
    Detener-Arbol $proc.Id
    # OpenCode reintenta por su cuenta: lo que escribio antes de cortarlo dice si es saturacion o conexion.
    $parcial = ''
    foreach ($tarea in @($tOut, $tErr)) { try { if ($tarea.Wait(3000)) { $parcial += $tarea.Result } } catch { } }
    if ($parcial -match $patronConexion) { return $rConexion }
    return @{ estado = 'saturado'; codigo = -1; salida = ''; motivo = ('sin respuesta en 30 s: ' + $mod) }
  }
  $proc.WaitForExit()
  $salida = ''
  try { $salida = ($tOut.Result + ' ' + $tErr.Result) } catch { }
  $codigo = $proc.ExitCode
  if ($codigo -ne 0 -and $salida -match $patronConexion) { return $rConexion }
  if ($salida -match '\b401\b|Unauthorized') { return @{ estado = 'clave'; codigo = $codigo; salida = $salida; motivo = ('clave ausente o invalida para el proveedor ' + ($mod -split '/')[0]) } }
  if ($salida -match 'queue max_wait_ms|retrying \(attempt|429|queue') {
    return @{ estado = 'saturado'; codigo = $codigo; salida = $salida; motivo = ('modelo saturado: ' + $mod) }
  }
  if ($codigo -eq 0 -and $salida -notmatch 'Error') {
    return @{ estado = 'ok'; codigo = $codigo; salida = $salida; motivo = '' }
  }
  $extra = Limpiar $salida 200
  return @{ estado = 'error'; codigo = $codigo; salida = $salida; motivo = ('fallo de OpenCode (exit ' + $codigo + '): ' + $extra) }
}

function Comprobar-Real {
  # Devuelve @{ ok = $true/$false; motivo = '...' }
  # Prueba la cadena en orden y acepta el primer modelo que responda.
  param([string]$cli, [string[]]$orden)
  $falloConcreto = ''
  $descartados = @()
  foreach ($m in $orden) {
    $proveedor = ($m -split '/')[0]
    if ($descartados -contains $proveedor) { continue }
    $r = Probar-Modelo $cli $m
    if ($r.estado -eq 'clave' -or $r.estado -eq 'conexion') { $descartados += $proveedor }
    if ($r.estado -eq 'noarranca') { return @{ ok = $false; motivo = 'fallo de OpenCode (no arranca el CLI)' } }
    if ($r.estado -eq 'ok') { return @{ ok = $true; motivo = '' } }
    if ($r.estado -ne 'saturado' -and -not $falloConcreto) { $falloConcreto = $r.motivo }
  }
  if ($falloConcreto) { return @{ ok = $false; motivo = $falloConcreto } }
  return @{ ok = $false; motivo = 'ningun modelo responde ahora (saturados); reintenta en unos minutos' }
}

function Obtener-Estado {
  if ($SimularResultado -eq 'ok') { return @{ ok = $true; motivo = '' } }
  if ($SimularResultado -eq 'fallo') { return @{ ok = $false; motivo = 'resultado simulado: fallo' } }
  # Comprobaciones locales primero: son instantaneas y no gastan una llamada al modelo.
  $cli = Buscar-OpenCode
  if (-not $cli) { return @{ ok = $false; motivo = 'OpenCode no instalado' } }
  $mv = Motivo-VersionOpenCode $cli
  if ($mv) { return @{ ok = $false; motivo = $mv } }
  if (-not (Test-Path -LiteralPath (Join-Path (Join-Path (Config-OpenCode) 'agents') 'direccion.md'))) {
    return @{ ok = $false; motivo = 'agentes no instalados en OpenCode: ejecuta scripts/instalar-agentes-opencode.ps1 (modifica tu configuracion de OpenCode; pide permiso al usuario)' }
  }
  try { $modelos = Obtener-Modelos } catch { return @{ ok = $false; motivo = $_.Exception.Message } }
  if ($Modo -eq 'sesion') { return @{ ok = $true; motivo = '' } }
  $orden = @($modelos.Principales)
  if (Es-Modelo $Modelo) { $orden = @($Modelo) + @($orden | Where-Object { $_ -ne $Modelo }) }
  $firma = $orden -join ' '
  $ahora = [int][double]::Parse(([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()).ToString())
  if (Test-Path -LiteralPath $cacheFile) {
    try {
      $c = Get-Content -Raw -LiteralPath $cacheFile | ConvertFrom-Json
      $ttl = $(if ($c.ok) { $ttlOk } else { $ttlFallo })
      if ($c.modelos -eq $firma -and ($ahora - [int]$c.epoch) -ge 0 -and ($ahora - [int]$c.epoch) -lt $ttl) {
        return @{ ok = [bool]$c.ok; motivo = [string]$c.motivo }
      }
    } catch { }
  }
  $r = Comprobar-Real $cli $orden
  try {
    (@{ ok = $r.ok; motivo = $r.motivo; epoch = $ahora; modelos = $firma } | ConvertTo-Json -Compress) | Set-Content -LiteralPath $cacheFile -Encoding ASCII
  } catch { }
  return $r
}

try {
  $e = Obtener-Estado
  if ($e.ok) {
    # Aviso (no bloquea) si los agentes instalados en OpenCode son anteriores al ultimo cambio de los agentes.
    try {
      # agents/version.json dice en que version del plugin cambiaron por ultima vez: las demas actualizaciones no piden reinstalar.
      $vAgentes = (Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path (Join-Path (Join-Path (Split-Path -Parent $PSScriptRoot) 'opencode') 'agents') 'version.json') | ConvertFrom-Json).version
      $fV = Join-Path (Join-Path (Config-OpenCode) 'agents') '.capataz-version'
      $vInst = if (Test-Path -LiteralPath $fV) { (Get-Content -Raw -LiteralPath $fV).Trim() } else { 'desconocida' }
      $antiguos = $true
      try { $antiguos = [version]$vInst -lt [version]$vAgentes } catch { }
      if (-not $SimularResultado -and $vAgentes -and $antiguos) {
        $av = 'AVISO capataz: los agentes instalados en OpenCode son de la version ' + (Limpiar $vInst 40) + ' y cambiaron en la ' + (Limpiar $vAgentes 40) + '. Propon al usuario reinstalarlos con scripts/instalar-agentes-opencode.ps1 (modifica su configuracion de OpenCode; pide permiso). Se puede seguir trabajando.'
        Write-Output ('{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"' + $av + '"}}')
      }
    } catch { }
    exit 0
  }
  $mot = Limpiar $e.motivo 300
  $txt = 'BLOQUEO capataz: requisitos no cumplidos (' + $mot + '). No uses la skill orquestar-con-opencode ni lances oc-tarea.ps1 hasta resolverlo. Informa al usuario de que necesita OpenCode 2 instalado, un proveedor de modelos funcionando y los agentes instalados en OpenCode (ver README, seccion Requisitos obligatorios).'
  Write-Output ('{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"' + $txt + '"}}')
  exit 0
} catch {
  # Un fallo interno del propio control no debe bloquear el trabajo del usuario.
  exit 0
}
