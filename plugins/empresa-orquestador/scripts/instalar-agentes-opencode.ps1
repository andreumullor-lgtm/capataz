# instalar-agentes-opencode.ps1 - Instala los agentes del plugin en la configuracion de OpenCode.
# ATENCION: MODIFICA la configuracion de OpenCode del usuario. Claude debe pedir permiso al usuario antes de ejecutarlo.
# Uso (Windows PowerShell 5.1 o PowerShell 7 en Windows, macOS y Linux):
#   ./scripts/instalar-agentes-opencode.ps1 [-Destino <dir>] [-SinCatalogo] [-ConExtras] [-Simular]
# -Destino      Carpeta de configuracion de OpenCode (por defecto $env:OPENCODE_CONFIG_DIR o ~/.config/opencode).
# -SinCatalogo  Copia solo el nucleo, sin el catalogo.
# -ConExtras    Copia tambien el pack opcional 'extras' (agentes especificos de Espana y de webs concretas).
# -Simular      Solo imprime lo que haria; no escribe nada.
# Origen (relativo al script): ../opencode/agents/{nucleo,catalogo,extras}.
# Copia plana a <Destino>/agents/. Si un agente existe con contenido distinto, lo respalda antes en
# <Destino>/_respaldo-borrados/<fecha>/agents/. opencode.json solo se copia si no existe (nunca pisa).
# No imprime claves ni lee variables de entorno de credenciales. Fichero solo ASCII.
param(
  [string]$Destino = "",
  [switch]$SinCatalogo,
  [switch]$ConExtras,
  [switch]$Simular
)
$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot 'comun.ps1')
if (-not $Destino) { $Destino = Obtener-ConfigOpenCode }
$raiz = Split-Path -Parent $PSScriptRoot
$dirAg = Join-Path (Join-Path $raiz "opencode") "agents"
$origenes = @(Join-Path $dirAg "nucleo")
if (-not $SinCatalogo) { $origenes += (Join-Path $dirAg "catalogo") }
if ($ConExtras) { $origenes += (Join-Path $dirAg "extras") }
foreach ($o in $origenes) { if (-not (Test-Path -LiteralPath $o)) { throw "No existe el origen $o" } }

$fecha = Get-Date -Format "yyyy-MM-dd"
$dirAgentes = Join-Path $Destino "agents"
$dirRespaldo = Join-Path (Join-Path (Join-Path $Destino "_respaldo-borrados") $fecha) "agents"
if ($Simular) { Write-Host "[SIMULACION] No se escribira nada." }
Write-Host "Destino: $Destino"

if (-not $Simular) { New-Item -ItemType Directory -Force $dirAgentes | Out-Null }

$nuevos = 0; $iguales = 0; $sustituidos = 0
foreach ($o in $origenes) {
  foreach ($f in Get-ChildItem -LiteralPath $o -Filter *.md -File) {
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
}
Write-Host "Agentes: $nuevos nuevos, $sustituidos sustituidos (con respaldo), $iguales sin cambios."

$cfgOrigen = Join-Path (Join-Path $raiz "opencode") "opencode.json"
$cfgDestino = Join-Path $Destino "opencode.json"
if (Test-Path -LiteralPath $cfgDestino) {
  Write-Host "AVISO: ya existe $cfgDestino; no se sobrescribe. Revisa a mano 'default_agent' y 'experimental.subagent_depth' en $cfgOrigen."
} elseif ($Simular) {
  Write-Host "[SIMULACION] copiaria opencode.json (plantilla con placeholders: rellena modelo y claves por variable de entorno)."
} else {
  New-Item -ItemType Directory -Force $Destino | Out-Null
  Copy-Item -LiteralPath $cfgOrigen -Destination $cfgDestino
  Write-Host "Copiado opencode.json (plantilla con placeholders: ajusta modelo, proveedores y claves)."
}
Write-Host "Hecho. Arranca con: opencode --agent direccion"
