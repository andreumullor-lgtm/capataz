# aceptacion-plugin.ps1 - Comprobaciones repetibles de la distribucion. Exit 0 solo si todo pasa.
#  (b) frontmatter de todos los agentes: solo name/description/mode, parseable, name == archivo, sin duplicados,
#      sin 'tools:' ni 'color:' ni BOM; sin agentes council-*.
#  (d) busqueda recursiva (sin distinguir mayusculas) de datos personales y secretos.
# Uso: powershell -ExecutionPolicy Bypass -File tools\aceptacion-plugin.ps1 [-Raiz <dir>]
param([string]$Raiz = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = "Stop"
$Raiz = (Resolve-Path $Raiz).Path
$fallos = 0
function Falla($m) { Write-Host "FALLA $m"; $script:fallos++ }

# ---------- (b) frontmatter ----------
$pl = "plugins\capataz"
$dirs = @("$pl\opencode\agents\nucleo", "$pl\opencode\agents\catalogo", "$pl\opencode\agents\extras")
$nombres = @{}; $total = 0
$reEncabezado = "(?s)\A---\n(?<n>name: (?<nombre>[a-z0-9]+(?:-[a-z0-9]+)*)\n)(?<d>description: '(?:[^']|'')+'\n)(?<m>mode: (?<modo>primary|subagent)\n)---\n"
foreach ($d in $dirs) {
  $p = Join-Path $Raiz $d
  if (-not (Test-Path $p)) { Falla "no existe $d"; continue }
  $n = 0
  foreach ($f in Get-ChildItem $p -Filter *.md -File) {
    $n++; $total++
    $bytes = [IO.File]::ReadAllBytes($f.FullName)
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { Falla "BOM en $($f.Name)" }
    $t = [Text.Encoding]::UTF8.GetString($bytes)
    $m = [regex]::Match($t, $reEncabezado)
    if (-not $m.Success) { Falla "frontmatter no valido (formato estricto) en $d\$($f.Name)"; continue }
    $slug = $m.Groups['nombre'].Value
    if ($slug -ne [IO.Path]::GetFileNameWithoutExtension($f.Name)) { Falla "name '$slug' != archivo $($f.Name)" }
    if ($nombres.ContainsKey($slug)) { Falla "name duplicado: $slug" } else { $nombres[$slug] = $d }
    $esPrimary = $m.Groups['modo'].Value -eq 'primary'
    if ($esPrimary -and $slug -ne 'direccion') { Falla "primary inesperado: $slug" }
    if ($slug -eq 'direccion' -and -not $esPrimary) { Falla "direccion no es primary" }
    if ($slug -like 'council-*') { Falla "agente council-* presente: $slug" }
    if ($m.Groups['d'].Value -match "^description: '\s*'") { Falla "description vacia en $slug" }
  }
  Write-Host "INFO  $d : $n agentes"
}
Write-Host "INFO  total agentes: $total, nombres unicos: $($nombres.Count)"
if ($total -ne 322) { Falla "se esperaban 322 agentes y hay $total" }
if ($nombres.Count -ne 322) { Falla "se esperaban 322 nombres unicos y hay $($nombres.Count)" }
if (Test-Path (Join-Path $Raiz "$pl\agents")) { Falla "existe la carpeta agents\ dentro del plugin (los agentes no deben cargarse en Claude)" }
if (-not $nombres.ContainsKey('direccion')) { Falla "falta direccion" }

# JSON validos
foreach ($j in @(".claude-plugin\marketplace.json", "$pl\.claude-plugin\plugin.json", "$pl\hooks\hooks.json", "$pl\opencode\opencode.json", "$pl\opencode\service.json")) {
  try { Get-Content -Raw -Encoding UTF8 (Join-Path $Raiz $j) | ConvertFrom-Json | Out-Null } catch { Falla "JSON no valido: $j" }
}

# Lista de reserva: nombres existentes en el catalogo
$fRes = Join-Path $Raiz "$pl\opencode\agents\reserva.txt"
if (-not (Test-Path $fRes)) { Falla "falta reserva.txt" } else {
  $cat = @(Get-ChildItem (Join-Path $Raiz "$pl\opencode\agents\catalogo") -Filter *.md | ForEach-Object { $_.BaseName })
  $nRes = 0
  foreach ($l in Get-Content $fRes) { $l = $l.Trim(); if (-not $l -or $l.StartsWith('#')) { continue }; $nRes++; if ($cat -notcontains $l) { Falla "reserva.txt cita '$l', que no esta en el catalogo" } }
  Write-Host "INFO  reserva: $nRes agentes"
}
# version.json: en que version del plugin cambiaron los agentes por ultima vez (la usa el control de arranque para pedir reinstalarlos)
$textoAgentes = New-Object System.Text.StringBuilder
$dirAg = Join-Path $Raiz "$pl\opencode\agents"
$deAgentes = @(foreach ($d in @('nucleo', 'catalogo', 'extras')) { Get-ChildItem (Join-Path $dirAg $d) -Filter *.md -File | ForEach-Object { "$d/$($_.Name)" } }) + 'reserva.txt'
[Array]::Sort($deAgentes, [StringComparer]::Ordinal)
foreach ($a in $deAgentes) { [void]$textoAgentes.Append($a + "`n" + [IO.File]::ReadAllText((Join-Path $dirAg $a)).Replace("`r`n", "`n") + "`n") }
$ocTexto = [IO.File]::ReadAllText((Join-Path $Raiz "$pl\opencode\opencode.json")).Replace("`r`n", "`n")
[void]$textoAgentes.Append($ocTexto.Substring($ocTexto.IndexOf("`n  `"agents`": {")).Trim())
$huella = ([BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($textoAgentes.ToString()))) -replace '-', '').ToLower()
$va = Get-Content -Raw -Encoding UTF8 (Join-Path $dirAg 'version.json') | ConvertFrom-Json
if ($va.sha256 -ne $huella) { Falla "los agentes o sus permisos han cambiado: pon en opencode\agents\version.json la version que se va a publicar y sha256 $huella" }

# opencode.json: cada agente del plugin tiene entrada salvo los que usan el modelo de la tarea; las hojas no lanzan subagentes
$ocj = Get-Content -Raw -Encoding UTF8 (Join-Path $Raiz "$pl\opencode\opencode.json") | ConvertFrom-Json
$conModeloTarea = @('direccion', 'jefe-d01-direccion', 'jefe-d05-ingenieria', 'jefe-d15-diseno')
foreach ($slug in $nombres.Keys) {
  $e = $ocj.agents.$slug
  if (-not $e) { if ($conModeloTarea -notcontains $slug) { Falla "opencode.json sin entrada para $slug" }; continue }
  if ($nombres[$slug] -notlike '*nucleo') {
    $okDeny = @($e.permissions | Where-Object { $_.action -eq 'subagent' -and $_.resource -eq '*' -and $_.effect -eq 'deny' }).Count -gt 0
    if (-not $okDeny) { Falla "$slug (hoja) puede lanzar subagentes" }
  }
}
# Direccion y jefes: primera regla deny '*' y permiso para jefes y comites (filtro por departamento)
foreach ($slug in @($nombres.Keys | Where-Object { $_ -eq 'direccion' -or $_ -like 'jefe-*' })) {
  $pp = @($ocj.agents.$slug.permissions)
  if ($pp.Count -lt 3 -or $pp[0].resource -ne '*' -or $pp[0].effect -ne 'deny') { Falla "$slug sin filtro de subagentes (primera regla deny '*')" ; continue }
  foreach ($r in @('jefe-*', 'comite-*')) { if (@($pp | Where-Object { $_.resource -eq $r -and $_.effect -eq 'allow' }).Count -eq 0) { Falla "$slug no puede lanzar $r" } }
}
foreach ($k in $ocj.agents.PSObject.Properties.Name) { if (-not $nombres.ContainsKey($k)) { Falla "opencode.json cita '$k', que no es un agente del plugin" } }

# Verificacion adicional con js-yaml, si esta disponible (opcional)
$node = Get-Command node -ErrorAction SilentlyContinue
if ($node) {
  $js = @'
const fs=require('fs'),path=require('path');let y;try{y=require('js-yaml')}catch(e){console.log('SKIP js-yaml no disponible');process.exit(0)}
let bad=0,n=0;for(const d of process.argv.slice(2)){for(const f of fs.readdirSync(d).filter(x=>x.endsWith('.md'))){n++;
const m=fs.readFileSync(path.join(d,f),'utf8').match(/^---\n([\s\S]*?)\n---\n/);try{const o=y.load(m[1]);
const k=Object.keys(o).sort().join(',');if(k!=='description,mode,name'||typeof o.description!=='string'||!o.description)throw new Error('claves '+k)}catch(e){bad++;console.log('YAML '+f+': '+e.message)}}}
console.log('js-yaml: '+n+' parseados, '+bad+' con error');process.exit(bad?1:0)
'@
  $tmp = Join-Path ([IO.Path]::GetTempPath()) ("yamlcheck-" + [guid]::NewGuid().ToString('N') + ".js")
  Set-Content -LiteralPath $tmp -Value $js -Encoding UTF8
  $salida = & node $tmp (Join-Path $Raiz "$pl\opencode\agents\nucleo") (Join-Path $Raiz "$pl\opencode\agents\catalogo") (Join-Path $Raiz "$pl\opencode\agents\extras") 2>&1
  $salida | ForEach-Object { Write-Host "INFO  $_" }
  if ($LASTEXITCODE -ne 0) { Falla "js-yaml reporta errores" }
  Remove-Item -LiteralPath $tmp -Force
}

# ---------- (d) datos personales y secretos ----------
# Los patrones se construyen por trozos para que este script no se detecte a si mismo.
$patrones = @(
  ('@' + 'gmail'), ('nv' + 'api-'), ('sk' + '-ant'), ('gh' + 'p_'),
  ('C:' + '\\Users\\(?!\[NOMBRE\])'), ('C:' + '/Users/(?!\[NOMBRE\])'), ('C:' + '\\\\Users\\\\(?!\[NOMBRE\])')
)
# Patrones privados opcionales (nombres propios, proyectos): un patron por linea en el fichero
# indicado por la variable de entorno PATRONES_PRIVADOS. Ese fichero NO forma parte del repositorio.
if ($env:PATRONES_PRIVADOS -and (Test-Path $env:PATRONES_PRIVADOS)) {
  $patrones += @(Get-Content -LiteralPath $env:PATRONES_PRIVADOS | Where-Object { $_.Trim() -ne '' } | ForEach-Object { [regex]::Escape($_.Trim()) })
}
$coincidencias = 0
$archivos = Get-ChildItem $Raiz -Recurse -File -Force | Where-Object { $_.FullName -notmatch '[\\/](\.git|node_modules|_respaldo-borrados)[\\/]' -and $_.FullName -notmatch '[\\/]tools[\\/](genericizar|convertir-agentes)\.mjs$' }
$propietario = (Get-Content (Join-Path $Raiz '.claude-plugin\marketplace.json') -Raw | ConvertFrom-Json).owner.name
$permitenPropietario = @('marketplace.json', 'plugin.json', 'LICENSE', 'README.md')
foreach ($a in $archivos) {
  $t = [Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes($a.FullName))
  if ($permitenPropietario -contains $a.Name) { $t = $t -replace [regex]::Escape($propietario), '' }
  foreach ($p in $patrones) {
    $mm = [regex]::Matches($t, $p, 'IgnoreCase')
    if ($mm.Count -gt 0) { Falla "patron '$p' en $($a.FullName.Substring($Raiz.Length + 1)) ($($mm.Count))"; $coincidencias += $mm.Count }
  }
}
Write-Host "INFO  archivos escaneados: $($archivos.Count); coincidencias de datos personales/secretos: $coincidencias"

# ---------- (e) estructura del plugin y control de arranque ----------
foreach ($f in @("$pl\.claude-plugin\icon.png", "$pl\README.md", "$pl\skills\orquestar-con-opencode\SKILL.md", "$pl\scripts\gate-opencode.ps1", "$pl\scripts\oc-tarea.ps1", "$pl\scripts\instalar-agentes-opencode.ps1", "$pl\scripts\comun.ps1", "$pl\templates\prompt-tarea.md", "$pl\templates\aceptacion-ejemplo.ps1", "$pl\opencode\agents\catalogo\LICENSE-agency-agents.txt")) {
  if (-not (Test-Path (Join-Path $Raiz $f))) { Falla "falta $f" }
}
try {
  $hj = Get-Content -Raw -Encoding UTF8 (Join-Path $Raiz "$pl\hooks\hooks.json") | ConvertFrom-Json
  if (-not $hj.hooks.SessionStart) { Falla "hooks.json sin SessionStart" }
  if ($hj.hooks.PreToolUse) { Falla "hooks.json no debe tener PreToolUse" }
} catch { Falla "hooks.json no valido" }
$pg = Join-Path $Raiz "tools\prueba-gate.ps1"
if (Test-Path $pg) {
  $salidaGate = & (Get-Process -Id $PID).Path -NoProfile -ExecutionPolicy Bypass -File $pg -Raiz $Raiz 2>&1
  $salidaGate | ForEach-Object { Write-Host "INFO  $_" }
  if ($LASTEXITCODE -ne 0) { Falla "prueba-gate.ps1 falla" }
} else { Falla "falta tools\prueba-gate.ps1" }

if ($fallos -eq 0) { Write-Host "ACEPTACION=OK"; exit 0 } else { Write-Host "ACEPTACION=FALLA ($fallos)"; exit 1 }