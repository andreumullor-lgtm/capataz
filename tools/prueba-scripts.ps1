# prueba-scripts.ps1 - Pruebas de los scripts del plugin con un OpenCode falso. No gasta modelos ni usa la red.
# Trabaja en una carpeta temporal con una copia de los scripts y con su propia configuracion de OpenCode.
# Imprime PASA/FALLA por caso. Exit 0 solo si todos pasan. Necesita Node.js. Dura algo mas de un minuto. Fichero solo ASCII.
# Uso: powershell -NoProfile -ExecutionPolicy Bypass -File tools/prueba-scripts.ps1 [-Raiz <dir>]
param([string]$Raiz = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = 'Stop'
$esWindows = ($PSVersionTable.PSVersion.Major -lt 6) -or $IsWindows
$ps = (Get-Process -Id $PID).Path
$node = Get-Command node -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $node) { Write-Host 'PRUEBA-SCRIPTS=FALLA (hace falta Node.js)'; exit 1 }
$plugin = Join-Path (Join-Path (Resolve-Path -LiteralPath $Raiz).Path 'plugins') 'capataz'
$utf8 = New-Object System.Text.UTF8Encoding($false)
$script:fallos = 0
function Caso([string]$nombre, [bool]$cond, $detalle = '') {
  if ($cond) { Write-Host "PASA  $nombre" }
  else { Write-Host "FALLA $nombre"; if ($detalle) { Write-Host ('      ' + ((@($detalle) | Select-Object -Last 8) -join "`n      ")) }; $script:fallos++ }
}

# ---------- entorno aislado ----------
$t = Join-Path ([IO.Path]::GetTempPath()) ('capataz-prueba-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$dirs = @{}
foreach ($d in @('bin', 'cfg', 'logs', 'proy', 'tmp', 'tmp2', 'visto', 'inst')) { $dirs[$d] = Join-Path $t $d; New-Item -ItemType Directory -Force $dirs[$d] | Out-Null }
Copy-Item -LiteralPath $plugin -Destination (Join-Path $t 'plugin') -Recurse
$scripts = Join-Path (Join-Path $t 'plugin') 'scripts'
$agentes = Join-Path $dirs.cfg 'agents'
New-Item -ItemType Directory -Force $agentes | Out-Null
[IO.File]::WriteAllText((Join-Path $agentes 'direccion.md'), 'x')
$version = (Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path (Join-Path (Join-Path $t 'plugin') '.claude-plugin') 'plugin.json') | ConvertFrom-Json).version
[IO.File]::WriteAllText((Join-Path $agentes '.capataz-version'), $version)

# OpenCode falso: apunta cada llamada (argumentos en args.txt) y guarda el ultimo mensaje recibido.
#   FALSO_MODO=rechazo|cuelgue simula un proxy caido. FALSO_VIEJO=1 simula una version que no sabe crear sesiones con --session.
#   FALSO_FALLA=<modelo>=limite|reintentos hace fallar la tarea con ese modelo despues de haber trabajado.
$js = @'
#!/usr/bin/env node
const fs = require('fs'), path = require('path');
const a = process.argv.slice(2), msg = a[a.length - 1], d = process.env.FALSO_DIR, modo = process.env.FALSO_MODO;
const valor = n => a.includes(n) ? a[a.indexOf(n) + 1] : '';
if (msg === '--help') {
  console.log('  --session, -s string      Session ID to continue' + (process.env.FALSO_VIEJO ? '' : ', or to create if it does not exist'));
  process.exit(0);
}
if (msg === '--version') { console.log(process.env.FALSO_V1 ? '1.19.6' : 'opencode v2.5.0'); process.exit(0); }
fs.appendFileSync(path.join(d, 'llamadas.txt'), 'x');
const tarea = msg !== 'Responde solo OK';
if (tarea) fs.appendFileSync(path.join(d, 'args.txt'), JSON.stringify({ modelo: valor('--model'), sesion: valor('--session'), msg }) + '\n');
const [malo, fallo] = (process.env.FALSO_FALLA || '').split('=');
if (tarea && malo && valor('--model') === malo) {
  console.log('$ echo hecho > paso1.txt');
  if (fallo === 'limite') { console.error('\x1b[91m\x1b[1mError: \x1b[0mFree usage limit reached. Connect a provider.'); process.exitCode = 1; }
  else { let n = 1; setInterval(() => console.error('\x1b[93m\x1b[1m! \x1b[0mretrying (attempt ' + (++n) + '): Too Many Requests'), 200); }
} else if (modo) {
  console.error('Error: connect ECONNREFUSED 127.0.0.1:8787');
  if (modo === 'cuelgue') setTimeout(() => {}, 120000); else process.exitCode = 1;
} else {
  if (tarea) fs.writeFileSync(path.join(d, 'mensaje.txt'), msg);
  console.log('OK');
}
'@
if ($esWindows) {
  [IO.File]::WriteAllText((Join-Path $dirs.bin 'falso.js'), $js, $utf8)
  [IO.File]::WriteAllText((Join-Path $dirs.bin 'opencode.cmd'), "@echo off`r`nnode `"%~dp0falso.js`" %*`r`n")
} else {
  $f = Join-Path $dirs.bin 'opencode'
  [IO.File]::WriteAllText($f, ($js -replace "`r", ''), $utf8)
  & chmod +x $f
}
. (Join-Path $scripts 'comun.ps1')
$nombresEnv = @('PATH', 'LOCALAPPDATA', 'APPDATA', 'TEMP', 'TMP', 'TMPDIR', 'OPENCODE_CONFIG_DIR', 'FALSO_DIR', 'FALSO_MODO', 'FALSO_FALLA', 'FALSO_VIEJO', 'FALSO_V1', 'OC_TAREA_NIVEL', 'CAPATAZ_DATOS')
$envPrevio = @{}
foreach ($n in $nombresEnv) { $envPrevio[$n] = [Environment]::GetEnvironmentVariable($n) }

function Correr([string]$nombre, [string[]]$argumentos) {
  # Con limite de 60 s por llamada: un script que no acaba es un fallo, no una prueba colgada.
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $ps
  $psi.Arguments = (@('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $scripts $nombre)) + $argumentos | ForEach-Object { '"' + $_.Replace('"', '\"') + '"' }) -join ' '
  $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
  $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
  $p = [Diagnostics.Process]::Start($psi)
  $tO = $p.StandardOutput.ReadToEndAsync(); $tE = $p.StandardError.ReadToEndAsync()
  if (-not $p.WaitForExit(60000)) { Detener-Arbol $p.Id; return @{ salida = @('sin terminar en 60 s'); codigo = -1 } }
  $p.WaitForExit()
  return @{ salida = @(($tO.Result + "`n" + $tE.Result) -split "`r?`n" | Where-Object { $_ }); codigo = $p.ExitCode }
}
function Tarea([string[]]$mas) { return (Correr 'oc-tarea.ps1' (@('-Proyecto', $dirs.proy, '-Prompt', $prompt, '-Registros', $dirs.logs) + $mas)) }
function Arrancar([string]$nombre, [string]$argumentos) {
  $op = @{}; if ($esWindows) { $op.WindowStyle = 'Hidden' }
  $p = Start-Process -FilePath $ps -PassThru @op -RedirectStandardOutput (Join-Path $t "$nombre.out") -RedirectStandardError (Join-Path $t "$nombre.err") -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $scripts $nombre) + '" ' + $argumentos)
  $null = $p.Handle
  return $p
}
function Escribir([string]$ruta, [string]$texto) { [IO.File]::WriteAllText($ruta, $texto, $utf8) }

$procesos = @()
try {
  $env:PATH = $dirs.bin + [IO.Path]::PathSeparator + $env:PATH
  $env:LOCALAPPDATA = Join-Path $t 'local'; $env:APPDATA = Join-Path $t 'roaming'
  $env:OPENCODE_CONFIG_DIR = $dirs.cfg
  $env:FALSO_MODO = $null; $env:FALSO_FALLA = $null; $env:FALSO_VIEJO = $null; $env:FALSO_V1 = $null; $env:OC_TAREA_NIVEL = $null
  $datos = Join-Path $t 'datos'; $env:CAPATAZ_DATOS = $datos
  $antes = @(Get-ChildItem -LiteralPath $scripts | ForEach-Object { $_.Name })

  # --- Casos lentos, en segundo plano ---
  # Control de arranque con un OpenCode que avisa de conexion rechazada y se queda colgado.
  $env:TEMP = $dirs.tmp2; $env:TMP = $dirs.tmp2; $env:TMPDIR = $dirs.tmp2; $env:FALSO_DIR = $dirs.tmp2; $env:FALSO_MODO = 'cuelgue'
  $relojGate = [Diagnostics.Stopwatch]::StartNew()
  $pGate = Arrancar 'gate-opencode.ps1' '-Modo tarea'; $procesos += $pGate
  $env:TEMP = $dirs.tmp; $env:TMP = $dirs.tmp; $env:TMPDIR = $dirs.tmp; $env:FALSO_DIR = $dirs.visto; $env:FALSO_MODO = $null
  # Bucle pausado desde el principio: el fallo aparecia a los 40 s. Queda un PARAR de una ejecucion anterior.
  $dirBucle = Join-Path (Join-Path $datos 'bucles') 'b'
  New-Item -ItemType Directory -Force $dirBucle | Out-Null
  Escribir (Join-Path $dirBucle 'PAUSA') ''
  Escribir (Join-Path $dirBucle 'PARAR') ''
  $logBucle = Join-Path $dirBucle 'bucle.log'
  $relojBucle = [Diagnostics.Stopwatch]::StartNew()
  $pBucle = Arrancar 'oc-bucle.ps1' ('-Nombre b -Proyecto "' + $dirs.proy + '"'); $procesos += $pBucle

  # --- Prompt ---
  $prompt = Join-Path $t 'prompt.md'
  Escribir $prompt "Primera linea`r`nSegunda: 100% & `"comillas`" > salida`r`nTercera"
  $r = Tarea @()
  $msg = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $dirs.visto 'mensaje.txt')
  # Por cmd.exe el mensaje no puede llevar saltos de linea: vale el texto completo o la ruta del prompt.
  Caso 'el agente recibe el prompt completo (o la ruta para leerlo)' ($r.codigo -eq 0 -and ($msg -match 'Tercera' -or $msg.Contains($prompt))) @("mensaje recibido: $msg")

  # --- Respaldo ---
  $a = Join-Path $dirs.proy 'a.txt'; $src = Join-Path $dirs.proy 'src'
  New-Item -ItemType Directory -Force (Join-Path $src 'sub') | Out-Null
  Escribir $a 'ORIGINAL'; Escribir (Join-Path $src 'm.js') 'm'; Escribir (Join-Path (Join-Path $src 'sub') 'n.js') 'n'
  $resp = Join-Path $dirs.proy '_respaldo-borrados'
  $null = Tarea @('-Respaldar', 'a.txt,src'); Escribir $a 'CAMBIADO'; $null = Tarea @('-Respaldar', 'a.txt,src')
  $copias = @(Get-ChildItem -LiteralPath $resp -Recurse -File -Filter a.txt | ForEach-Object { Get-Content -Raw -LiteralPath $_.FullName })
  Caso 'dos tareas el mismo dia conservan las dos copias' ($copias.Count -eq 2 -and $copias -contains 'ORIGINAL' -and $copias -contains 'CAMBIADO') $copias
  $rutas = @(Get-ChildItem -LiteralPath $resp -Recurse -File -Filter m.js | ForEach-Object { $_.FullName })
  Caso 'respaldar dos veces una carpeta no la anida' ($rutas.Count -eq 2 -and -not ($rutas -match 'src[\\/]src')) $rutas
  Remove-Item -LiteralPath $resp -Recurse -Force
  $r = Tarea @('-Respaldar', 'src/m.js,src')
  $rutas = @(Get-ChildItem -LiteralPath $resp -Recurse -File | ForEach-Object { $_.FullName })
  Caso 'respaldar un archivo y despues su carpeta no la anida' ($r.codigo -eq 0 -and $rutas.Count -eq 2 -and -not ($rutas -match 'src[\\/]src')) $rutas
  $r = Tarea @('-Respaldar', '.')
  $ult = Get-ChildItem -LiteralPath $resp -Directory | Sort-Object LastWriteTime | Select-Object -Last 1
  Caso 'se puede respaldar el proyecto entero' ($r.codigo -eq 0 -and (Test-Path -LiteralPath (Join-Path $ult.FullName 'a.txt')) -and -not (Test-Path -LiteralPath (Join-Path $ult.FullName '_respaldo-borrados'))) $r.salida
  Remove-Item -LiteralPath (Join-Path $dirs.visto 'mensaje.txt') -Force
  $r = Tarea @('-Respaldar', '..')
  Caso 'una carpeta que contiene el proyecto se rechaza antes de lanzar' ($r.codigo -ne 0 -and -not (Test-Path -LiteralPath (Join-Path $dirs.visto 'mensaje.txt')) -and (($r.salida -join ' ') -match 'contiene')) $r.salida

  # --- Titulo ---
  $r = Tarea @('-Titulo', 'web: arreglar a/b "x" & c')
  Caso 'un titulo con caracteres no validos en archivos funciona' ($r.codigo -eq 0) $r.salida

  # --- Aceptacion ---
  $ac = Join-Path $t 'aceptacion.ps1'
  Escribir $ac 'param($Proyecto) node -e "console.error(''aviso inocuo'')"; "comprobado"; exit 0'
  $r = Tarea @('-Aceptacion', $ac)
  Caso 'una aceptacion correcta que escribe avisos en stderr cuenta como OK' ($r.codigo -eq 0 -and ($r.salida -match 'ACEPTACION=OK')) $r.salida
  Escribir $ac 'param($Proyecto) node -e "console.error(''fallo'')"; exit 7'
  $r = Tarea @('-Aceptacion', $ac)
  Caso 'una aceptacion con exit distinto de 0 sigue siendo FALLIDA' ($r.codigo -eq 1 -and ($r.salida -match 'ACEPTACION=FALLIDA \(exit 7\)')) $r.salida

  # --- Visor ---
  Escribir $ac 'param($Proyecto) Start-Sleep -Seconds 5; "comprobado"; exit 0'
  $dirVisor = Join-Path $t 'visor'; New-Item -ItemType Directory -Force $dirVisor | Out-Null
  $pT = Arrancar 'oc-tarea.ps1' ('-Proyecto "' + $dirs.proy + '" -Prompt "' + $prompt + '" -Registros "' + $dirVisor + '" -Aceptacion "' + $ac + '"'); $procesos += $pT
  $reloj = [Diagnostics.Stopwatch]::StartNew(); $log = $null
  while (-not $log -and $reloj.Elapsed.TotalSeconds -lt 60) { Start-Sleep -Milliseconds 200; $log = Get-ChildItem -LiteralPath $dirVisor -Filter *.log | Select-Object -First 1 }
  $r = Correr 'ver-tareas.ps1' @('-Log', $log.FullName)
  Caso 'el visor espera al resultado de la aceptacion' (($r.salida -join ' ') -match 'ACEPTACION=OK') $r.salida
  $null = $pT.WaitForExit(30000)
  $r = Tarea @('-TiempoMax', '0')
  $log = Get-ChildItem -LiteralPath $dirs.logs -Filter *.log | Sort-Object LastWriteTime | Select-Object -Last 1
  $ultima = @(Get-Content -LiteralPath $log.FullName)[-1]
  Caso 'una tarea sin tiempo deja linea final en el registro (el visor se cierra)' ($r.codigo -eq 124 -and $ultima -eq '[oc-tarea] FIN exit=124') @("exit $($r.codigo); ultima linea: $ultima")

  # --- Limite de la aceptacion ---
  Escribir $ac 'param($Proyecto) "empiezo"; Start-Sleep -Seconds 50; exit 0'
  $reloj = [Diagnostics.Stopwatch]::StartNew()
  $r = Tarea @('-Aceptacion', $ac, '-TiempoAceptacion', '3')
  Caso 'una aceptacion colgada se corta y cuenta como FALLIDA' ($r.codigo -eq 1 -and $reloj.Elapsed.TotalSeconds -lt 40 -and ($r.salida -match 'ACEPTACION=FALLIDA') -and ($r.salida -match 'limite de 3 s')) $r.salida

  # --- Modelos y relevo ---
  $argsF = Join-Path $dirs.visto 'args.txt'
  function Llamadas { @(Get-Content -LiteralPath $argsF -Encoding UTF8 | ForEach-Object { $_ | ConvertFrom-Json }) }
  Remove-Item -LiteralPath $argsF -Force; $null = Tarea @()
  Caso 'sin capataz.json se usa la cadena por defecto' (@(Llamadas)[0].modelo -eq 'nvidia/nvidia/nemotron-3-ultra-550b-a55b') (Get-Content -LiteralPath $argsF)
  $conf = Join-Path $dirs.cfg 'capataz.json'
  Escribir $conf '{"modelos":["uno/a","dos/b"]}'
  foreach ($falla in @('limite', 'reintentos')) {
    Remove-Item -LiteralPath $argsF -Force; $env:FALSO_FALLA = "uno/a=$falla"
    $r = Tarea @(); $l = @(Llamadas)
    Caso "relevo tras '$falla': el segundo modelo continua la misma sesion" ($r.codigo -eq 0 -and $l.Count -eq 2 -and $l[0].modelo -eq 'uno/a' -and $l[1].modelo -eq 'dos/b' -and $l[0].sesion -match '^ses_\w+$' -and $l[1].sesion -eq $l[0].sesion -and $l[1].msg -match 'Continuala' -and $l[1].msg.Contains($prompt)) (@(Get-Content -LiteralPath $argsF) + $r.salida)
  }
  Remove-Item -LiteralPath $argsF -Force; $env:FALSO_FALLA = 'uno/a=limite'; $env:FALSO_VIEJO = '1'
  $r = Tarea @(); $l = @(Llamadas); $env:FALSO_VIEJO = $null; $env:FALSO_FALLA = $null
  Caso 'con un OpenCode que no crea sesiones, avisa al segundo modelo y no usa --session' ($r.codigo -eq 0 -and $l.Count -eq 2 -and -not $l[1].sesion -and $l[1].msg -match 'no lo repitas') (@(Get-Content -LiteralPath $argsF) + $r.salida)
  Remove-Item -LiteralPath $argsF -Force; $null = Tarea @('-Ligera')
  Caso '-Ligera usa el ultimo principal si capataz.json no dice otro' (@(Llamadas)[0].modelo -eq 'dos/b') (Get-Content -LiteralPath $argsF)
  Escribir $conf '{"modelos":["sin-barra"]}'; $r = Tarea @()
  Caso 'un modelo mal escrito en capataz.json se rechaza con el motivo' ($r.codigo -eq 2 -and (($r.salida -join ' ') -match 'sin-barra')) $r.salida
  Remove-Item -LiteralPath $conf -Force
  $sobra = @(Get-ChildItem -LiteralPath $scripts | ForEach-Object { $_.Name } | Where-Object { $antes -notcontains $_ })
  Caso 'no se escribe nada en la carpeta del plugin' ($sobra.Count -eq 0 -and (Test-Path -LiteralPath (Join-Path $datos 'cola'))) $sobra

  # --- Control de arranque ---
  $cache = Join-Path $dirs.tmp 'capataz-gate.json'; $llamadas = Join-Path $dirs.visto 'llamadas.txt'
  foreach ($f in @($cache, $llamadas)) { if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force } }
  $r = Correr 'gate-opencode.ps1' @('-Modo', 'sesion')
  Caso 'al iniciar sesion no llama a ningun modelo' ($r.salida.Count -eq 0 -and -not (Test-Path -LiteralPath $llamadas)) $r.salida
  $marca = Join-Path $agentes '.capataz-version'
  $vAg = (Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path (Join-Path (Join-Path (Join-Path $t 'plugin') 'opencode') 'agents') 'version.json') | ConvertFrom-Json).version
  Escribir $marca $vAg; $r = Correr 'gate-opencode.ps1' @(); Escribir $marca '0.1.0'; $r2 = Correr 'gate-opencode.ps1' @(); Escribir $marca $version
  Caso 'solo pide reinstalar los agentes si han cambiado' ($r.salida.Count -eq 0 -and (($r2.salida -join ' ') -match 'AVISO capataz')) ($r.salida + $r2.salida)
  Rename-Item -LiteralPath $agentes 'agents-fuera'
  $r = Correr 'gate-opencode.ps1' @('-Modo', 'tarea')
  Rename-Item -LiteralPath (Join-Path $dirs.cfg 'agents-fuera') 'agents'
  Caso 'sin agentes instalados bloquea sin gastar una llamada a un modelo' (($r.salida -join ' ') -match 'agentes no instalados' -and -not (Test-Path -LiteralPath $llamadas)) $r.salida
  $r = Correr 'gate-opencode.ps1' @('-Modo', 'tarea')
  Caso 'al instalar los agentes desaparece el bloqueo en el acto' ($r.salida.Count -eq 0) $r.salida
  Remove-Item -LiteralPath $cache, $llamadas -Force -ErrorAction SilentlyContinue
  $env:FALSO_MODO = 'rechazo'; $r = Correr 'gate-opencode.ps1' @('-Modo', 'tarea'); $env:FALSO_MODO = $null
  Caso 'con la conexion rechazada da el motivo y no prueba mas modelos' (($r.salida -join ' ') -match 'conexion rechazada' -and (Get-Item -LiteralPath $llamadas).Length -eq 1) $r.salida

  # --- Instalador ---
  $cfg = Join-Path $dirs.inst 'opencode.json'; $persona = 'Pe' + [char]0xF1 + 'a ' + [char]0x20AC
  Escribir $cfg ('{"username":"' + $persona + '","agents":{"mio":{"model":"x/y"}}}')
  $r = Correr 'instalar-agentes-opencode.ps1' @('-Destino', $dirs.inst, '-SinCatalogo')
  $j = Get-Content -Raw -Encoding UTF8 -LiteralPath $cfg | ConvertFrom-Json
  Caso 'el instalador conserva los acentos y los agentes propios de opencode.json' ($r.codigo -eq 0 -and $j.username -eq $persona -and $j.agents.mio.model -eq 'x/y' -and $j.agents.'jefe-d08-pruebas') @("username: $($j.username)")
  $roto = Join-Path $t 'inst-roto'; New-Item -ItemType Directory -Force $roto | Out-Null
  Escribir (Join-Path $roto 'opencode.json') '{ "agents": { '
  $r = Correr 'instalar-agentes-opencode.ps1' @('-Destino', $roto, '-SinCatalogo')
  Caso 'con un opencode.json ilegible avisa y no toca nada' ($r.codigo -ne 0 -and -not (Test-Path -LiteralPath (Join-Path $roto 'agents')) -and (($r.salida -join ' ') -match 'No se ha cambiado nada')) $r.salida
  $v1 = Join-Path $t 'inst-v1'; $env:FALSO_V1 = '1'
  $r = Correr 'instalar-agentes-opencode.ps1' @('-Destino', $v1, '-SinCatalogo'); $g = Correr 'gate-opencode.ps1' @('-Modo', 'sesion'); $env:FALSO_V1 = $null
  Caso 'con OpenCode 1.x el instalador no toca nada y el control lo explica' ($r.codigo -ne 0 -and -not (Test-Path -LiteralPath $v1) -and (($g.salida -join ' ') -match 'BLOQUEO.*OpenCode 1\.19\.6 no es compatible')) ($r.salida + $g.salida)
  $nuevo = Join-Path $t 'inst-nuevo'
  $r = Correr 'instalar-agentes-opencode.ps1' @('-Destino', $nuevo, '-SinCatalogo')
  $txt = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $nuevo 'opencode.json')
  Caso 'una instalacion nueva no lleva rutas ni claves de relleno' ($r.codigo -eq 0 -and $txt -notmatch 'NOMBRE|TU_CLAVE|TU_ID') @($txt -split "`n" | Where-Object { $_ -match 'NOMBRE|TU_' })

  # --- Plantilla de aceptacion ---
  $ej = Join-Path $t 'ejemplo'; New-Item -ItemType Directory -Force (Join-Path $ej 'node_modules') | Out-Null
  Escribir (Join-Path $ej 'README.md') 'hola'; Escribir (Join-Path (Join-Path $ej 'node_modules') 'x.md') 'lorem ipsum'
  $o = & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path (Join-Path (Join-Path $t 'plugin') 'templates') 'aceptacion-ejemplo.ps1') -Proyecto $ej
  Caso 'la plantilla de aceptacion ignora node_modules' ($LASTEXITCODE -eq 0) $o

  # --- Resultado de los casos lentos ---
  $fin = $pGate.WaitForExit([Math]::Max(1, 60000 - [int]$relojGate.ElapsedMilliseconds))
  $o = Get-Content -Raw -LiteralPath (Join-Path $t 'gate-opencode.ps1.out')
  Caso 'si OpenCode se cuelga por conexion rechazada, lo dice tras el primer modelo' ($fin -and $o -match 'conexion rechazada') @($o)
  while ($relojBucle.Elapsed.TotalSeconds -lt 55 -and -not $pBucle.HasExited -and -not (Select-String -LiteralPath $logBucle -Pattern 'RONDA 1' -Quiet -ErrorAction SilentlyContinue)) { Start-Sleep -Milliseconds 500 }
  $o = @(Get-Content -LiteralPath $logBucle)
  Caso 'un bucle en PAUSA sigue vivo y no lanza rondas' (-not $pBucle.HasExited -and -not ($o -match 'RONDA 1')) $o
  Escribir (Join-Path $dirBucle 'PARAR') ''
  Caso 'PARAR termina un bucle pausado' ($pBucle.WaitForExit(40000) -and (Test-Path -LiteralPath (Join-Path $dirBucle 'FIN.json'))) (Get-Content -LiteralPath $logBucle)
} finally {
  # Solo los procesos lanzados por esta prueba.
  foreach ($p in $procesos) { if (-not $p.HasExited) { Detener-Arbol $p.Id } }
  foreach ($n in $nombresEnv) { [Environment]::SetEnvironmentVariable($n, $envPrevio[$n]) }
  try { Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction Stop } catch { Write-Host "INFO  no se pudo borrar $t" }
}
if ($script:fallos -eq 0) { Write-Host 'PRUEBA-SCRIPTS=OK'; exit 0 } else { Write-Host "PRUEBA-SCRIPTS=FALLA ($($script:fallos))"; exit 1 }
