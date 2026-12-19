# prueba-opencode-real.ps1 - Prueba de extremo a extremo con el OpenCode instalado y un proveedor de modelos falso en este equipo.
# No gasta modelos ni usa tu configuracion: agentes, sesiones y datos van a una carpeta temporal. Necesita OpenCode y Node.js.
# Comprueba lo que un OpenCode falso no puede: que los agentes se cargan, que el corte de reintentos reconoce los mensajes reales,
# que otro modelo continua la sesion con su historial y que direccion puede llamar a un jefe con su propio modelo.
# Uso: powershell -NoProfile -ExecutionPolicy Bypass -File tools/prueba-opencode-real.ps1 [-Conservar]      Fichero solo ASCII.
param([switch]$Conservar)
$ErrorActionPreference = 'Stop'
$ps = (Get-Process -Id $PID).Path
$scripts = Join-Path (Join-Path (Join-Path (Split-Path -Parent $PSScriptRoot) 'plugins') 'capataz') 'scripts'
. (Join-Path $scripts 'comun.ps1')
$cli = Buscar-OpenCodeCli
$node = Get-Command node -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $cli -or -not $node) { Write-Host 'PRUEBA-REAL=NO_EJECUTADA (hacen falta OpenCode y Node.js)'; exit 2 }
$utf8 = New-Object System.Text.UTF8Encoding($false)
$t = Join-Path ([IO.Path]::GetTempPath()) ('capataz-real-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$proy = Join-Path $t 'proy'; $cfg = Join-Path $t 'cfg'
foreach ($d in @($proy, $cfg, (Join-Path $t 'tmp'))) { New-Item -ItemType Directory -Force $d | Out-Null }
$script:fallos = 0
function Caso([string]$nombre, [bool]$cond, $detalle = '') {
  if ($cond) { Write-Host "PASA  $nombre" }
  else { Write-Host "FALLA $nombre"; Write-Host ('      ' + ((@($detalle) | Select-Object -Last 25) -join "`n      ")); $script:fallos++ }
}

# Proveedor compatible con OpenAI. uno: usa la consola y luego da 429. dos: llama a un jefe, espera su respuesta y termina.
$js = @'
const http = require('http'), fs = require('fs'), path = require('path'), d = process.argv[2], n = {};
const s = http.createServer((q, r) => { let b = ''; q.on('data', x => b += x).on('end', () => {
  if (q.method !== 'POST') return r.end('{"data":[]}');
  const j = JSON.parse(b), m = j.model, tools = (j.tools || []).map(x => x.function);
  const envia = (delta, fin) => { r.writeHead(200, { 'content-type': 'text/event-stream' });
    for (const c of [{ index: 0, delta: { role: 'assistant', ...delta } }, { index: 0, delta: {}, finish_reason: fin }])
      r.write('data: ' + JSON.stringify({ id: 'x', object: 'chat.completion.chunk', created: 1, model: m, choices: [c], ...(c.finish_reason ? { usage: { prompt_tokens: 5, completion_tokens: 2, total_tokens: 7 } } : {}) }) + '\n\n');
    r.end('data: [DONE]\n\n'); };
  const usa = (f, a) => envia({ tool_calls: [{ index: 0, id: 'c' + Date.now(), type: 'function', function: { name: f, arguments: JSON.stringify(a) } }] }, 'tool_calls');
  if (!tools.length || /Responde solo OK/.test(JSON.stringify(j.messages[j.messages.length - 1]))) return envia({ content: 'OK' }, 'stop');
  const todo = JSON.stringify(j.messages), jefe = todo.includes('COMPRUEBA-D08') && !todo.includes('Crea paso1');
  n[m] = (n[m] || 0) + 1;
  fs.appendFileSync(path.join(d, 'peticiones.txt'), JSON.stringify({ m, jefe, historial: todo.includes('paso1.txt'), respuesta: todo.includes('D08 responde') }) + '\n');
  if (jefe) return envia({ content: 'D08 responde' }, 'stop');
  if (m === 'uno') {
    if (n[m] === 1) return usa('shell', { command: 'echo hecho > paso1.txt', description: 'paso 1' });
    r.writeHead(429, { 'content-type': 'application/json' }); return r.end('{"error":{"message":"Too Many Requests"}}');
  }
  if (n[m] === 1) return usa('subagent', { agent: 'jefe-d08-pruebas', description: 'comprobar', prompt: 'COMPRUEBA-D08' });
  envia({ content: 'TERMINADO' }, 'stop');
}); });
s.listen(0, '127.0.0.1', () => fs.writeFileSync(path.join(d, 'puerto.txt'), String(s.address().port)));
'@
[IO.File]::WriteAllText((Join-Path $t 'proveedor.js'), $js, $utf8)
$nombresEnv = @('OPENCODE_CONFIG_DIR', 'XDG_DATA_HOME', 'XDG_STATE_HOME', 'XDG_CACHE_HOME', 'XDG_CONFIG_HOME', 'CAPATAZ_DATOS', 'TEMP', 'TMP', 'TMPDIR', 'OC_TAREA_NIVEL')
$envPrevio = @{}; foreach ($n in $nombresEnv) { $envPrevio[$n] = [Environment]::GetEnvironmentVariable($n) }
$op = @{}; if ($script:EsWindows) { $op.WindowStyle = 'Hidden' }
$prov = Start-Process -FilePath $node.Source -ArgumentList ('"' + (Join-Path $t 'proveedor.js') + '" "' + $t + '"') -PassThru @op
try {
  $env:OPENCODE_CONFIG_DIR = $cfg; $env:CAPATAZ_DATOS = Join-Path $t 'datos'; $env:OC_TAREA_NIVEL = $null
  foreach ($n in @('DATA', 'STATE', 'CACHE', 'CONFIG')) { [Environment]::SetEnvironmentVariable("XDG_${n}_HOME", (Join-Path (Join-Path $t 'xdg') $n.ToLower())) }
  foreach ($n in @('TEMP', 'TMP', 'TMPDIR')) { [Environment]::SetEnvironmentVariable($n, (Join-Path $t 'tmp')) }
  $fPuerto = Join-Path $t 'puerto.txt'; $reloj = [Diagnostics.Stopwatch]::StartNew()
  while (-not (Test-Path -LiteralPath $fPuerto) -and $reloj.Elapsed.TotalSeconds -lt 20) { Start-Sleep -Milliseconds 100 }
  $puerto = (Get-Content -Raw -LiteralPath $fPuerto).Trim()

  $o = & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scripts 'instalar-agentes-opencode.ps1') -Destino $cfg
  Caso 'el instalador termina bien' ($LASTEXITCODE -eq 0) $o
  $fCfg = Join-Path $cfg 'opencode.json'
  $j = Get-Content -Raw -Encoding UTF8 -LiteralPath $fCfg | ConvertFrom-Json
  $falso = ('{"name":"Falso","package":"@opencode/ai/providers/openai-compatible","settings":{"baseURL":"http://127.0.0.1:' + $puerto + '/v1","apiKey":"x"},"models":{"uno":{"name":"uno"},"dos":{"name":"dos"}}}') | ConvertFrom-Json
  $j.providers | Add-Member -NotePropertyName falso -NotePropertyValue $falso
  $j.model = 'falso/uno'
  [IO.File]::WriteAllText($fCfg, ($j | ConvertTo-Json -Depth 20), $utf8)
  [IO.File]::WriteAllText((Join-Path $cfg 'capataz.json'), '{"modelos":["falso/uno","falso/dos"]}', $utf8)
  $prompt = Join-Path $t 'prompt.md'; [IO.File]::WriteAllText($prompt, "Crea paso1`nSigue", $utf8)
  $ac = Join-Path $t 'ac.ps1'; [IO.File]::WriteAllText($ac, 'param($Proyecto) if (Test-Path (Join-Path $Proyecto "paso1.txt")) { exit 0 } else { exit 1 }')

  $ErrorActionPreference = 'Continue'
  $o = @(& $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scripts 'oc-tarea.ps1') -Proyecto $proy -Prompt $prompt -Aceptacion $ac -TiempoMax 150 -TiempoSinSalida 60 2>&1 | ForEach-Object { "$_" })
  $codigo = $LASTEXITCODE; $ErrorActionPreference = 'Stop'
  $todo = $o -join "`n"
  $pet = @(); $fPet = Join-Path $t 'peticiones.txt'
  if (Test-Path -LiteralPath $fPet) { $pet = @(Get-Content -LiteralPath $fPet | ForEach-Object { $_ | ConvertFrom-Json }) }
  Caso 'la tarea completa acaba con ACEPTACION=OK' ($codigo -eq 0 -and $todo -match 'ACEPTACION=OK') $o
  Caso 'el corte reconoce los reintentos reales de OpenCode' ($todo -match 'CORTE: opencode llevaba') $o
  $dos = @($pet | Where-Object { $_.m -eq 'dos' -and -not $_.jefe })
  Caso 'el segundo modelo recibe el historial del primero' ($dos.Count -gt 0 -and $dos[0].historial) $pet
  # Los subagentes trabajan en segundo plano: su respuesta llega en una peticion posterior.
  Caso 'direccion llama a jefe-d08 y le llega su respuesta' (@($pet | Where-Object { $_.jefe }).Count -eq 1 -and $dos[-1].respuesta -and $todo -match 'TERMINADO') (@($pet) + $o)
} finally {
  if (-not $prov.HasExited) { Detener-Arbol $prov.Id }
  # El servicio en segundo plano de OpenCode que haya arrancado con los datos temporales.
  try { $null = & $cli service stop 2>&1 } catch { }
  foreach ($n in $nombresEnv) { [Environment]::SetEnvironmentVariable($n, $envPrevio[$n]) }
  if ($Conservar) { Write-Host "INFO  carpeta: $t" }
  else { Start-Sleep -Seconds 1; try { Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction Stop } catch { Write-Host "INFO  no se pudo borrar $t" } }
}
if ($script:fallos -eq 0) { Write-Host 'PRUEBA-REAL=OK'; exit 0 } else { Write-Host "PRUEBA-REAL=FALLA ($($script:fallos))"; exit 1 }
