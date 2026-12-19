# prueba-gate.ps1 - Pruebas repetibles del control de requisitos (gate-opencode.ps1) con -SimularResultado.
# Imprime PASA/FALLA por caso. Exit 0 solo si todos pasan.
# Uso: powershell -NoProfile -ExecutionPolicy Bypass -File tools\prueba-gate.ps1 [-Raiz <dir>]
param([string]$Raiz = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = "Stop"
$script = Join-Path (Resolve-Path $Raiz).Path "plugins\capataz\scripts\gate-opencode.ps1"
if (-not (Test-Path $script)) { Write-Host "FALLA no existe $script"; exit 1 }
$fallos = 0

function Ejecutar([string]$sim) {
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = (Get-Process -Id $PID).Path
  $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $script + '" -Modo sesion -SimularResultado ' + $sim
  $psi.UseShellExecute = $false
  $psi.RedirectStandardInput = $true
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $psi.CreateNoWindow = $true
  $p = [System.Diagnostics.Process]::Start($psi)
  $p.StandardInput.Close()
  $o = $p.StandardOutput.ReadToEnd()
  $null = $p.StandardError.ReadToEnd()
  $p.WaitForExit()
  return @{ salida = $o.Trim(); codigo = $p.ExitCode }
}
function Caso([string]$nombre, [bool]$cond, $r) {
  if ($cond) { Write-Host "PASA  $nombre" } else { Write-Host "FALLA $nombre (exit $($r.codigo); salida: '$($r.salida)')"; $script:fallos++ }
}

$r = Ejecutar 'fallo'
Caso '(i) sesion+fallo -> BLOQUEO y SessionStart' ($r.codigo -eq 0 -and $r.salida -match 'BLOQUEO' -and $r.salida -match '"hookEventName":"SessionStart"') $r
$ok = $false; try { $null = $r.salida | ConvertFrom-Json; $ok = $true } catch { }
Caso '(i-b) la salida de sesion+fallo es JSON valido' $ok $r
$ok = $false; try { $j = $r.salida | ConvertFrom-Json; $ok = ($j.hookSpecificOutput.additionalContext -match 'orquestar-con-opencode') } catch { }
Caso '(i-c) el texto de bloqueo nombra la skill y el lanzador' $ok $r

$r = Ejecutar 'ok'
Caso '(ii) sesion+ok -> sin salida, exit 0' ($r.codigo -eq 0 -and $r.salida -eq '') $r

if ($fallos -eq 0) { Write-Host "PRUEBA-GATE=OK"; exit 0 } else { Write-Host "PRUEBA-GATE=FALLA ($fallos)"; exit 1 }