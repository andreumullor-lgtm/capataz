# ver-tareas.ps1 - muestra en directo el registro de las tareas de OpenCode.
# Sin -Log sigue la tarea mas reciente y cambia sola cuando aparece una nueva.
# Con -Log sigue solo ese registro (una pestana por tarea) y termina al ver la linea final.
# Lee registros en UTF-8 y tambien los antiguos con tramos en UTF-16.
# Uso: powershell -NoProfile -ExecutionPolicy Bypass -File ver-tareas.ps1 [-Registros <dir>] [-Log <archivo>]
param(
  [string]$Registros = "",
  [string]$Log = ""
)
[Console]::OutputEncoding = [Text.Encoding]::UTF8
. (Join-Path $PSScriptRoot 'comun.ps1')

if (-not $Log -and -not $Registros) {
  $cands = @((Join-Path (Obtener-DirDatos) 'registros'), (Join-Path $PSScriptRoot 'registros'))   # el segundo, de antes de 0.9.0
  $Registros = $cands | Where-Object { Test-Path $_ } |
    Sort-Object { (Get-ChildItem $_ -Filter *.log -ErrorAction SilentlyContinue | Measure-Object LastWriteTime -Maximum).Maximum } -Descending |
    Select-Object -First 1
  if (-not $Registros) { Write-Host "No hay carpeta de registros. Usa -Registros <dir>."; exit 1 }
}

$actual = $null; $pos = 0
if ($Log) { $actual = (Resolve-Path $Log).Path; Write-Host ('==== TAREA: ' + (Split-Path $actual -Leaf) + ' ====') -ForegroundColor Cyan }
else { Write-Host ('Siguiendo ' + $Registros + ' (Ctrl+C para salir)') -ForegroundColor DarkGray }

while ($true) {
  if (-not $Log) {
    $ult = Get-ChildItem $Registros -Filter *.log -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($ult -and $ult.FullName -ne $actual) {
      $actual = $ult.FullName; $pos = 0
      Write-Host ''
      Write-Host ('==== TAREA: ' + $ult.Name + ' ====') -ForegroundColor Cyan
    }
  }
  $fin = $false
  if ($actual -and (Test-Path $actual)) {
    try {
      $fs = [IO.File]::Open($actual, 'Open', 'Read', 'ReadWrite,Delete')
      if ($fs.Length -lt $pos) { $pos = 0 }
      $fs.Seek($pos, 'Begin') | Out-Null
      $n = [int]($fs.Length - $pos); $buf = New-Object byte[] $n
      $leidos = $fs.Read($buf, 0, $n); $fs.Close()
      $txt = ''
      if ($leidos -gt 0) {
        # decodificar linea a linea: cada linea puede ser UTF-8 o UTF-16 (registros antiguos mezclados)
        $partes = New-Object System.Collections.Generic.List[string]
        $a = 0
        for ($i = 0; $i -le $leidos; $i++) {
          if ($i -eq $leidos -or $buf[$i] -eq 10) {
            $b = $a; if ($b -lt $i -and $buf[$b] -eq 0) { $b++ }
            $len = $i - $b; $ceros = 0
            for ($k = $b; $k -lt $i; $k++) { if ($buf[$k] -eq 0) { $ceros++ } }
            if ($len -gt 0) {
              if ($ceros * 4 -gt $len) { if ($len % 2) { $len-- }; $partes.Add([Text.Encoding]::Unicode.GetString($buf, $b, $len)) }
              else { $partes.Add([Text.Encoding]::UTF8.GetString($buf, $b, $len)) }
            } else { $partes.Add('') }
            $a = $i + 1
          }
        }
        $txt = $partes -join "`n"
        $pos += $leidos
        $txt = $txt -replace "\x1b\[[0-9;]*m", '' -replace ("[\x00" + [char]0xFEFF + "]"), ''
      }
      foreach ($l in ($txt -split "`r?`n")) {
        if (-not $l) { continue }
        if ($l -match 'FALLBACK|CORTE|AVISO|AGOTADO') { Write-Host $l -ForegroundColor Yellow }
        elseif ($l -match '^\[oc-tarea\]') { Write-Host $l -ForegroundColor Green }
        else { Write-Host $l }
        # "salida=0" no es el final: despues viene la aceptacion. Los registros anteriores a 0.8.0 no tienen linea FIN.
        if ($l -match '^\[oc-tarea\] (FIN exit=|ACEPTACION=|salida=[1-9])') { $fin = $true }
      }
    } catch {}
  }
  if ($Log -and $fin) { Write-Host '==== FIN ====' -ForegroundColor Cyan; break }
  Start-Sleep -Milliseconds 700
}
