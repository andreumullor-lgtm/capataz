# ejemplo-aceptacion.ps1 - Script de aceptacion de EJEMPLO. Adaptalo a tu proyecto.
# Se ejecuta FUERA del agente que hizo el trabajo (oc-tarea.ps1 -Aceptacion lo llama con -Proyecto).
# Sale con exit 0 solo si TODAS las comprobaciones pasan; si no, exit 1.
# Imprime PASA/FALLA por cada comprobacion.
param(
  [Parameter(Mandatory)] [string]$Proyecto
)
$ErrorActionPreference = "Stop"
$Proyecto = (Resolve-Path $Proyecto).Path

# --- Adapta estas listas ---
# Ficheros que deben existir (rutas relativas al proyecto).
$ficherosObligatorios = @("README.md")
# Textos que NO deben aparecer en los ficheros de texto del proyecto.
$textosProhibidos = @("TODO-BORRAR", "lorem ipsum")
# Extensiones de ficheros donde se busca el texto prohibido.
$extensiones = @("*.md", "*.txt", "*.html", "*.js", "*.ps1")
# Carpetas que se ignoran en la busqueda.
$ignorar = @("_respaldo-borrados", "node_modules", ".git", "aceptacion")

$fallos = 0

# Comprobacion 1: existencia de ficheros.
foreach ($f in $ficherosObligatorios) {
  if (Test-Path -LiteralPath (Join-Path $Proyecto $f)) { "PASA  existe $f" }
  else { "FALLA no existe $f"; $fallos++ }
}

# Comprobacion 2: texto prohibido ausente.
$archivos = Get-ChildItem -Path $Proyecto -Recurse -File -Include $extensiones -ErrorAction SilentlyContinue |
  Where-Object {
    $ruta = $_.FullName.Substring($Proyecto.Length)
    -not ($ignorar | Where-Object { $ruta -match ('[\\/]' + [regex]::Escape($_) + '[\\/]') })
  }
foreach ($t in $textosProhibidos) {
  $hallado = @($archivos | Select-String -SimpleMatch -Pattern $t -List)
  if ($hallado.Count -eq 0) { "PASA  sin texto prohibido '$t'" }
  else {
    "FALLA texto prohibido '$t' en: " + (($hallado | ForEach-Object { $_.Path }) -join ", ")
    $fallos++
  }
}

if ($fallos -eq 0) { "RESULTADO: PASA"; exit 0 }
else { "RESULTADO: FALLA ($fallos comprobaciones)"; exit 1 }
