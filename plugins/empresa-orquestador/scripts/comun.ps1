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
  foreach ($n in @('opencode', 'opencode-cli')) {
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

function Obtener-DirDatos {
  # Carpeta de datos del usuario para registros: %LOCALAPPDATA% en Windows, XDG_STATE_HOME o ~/.local/state fuera.
  if ($script:EsWindows -and $env:LOCALAPPDATA) { return (Join-Path $env:LOCALAPPDATA 'empresa-orquestador') }
  if ($env:XDG_STATE_HOME) { return (Join-Path $env:XDG_STATE_HOME 'empresa-orquestador') }
  if ($HOME) { return (Join-Path (Join-Path (Join-Path $HOME '.local') 'state') 'empresa-orquestador') }
  return (Join-Path ([IO.Path]::GetTempPath()) 'empresa-orquestador')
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
