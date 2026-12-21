<#
 hw/build_quartus.ps1 - generate the DE10-Lite DOOM SoC, compile with Quartus 18.1 Lite, summarise.

   powershell -File hw\build_quartus.ps1 [-SkipGen] [-Clean] [-Quartus <bin64 dir>]

 Steps
   1. WSL: hw/soc.py --board  -> build/l4/gateware (self-contained project)       [skipped by -SkipGen]
   2. quartus_sh --flow compile (NUM_PARALLEL_PROCESSORS 4 comes from the .qsf written by soc.py)
   3. check output_files/*.sof exists and is not time limited
   4. quartus_sta extra reports (hw/quartus_report.tcl) + summary in build/logs/l4/summary.txt
 Logs: build/logs/l4/ (gen.log, quartus_compile.log, sta_extra.log, summary.txt, rpt/ copy of reports).
 Exit code: 0 = ok; 1 = generation failed; 2 = compile failed; 3 = no/limited .sof; 4 = subst failed;
 5 = SDC clock-name assertion (hw/quartus_report.tcl) or extra STA failed; 6 = unconstrained ports remain.

 Quartus 18.1 cannot open a project whose path contains non-ASCII characters (this repository
 lives under a folder named with Chinese characters), so the project directory is mapped to a free
 drive letter with `subst` for the duration of the run.
#>
param(
    [switch]$SkipGen,
    [switch]$Clean,
    [string]$Quartus = "D:\verilog_hater\quartus\bin64"
)
$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
$Proj = Join-Path $Root "build\l4\gateware"
$LogDir = Join-Path $Root "build\logs\l4"
$Name = "terasic_de10lite"
New-Item -ItemType Directory -Force $LogDir | Out-Null

function Invoke-Logged($Cmd, $Log) {
    # cmd.exe handles stdout+stderr redirection without PowerShell 5.1 ErrorRecord wrapping.
    cmd /c "$Cmd > `"$Log`" 2>&1"
    return $LASTEXITCODE
}

# 1. generate -----------------------------------------------------------------------------------
if (-not $SkipGen) {
    $drive = $Root.Substring(0, 1).ToLower()
    $wslRoot = "/mnt/$drive" + ($Root.Substring(2) -replace "\\", "/")
    Write-Host "[l4] generating project via WSL"
    $rc = Invoke-Logged "wsl -d Ubuntu-22.04 -- bash $wslRoot/hw/gen_board.sh" (Join-Path $LogDir "gen.log")
    if ($rc -ne 0 -or -not (Test-Path (Join-Path $Proj "$Name.qpf"))) {
        Write-Host "[l4] generation failed (rc=$rc), see $LogDir\gen.log"; exit 1
    }
    if ($Clean) {
        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue (Join-Path $Proj "db"), (Join-Path $Proj "incremental_db"), (Join-Path $Proj "output_files")
    }
}

# 2.-4. compile on an ASCII drive letter --------------------------------------------------------
$used = (Get-PSDrive -PSProvider FileSystem).Name
$letter = ("Z", "Y", "X", "W", "V", "U", "T", "S" | Where-Object { $used -notcontains $_ })[0]
cmd /c "subst ${letter}: `"$Proj`"" | Out-Null
if ($LASTEXITCODE -ne 0 -or -not (Test-Path "${letter}:\$Name.qpf")) {
    Write-Host "[l4] subst ${letter}: failed or ${letter}:\$Name.qpf not visible"
    cmd /c "subst ${letter}: /d" 2>&1 | Out-Null
    exit 4
}
$exit = 0
try {
    Push-Location "${letter}:\"
    $sh = Join-Path $Quartus "quartus_sh.exe"
    $sta = Join-Path $Quartus "quartus_sta.exe"
    Write-Host "[l4] quartus_sh --flow compile $Name  ($(Get-Date -Format HH:mm:ss))"
    $t0 = Get-Date
    $rc = Invoke-Logged "`"$sh`" --flow compile $Name" (Join-Path $LogDir "quartus_compile.log")
    Write-Host ("[l4] compile rc={0}  {1:N1} min" -f $rc, ((Get-Date) - $t0).TotalMinutes)
    $out = "${letter}:\output_files"
    if ($rc -ne 0) { $exit = 2 }
    else {
        $sof = Get-ChildItem "$out\*.sof" -ErrorAction SilentlyContinue
        if (-not $sof -or ($sof | Where-Object { $_.Name -like "*time_limited*" })) { $exit = 3 }
        else {
            Write-Host "[l4] sof: $($sof.FullName -replace ('^' + $letter + ':'), $Proj)  ($($sof.Length) bytes)"
            # quartus_sta cannot load a script from a non-ASCII path: run a copy from the ASCII drive.
            Copy-Item (Join-Path $Root "hw\quartus_report.tcl") "${letter}:\_quartus_report.tcl" -Force
            $rcSta = Invoke-Logged "`"$sta`" -t _quartus_report.tcl $Name" (Join-Path $LogDir "sta_extra.log")
            if ($rcSta -ne 0) { Write-Host "[l4] SDC check / extra STA failed (rc=$rcSta), see sta_extra.log"; $exit = 5 }
            Remove-Item "${letter}:\_quartus_report.tcl" -ErrorAction SilentlyContinue
        }
    }
    if (Test-Path $out) {
        New-Item -ItemType Directory -Force (Join-Path $LogDir "rpt") | Out-Null
        Get-ChildItem $out -Include *.rpt, *.summary, *.smsg, *.pin -Recurse | Copy-Item -Destination (Join-Path $LogDir "rpt") -Force
    }
} finally {
    Pop-Location
    cmd /c "subst ${letter}: /d" | Out-Null
}

# summary ---------------------------------------------------------------------------------------
$rpt = Join-Path $LogDir "rpt"
$sumFile = Join-Path $LogDir "summary.txt"
$lines = @()
$fit = Join-Path $rpt "$Name.fit.summary"
if (Test-Path $fit) { $lines += "== Fitter summary"; $lines += Get-Content $fit }
$fitRpt = Join-Path $rpt "$Name.fit.rpt"
if (Test-Path $fitRpt) {
    $lines += (Select-String -Path $fitRpt -Pattern "^; M9Ks " | Select-Object -First 1 | ForEach-Object { $_.Line })
}
$staRpt = Join-Path $rpt "$Name.sta.rpt"
if (Test-Path $staRpt) {
    $lines += "== Timing (sta.rpt): Fmax / Setup / Hold / Unconstrained"
    $txt = Get-Content $staRpt
    $keep = $false
    foreach ($l in $txt) {
        if ($l -match "^; (Slow 1200mV 85C Model (Fmax Summary|Setup Summary|Hold Summary)|Unconstrained Paths Summary|Clock Status Summary)") { $keep = $true }
        elseif ($l -match "^; (Slow 1200mV 0C|Fast 1200mV|Unconstrained Input Ports|Unconstrained Output Ports|Timing Analyzer Summary|Slow 1200mV 85C Model (Recovery|Removal|Minimum|Metastability))") { $keep = $false }
        if ($keep -and $l -match "^[+;]") { $lines += $l }
    }
}
$lines += "== Warnings (timing related, first 10)"
$lines += (Select-String -Path (Join-Path $LogDir "quartus_compile.log") -Pattern "^Warning.*(clock|timing|PLL|constraint|SDC|slack|latch|unconstrained)" -CaseSensitive:$false |
    Select-Object -First 10 | ForEach-Object { $_.Line })
$ucp = Join-Path $rpt "extra_ucp.rpt"
if (Test-Path $ucp) {
    $n = 0
    foreach ($m in (Select-String -Path $ucp -Pattern "^; Unconstrained (Input|Output) Ports\s+; (\d+)")) { $n += [int]$m.Matches[0].Groups[2].Value }
    $lines += "== Unconstrained ports (setup): $n"
    if ($n -ne 0 -and $exit -eq 0) { $exit = 6 }
}
$lines | Set-Content -Encoding UTF8 $sumFile
Write-Host "[l4] summary: $sumFile  (exit $exit)"
exit $exit
