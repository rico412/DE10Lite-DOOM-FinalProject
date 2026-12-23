# test_verilog.ps1 - run the Verilog testbenches in hw\verilog\tb with ModelSim.
#   tools\test_verilog.ps1
# ModelSim cannot work in a non-ASCII path, so the sources are copied to %TEMP%\de10_tb first.
param([string]$ModelSimBin = "D:\verilog_hater\modelsim_ase\win32aloem")

$root = Split-Path $PSScriptRoot -Parent
$work = Join-Path $env:TEMP "de10_tb"
New-Item -ItemType Directory -Force $work | Out-Null
Copy-Item (Join-Path $root "hw\verilog\*.v"), (Join-Path $root "hw\verilog\tb\*_tb.v") $work -Force

Push-Location $work
try {
    & "$ModelSimBin\vlib.exe" work | Out-Null
    & "$ModelSimBin\vlog.exe" -quiet *.v
    if ($LASTEXITCODE -ne 0) { throw "compile failed" }
    $failed = 0
    foreach ($bench in Get-ChildItem (Join-Path $root "hw\verilog\tb\*_tb.v")) {
        $output = & "$ModelSimBin\vsim.exe" -c -quiet "work.$($bench.BaseName)" -do "run -all; quit -f"
        $output | Where-Object { $_ -match "PASS|FAIL|failed|Error" }
        if (-not ($output -match "# PASS")) { $failed++ }
        Write-Host "$($bench.BaseName): $(if ($output -match '# PASS') {'ok'} else {'NOT ok'})"
    }
}
finally { Pop-Location }
exit $failed
