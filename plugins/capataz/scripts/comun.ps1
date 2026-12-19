# comun.ps1 - Funciones compartidas multiplataforma (Windows PowerShell 5.1 y PowerShell 7 en Windows, macOS y Linux).
# Se carga con: . (Join-Path $PSScriptRoot 'comun.ps1')
# Fichero solo ASCII.

$script:EsWindows = ($PSVersionTable.PSVersion.Major -lt 6) -or $IsWindows

function Obtener-PsExe {
  # Ejecutable de PowerShell para lanzar scripts hijos: el mismo que ejecuta este script si se puede.
  try {
    $actual = (Get-Process -Id $PID).Path
    if ($actual -and (Test-Path -LiteralPath $actual)) { return $actual }
  } catch { }
  foreach ($n in @('pwsh', 'powershell')) {
    $g = Get-Command $n -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($g -and $g.Source) { return $g.Source }
  }
  return 'powershell'
}

function Buscar-OpenCodeCli {
  # Devuelve la ruta del CLI de OpenCode o $null.
  if ($script:EsWindows) {
    if ($env:LOCALAPPDATA) {
      $p = Join-Path $env:LOCALAPPDATA 'Programs/ai.opencode.desktop/resources/opencode-cli.exe'
      if (Test-Path -LiteralPath $p) { return $p }
    }
    if ($env:APPDATA) {
      $d = Join-Path $env:APPDATA 'ai.opencode.desktop/cli'
      if (Test-Path -LiteralPath $d) {
        $f = Get-ChildItem -LiteralPath $d -Recurse -Filter opencode-cli.exe -ErrorAction SilentlyContinue |
             Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($f) { return $f.FullName }
      }
    }
  }
  # opencode2 primero: con las dos versiones instaladas, "opencode" puede ser la 1.x.
  foreach ($n in @('opencode2', 'opencode', 'opencode-cli')) {
    $g = Get-Command $n -ErrorAction SilentlyContinue | Where-Object { $_.CommandType -eq 'Application' } | Select-Object -First 1
    if ($g -and $g.Source) { return $g.Source }
  }
  if (-not $script:EsWindows -and $HOME) {
    $p = Join-Path $HOME '.opencode/bin/opencode'
    if (Test-Path -LiteralPath $p) { return $p }
  }
  return $null
}

function Obtener-ConfigOpenCode {
  if ($env:OPENCODE_CONFIG_DIR) { return $env:OPENCODE_CONFIG_DIR }
  if (-not $script:EsWindows -and $env:XDG_CONFIG_HOME) { return (Join-Path $env:XDG_CONFIG_HOME 'opencode') }
  return (Join-Path (Join-Path $HOME '.config') 'opencode')
}

$script:CadenaPorDefecto = @(
  'nvidia/nvidia/nemotron-3-ultra-550b-a55b',
  'nvidia/nvidia/nemotron-3.5-super-vl-120b-a12b',
  'nvidia/stepfun-ai/step-5-preview',
  'nvidia/nvidia/nemotron-3.5-lightning-30b-a3b',
  'opencode/deepseek-v4.1-flash-free',
  'opencode/nemotron-3.5-super-vl-free',
  'opencode/big-pickle'
)
function Es-Modelo([string]$m) { return ($m -match '^[\w.-]+/[\w./:@#+-]+$') }
function Obtener-Modelos {
  # Modelos que usa el plugin: los de <config de OpenCode>/capataz.json si existe; si no, la cadena por defecto (NVIDIA).
  #   { "modelos": ["proveedor/modelo", "..."], "ligero": "proveedor/modelo" }
  # Cadena: orden de uso y de relevo. Principales: la cadena sin los gratuitos de OpenCode (opencode/*), que son el ultimo recurso.
  $cadena = $script:CadenaPorDefecto
  $ligero = 'nvidia/nvidia/nemotron-3.5-lightning-30b-a3b'
  $f = Join-Path (Obtener-ConfigOpenCode) 'capataz.json'
  if (Test-Path -LiteralPath $f) {
    $c = $null
    try { $c = Get-Content -Raw -Encoding UTF8 -LiteralPath $f | ConvertFrom-Json } catch { }
    if ($null -eq $c) { throw "capataz.json no es JSON valido ($f)" }
    if ($c.modelos) { $cadena = @($c.modelos | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ }); $ligero = '' }
    if ($c.ligero) { $ligero = ([string]$c.ligero).Trim() }
  }
  foreach ($m in (@($cadena) + @($ligero | Where-Object { $_ }))) {
    if (-not (Es-Modelo $m)) { throw "capataz.json: '$m' no es un modelo valido; el formato es proveedor/modelo" }
  }
  $principales = @($cadena | Where-Object { $_ -notlike 'opencode/*' })
  if ($principales.Count -eq 0) { $principales = @($cadena) }
  if (-not $ligero) { $ligero = $principales[-1] }
  return @{ Cadena = @($cadena); Principales = $principales; Ligero = $ligero }
}

function Obtener-DirDatos {
  # Carpeta de datos del usuario (registros, cola y bucles). Fuera de la carpeta del plugin, que cambia con cada actualizacion.
  # CAPATAZ_DATOS la cambia; si no, %LOCALAPPDATA% en Windows y XDG_STATE_HOME o ~/.local/state fuera.
  if ($env:CAPATAZ_DATOS) { return $env:CAPATAZ_DATOS }
  if ($script:EsWindows -and $env:LOCALAPPDATA) { return (Join-Path $env:LOCALAPPDATA 'capataz') }
  if ($env:XDG_STATE_HOME) { return (Join-Path $env:XDG_STATE_HOME 'capataz') }
  if ($HOME) { return (Join-Path (Join-Path (Join-Path $HOME '.local') 'state') 'capataz') }
  return (Join-Path ([IO.Path]::GetTempPath()) 'capataz')
}

function Detener-Arbol([int]$IdProceso) {
  # Mata solo el proceso indicado y sus descendientes.
  if ($script:EsWindows) {
    try { & taskkill.exe /PID $IdProceso /T /F 2>&1 | Out-Null } catch { }
    return
  }
  try {
    $p = [System.Diagnostics.Process]::GetProcessById($IdProceso)
    $p.Kill($true)   # .NET Core 3+: mata el arbol completo
  } catch { }
}

function Citar-Arg([string]$a) {
  if ($a -ne '' -and $a -notmatch '[\s"]') { return $a }
  $sb = New-Object System.Text.StringBuilder
  [void]$sb.Append('"')
  $bs = 0
  foreach ($ch in $a.ToCharArray()) {
    if ($ch -eq [char]92) { $bs++ }
    elseif ($ch -eq [char]34) { [void]$sb.Append([string]::new([char]92, $bs * 2 + 1)); [void]$sb.Append('"'); $bs = 0 }
    else { if ($bs -gt 0) { [void]$sb.Append([string]::new([char]92, $bs)); $bs = 0 }; [void]$sb.Append($ch) }
  }
  if ($bs -gt 0) { [void]$sb.Append([string]::new([char]92, $bs * 2)) }
  [void]$sb.Append('"')
  return $sb.ToString()
}
function Ejecutar-Corto([string]$Exe, [string]$Argumentos, [int]$Segundos = 0) {
  # Ejecuta un programa y devuelve @{ Salida; Codigo; Agotado }. La salida de error no cuenta como fallo. Segundos 0 = sin limite.
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $Exe; $psi.Arguments = $Argumentos
  $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
  $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
  $p = [System.Diagnostics.Process]::Start($psi)
  try { $p.StandardInput.Close() } catch { }
  $lecturas = @($p.StandardOutput.ReadToEndAsync(), $p.StandardError.ReadToEndAsync())
  $agotado = -not $p.WaitForExit($(if ($Segundos -gt 0) { $Segundos * 1000 } else { -1 }))
  if ($agotado) { Detener-Arbol $p.Id; [void]$p.WaitForExit(10000) }
  $t = ''
  # Un nieto que siga vivo puede mantener abierta la salida: no se espera por el mas de 5 s.
  foreach ($l in $lecturas) { try { if ($l.Wait(5000) -and $l.Result) { $t += $l.Result.TrimEnd() + "`n" } } catch { } }
  return @{ Salida = $t.TrimEnd(); Codigo = $(if ($agotado) { -1 } else { $p.ExitCode }); Agotado = $agotado }
}
function Ejecutar-OpenCode([string]$Cli, [string]$Argumentos, [int]$Segundos = 20) {
  if ($Cli -match '\.(cmd|bat)$') { return (Ejecutar-Corto $env:ComSpec ('/c ""' + $Cli + '" ' + $Argumentos + '"') $Segundos) }
  return (Ejecutar-Corto $Cli $Argumentos $Segundos)
}
function Motivo-VersionOpenCode([string]$Cli) {
  # Devuelve '' si la version sirve (o no se puede saber) y el motivo si es una 1.x: no entiende los permisos de los agentes y
  # con ellos en su configuracion deja de arrancar.
  try { $v = (Ejecutar-OpenCode $Cli '--version' 15).Salida } catch { return '' }
  if ($v -match '\b([01])\.\d+\.\d+') { return "OpenCode $($Matches[0]) no es compatible: hace falta OpenCode 2 (npm i -g @opencode/cli@latest)" }
  return ''
}

function Contar-Procesos([string]$Patron) {
  # Cuenta procesos (distintos del actual) cuya linea de comandos contiene $Patron.
  $n = 0
  if ($script:EsWindows) {
    $n = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
           Where-Object { $_.CommandLine -like "*$Patron*" -and $_.ProcessId -ne $PID }).Count
  } else {
    try {
      $n = @(& ps -eo pid=,args= 2>$null | Where-Object { $_ -like "*$Patron*" -and $_ -notmatch "^\s*$PID\s" -and $_ -notmatch '\bps -eo\b' }).Count
    } catch { }
  }
  return $n
}

function Detener-ProcesosConPatron([string]$Patron) {
  # Mata procesos de OpenCode cuya linea de comandos contiene $Patron (identificador unico de la ronda).
  if ($script:EsWindows) {
    Get-CimInstance Win32_Process -Filter "Name='opencode-cli.exe' OR Name='opencode.exe'" -ErrorAction SilentlyContinue |
      Where-Object { $_.CommandLine -like "*$Patron*" } |
      ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
  } else {
    try {
      & ps -eo pid=,args= 2>$null | Where-Object { $_ -match 'opencode' -and $_ -like "*$Patron*" -and $_ -notmatch '\bps -eo\b' } |
        ForEach-Object { if ($_ -match '^\s*(\d+)') { Stop-Process -Id ([int]$Matches[1]) -Force -ErrorAction SilentlyContinue } }
    } catch { }
  }
}
