# instalar-agentes-opencode.ps1 - Instala los agentes del plugin en la configuracion de OpenCode.
# ATENCION: MODIFICA la configuracion de OpenCode del usuario. Claude debe pedir permiso al usuario antes de ejecutarlo.
# Uso (Windows PowerShell 5.1 o PowerShell 7 en Windows, macOS y Linux):
#   ./scripts/instalar-agentes-opencode.ps1 [-Destino <dir>] [-SinCatalogo] [-ConReserva] [-ConExtras] [-Limpiar] [-Simular]
# -Destino      Carpeta de configuracion de OpenCode (por defecto $env:OPENCODE_CONFIG_DIR o ~/.config/opencode).
# -SinCatalogo  Copia solo el nucleo, sin el catalogo.
# -ConReserva   Copia tambien los agentes de departamentos y ramas de reserva (lista en ../opencode/agents/reserva.txt).
# -ConExtras    Copia tambien el pack opcional 'extras' (agentes especificos de Espana y de webs concretas).
# -Limpiar      Retira (con respaldo) los agentes de ESTE plugin que esten instalados pero no seleccionados ahora.
#               Nunca toca agentes que no sean del plugin.
# -Simular      Solo imprime lo que haria; no escribe nada.
# Copia plana a <Destino>/agents/. Si un agente existe con contenido distinto, lo respalda antes en
# <Destino>/_respaldo-borrados/<fecha_hora>/agents/ (una carpeta por ejecucion, nunca se pisa una copia anterior).
# opencode.json: si no existe, se copia la plantilla. Si existe, se respalda y se fusiona SOLO el bloque "agents"
# (modelo y permisos de los agentes instalados); el resto de tu configuracion no se toca. Si no se puede leer, no se cambia nada.
# Escribe <Destino>/agents/.capataz-version con la version del plugin (la usa el control de arranque).
# No imprime claves ni lee variables de entorno de credenciales. Fichero solo ASCII.
param(
  [string]$Destino = "",
  [switch]$SinCatalogo,
  [switch]$ConReserva,
  [switch]$ConExtras,
  [switch]$Limpiar,
  [switch]$Simular
)
$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot 'comun.ps1')
if (-not $Destino) { $Destino = Obtener-ConfigOpenCode }
$raiz = Split-Path -Parent $PSScriptRoot
$dirOc = Join-Path $raiz "opencode"
$dirAg = Join-Path $dirOc "agents"
$version = (Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path (Join-Path $raiz ".claude-plugin") "plugin.json") | ConvertFrom-Json).version

# OpenCode 1.x deja de arrancar con los permisos de estos agentes: se comprueba antes de escribir nada.
$cli = Buscar-OpenCodeCli
$mv = $(if ($cli) { Motivo-VersionOpenCode $cli } else { '' })
if ($mv) { Write-Host "ERROR: $mv. No se ha cambiado nada."; exit 1 }

# La configuracion se lee antes de escribir nada. Siempre como UTF-8: PowerShell 5.1 la leeria en ANSI y estropearia los acentos.
$cfgDestino = Join-Path $Destino "opencode.json"
$cfg = $null
if (Test-Path -LiteralPath $cfgDestino) {
  try { $cfg = Get-Content -Raw -Encoding UTF8 -LiteralPath $cfgDestino | ConvertFrom-Json } catch { }
  if ($null -eq $cfg) {
    Write-Host "ERROR: $cfgDestino no es JSON valido (PowerShell 5.1 no admite comentarios). Corrigelo y repite. No se ha cambiado nada."
    exit 1
  }
}

# Lista de reserva
$reserva = @{}
$fRes = Join-Path $dirAg "reserva.txt"
if (Test-Path -LiteralPath $fRes) {
  foreach ($l in Get-Content -LiteralPath $fRes) { $l = $l.Trim(); if ($l -and -not $l.StartsWith('#')) { $reserva[$l] = $true } }
}

# Todos los agentes del plugin y los seleccionados
$todos = @{}; $selec = @()
foreach ($d in @('nucleo', 'catalogo', 'extras')) {
  $o = Join-Path $dirAg $d
  if (-not (Test-Path -LiteralPath $o)) { throw "No existe el origen $o" }
  foreach ($f in Get-ChildItem -LiteralPath $o -Filter *.md -File) {
    $n = $f.BaseName
    $todos[$n] = $true
    $quiero = $true
    if ($d -eq 'catalogo' -and $SinCatalogo) { $quiero = $false }
    if ($d -eq 'catalogo' -and $reserva.ContainsKey($n) -and -not $ConReserva) { $quiero = $false }
    if ($d -eq 'extras' -and -not $ConExtras) { $quiero = $false }
    if ($quiero) { $selec += $f }
  }
}

$fecha = Get-Date -Format "yyyy-MM-dd_HHmmss"
$dirAgentes = Join-Path $Destino "agents"
$dirResp = Join-Path (Join-Path $Destino "_respaldo-borrados") $fecha
$dirRespaldo = Join-Path $dirResp "agents"
if ($Simular) { Write-Host "[SIMULACION] No se escribira nada." }
Write-Host "Destino: $Destino"
Write-Host ("Seleccionados: {0} de {1} agentes del plugin (reserva: {2}, extras: {3})." -f $selec.Count, $todos.Count, $(if ($ConReserva) { 'si' } else { 'no' }), $(if ($ConExtras) { 'si' } else { 'no' }))

if (-not $Simular) { New-Item -ItemType Directory -Force $dirAgentes | Out-Null }

$nuevos = 0; $iguales = 0; $sustituidos = 0; $retirados = 0
$nombresSel = @{}
foreach ($f in $selec) {
  $nombresSel[$f.BaseName] = $true
  $dest = Join-Path $dirAgentes $f.Name
  if (Test-Path -LiteralPath $dest) {
    $h1 = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash
    $h2 = (Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash
    if ($h1 -eq $h2) { $iguales++; continue }
    if ($Simular) { Write-Host "[SIMULACION] respaldaria y sustituiria $($f.Name)" }
    else {
      New-Item -ItemType Directory -Force $dirRespaldo | Out-Null
      Copy-Item -LiteralPath $dest -Destination (Join-Path $dirRespaldo $f.Name) -Force
      Copy-Item -LiteralPath $f.FullName -Destination $dest -Force
    }
    $sustituidos++
  } else {
    if ($Simular) { Write-Host "[SIMULACION] copiaria $($f.Name)" }
    else { Copy-Item -LiteralPath $f.FullName -Destination $dest -Force }
    $nuevos++
  }
}

if ($Limpiar) {
  foreach ($n in $todos.Keys) {
    if ($nombresSel.ContainsKey($n)) { continue }
    $dest = Join-Path $dirAgentes ($n + '.md')
    if (-not (Test-Path -LiteralPath $dest)) { continue }
    if ($Simular) { Write-Host "[SIMULACION] retiraria (con respaldo) $n.md" }
    else {
      New-Item -ItemType Directory -Force $dirRespaldo | Out-Null
      Move-Item -LiteralPath $dest -Destination (Join-Path $dirRespaldo ($n + '.md')) -Force
    }
    $retirados++
  }
}
Write-Host "Agentes: $nuevos nuevos, $sustituidos sustituidos (con respaldo), $iguales sin cambios, $retirados retirados (con respaldo)."

# opencode.json
$cfgOrigen = Join-Path $dirOc "opencode.json"
$plantilla = Get-Content -Raw -Encoding UTF8 -LiteralPath $cfgOrigen | ConvertFrom-Json
# Agentes instalados ahora en el destino (o que lo estaran): seleccionados + los del plugin que sigan alli sin -Limpiar.
$instalados = @{}
foreach ($n in $nombresSel.Keys) { $instalados[$n] = $true }
if (-not $Limpiar) {
  foreach ($n in $todos.Keys) { if (Test-Path -LiteralPath (Join-Path $dirAgentes ($n + '.md'))) { $instalados[$n] = $true } }
}
if ($null -ne $cfg) {
  if (-not ($cfg.PSObject.Properties.Name -contains 'agents')) { $cfg | Add-Member -NotePropertyName agents -NotePropertyValue ([pscustomobject]@{}) }
  $cambios = 0
  foreach ($p in $plantilla.agents.PSObject.Properties) {
    $n = $p.Name
    $tiene = $cfg.agents.PSObject.Properties.Name -contains $n
    if ($instalados.ContainsKey($n)) {
      $nuevo = ($p.Value | ConvertTo-Json -Depth 10 -Compress)
      $viejo = if ($tiene) { ($cfg.agents.$n | ConvertTo-Json -Depth 10 -Compress) } else { '' }
      if ($nuevo -ne $viejo) {
        if ($tiene) { $cfg.agents.PSObject.Properties.Remove($n) }
        $cfg.agents | Add-Member -NotePropertyName $n -NotePropertyValue $p.Value
        $cambios++
      }
    } elseif ($tiene) {
      # Agente del plugin no instalado: su entrada sobraria (OpenCode crearia un agente sin instrucciones).
      $cfg.agents.PSObject.Properties.Remove($n)
      $cambios++
    }
  }
  if ($cambios -eq 0) { Write-Host "opencode.json: bloque agents ya al dia." }
  elseif ($Simular) { Write-Host "[SIMULACION] fusionaria $cambios entradas del bloque agents en $cfgDestino (con respaldo)." }
  else {
    New-Item -ItemType Directory -Force $dirResp | Out-Null
    Copy-Item -LiteralPath $cfgDestino -Destination (Join-Path $dirResp "opencode.json") -Force
    $json = $cfg | ConvertTo-Json -Depth 20
    [IO.File]::WriteAllText($cfgDestino, $json, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host "opencode.json: $cambios entradas del bloque agents fusionadas (respaldo en $dirResp)."
  }
} elseif ($Simular) {
  Write-Host "[SIMULACION] copiaria opencode.json (plantilla)."
} else {
  New-Item -ItemType Directory -Force $Destino | Out-Null
  $quitar = @($plantilla.agents.PSObject.Properties.Name | Where-Object { -not $instalados.ContainsKey($_) })
  foreach ($n in $quitar) { $plantilla.agents.PSObject.Properties.Remove($n) }
  [IO.File]::WriteAllText($cfgDestino, ($plantilla | ConvertTo-Json -Depth 20), (New-Object System.Text.UTF8Encoding($false)))
  Write-Host "Copiado opencode.json (plantilla: ajusta el modelo y los proveedores si lo necesitas)."
}

# Marca de version
if (-not $Simular) {
  [IO.File]::WriteAllText((Join-Path $dirAgentes ".capataz-version"), $version, (New-Object System.Text.UTF8Encoding($false)))
}
Write-Host "Version de agentes: $version. Hecho. Arranca con: opencode --agent direccion"
