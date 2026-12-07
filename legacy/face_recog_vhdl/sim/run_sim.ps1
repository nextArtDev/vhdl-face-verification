# run_sim.ps1
#
# GHDL simulation driver for face_recog_vhdl (VHDL-93 subset).
# Toolchain: GHDL + GTKWave. No Xilinx ISE dependency.
#
# PHASE 7: analyzes src/ and tb/, then elaborates and runs four testbenches:
#   * tb_face_recog  - 10-image classification, results.csv, threshold sweep
#   * tb_preprocess  - verifies the normalize + binarize stage (4096 ramp bytes)
#   * tb_feature     - verifies hand-computed SAD (80) and LBP codes/histogram
#   * tb_image_reader- verifies the refactored reusable image-reader component
# Each run must end with "SIM OK", report zero mismatches and write a VCD.
# The integration VCD is sim/waves/tb.vcd; results go to sim/results.csv.
#
# Usage (from VSCode integrated terminal):
#   powershell -ExecutionPolicy Bypass -File .\sim\run_sim.ps1
# or simply:  .\sim\run_sim.ps1   (if execution policy allows)

$ErrorActionPreference = "Stop"

# --- Locate GHDL --------------------------------------------------------------
# winget installs GHDL but a terminal opened before the install may not have
# its bin directory on PATH yet. Fall back to the winget package location.
if (-not (Get-Command ghdl -ErrorAction SilentlyContinue)) {
    $wingetPkgs = Join-Path $env:LOCALAPPDATA "Microsoft\WinGet\Packages"
    $ghdlExe = Get-ChildItem -Path $wingetPkgs -Filter "ghdl.exe" -Recurse -ErrorAction SilentlyContinue |
               Select-Object -First 1
    if ($ghdlExe) {
        $env:Path = "$($ghdlExe.DirectoryName);$env:Path"
    }
}
if (-not (Get-Command ghdl -ErrorAction SilentlyContinue)) {
    Write-Error "GHDL not found. Install it, e.g. winget install ghdl.ghdl.ucrt64.mcode."
}

# --- Resolve paths relative to this script, not the current directory ---------
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$projRoot  = Split-Path -Parent $scriptDir
$srcDir    = Join-Path $projRoot  "src"
$tbDir     = Join-Path $projRoot  "tb"
$waveDir   = Join-Path $scriptDir "waves"
$vcdFile   = Join-Path $waveDir   "tb.vcd"          # Phase 7 required name
$vcdPre    = Join-Path $waveDir   "tb_preprocess.vcd"
$vcdFeat   = Join-Path $waveDir   "tb_feature.vcd"
$vcdReader = Join-Path $waveDir   "tb_image_reader.vcd"
$resultsCsv = Join-Path $scriptDir "results.csv"

# --- Configuration ------------------------------------------------------------
$stdOpt    = "--std=93c"          # VHDL-93 with GHDL comments extension
$tbName    = "tb_face_recog"      # 10-image integration testbench (Phase 7)
$tbPreName = "tb_preprocess"      # preprocessing unit testbench
$tbFeatName = "tb_feature"        # feature extraction unit testbench
$tbReaderName = "tb_image_reader" # refactored reusable-reader testbench

# Output directory for waveforms.
New-Item -ItemType Directory -Force -Path $waveDir | Out-Null

# --- Collect source files (deterministic dependency order) -------------------
# pkg_* must be analyzed first, then img_buffer and preprocess, then the rest.
# face_recog_top instantiates both img_buffer and preprocess directly.
$srcRank = {
  if   ($_.Name -like "pkg_*")       { 0 }
  elseif ($_.Name -like "img_buffer*" -or
          $_.Name -like "preprocess*" -or
          $_.Name -like "template_rom*") { 1 }
  elseif ($_.Name -like "feature_*" -or
          $_.Name -like "distance_unit*") { 2 }
  else                               { 3 }   # face_recog_top, echo_dut
}
$srcFiles = @(Get-ChildItem -Path $srcDir -Filter "*.vhd" -File -ErrorAction SilentlyContinue |
               Sort-Object $srcRank, Name)
# pkg_* first, then the reusable image_reader component, then the testbenches.
$tbRank = {
  if   ($_.Name -like "pkg_*")        { 0 }
  elseif ($_.Name -like "image_reader*") { 1 }
  else                                { 2 }
}
$tbFiles  = @(Get-ChildItem -Path $tbDir  -Filter "*.vhd" -File -ErrorAction SilentlyContinue |
                Sort-Object $tbRank, Name)

# Start from a clean GHDL library so stale units cannot trigger "obsoleted by"
# errors when pkg_face is re-analyzed on every run.
$cfFile = Join-Path $projRoot "work-obj93.cf"
if (Test-Path $cfFile) { Remove-Item $cfFile -Force }

if ($srcFiles.Count -eq 0) {
    Write-Error "No .vhd files found in $srcDir"
}
if ($tbFiles.Count -eq 0) {
    Write-Error "No .vhd testbench files found in $tbDir"
}

# The testbench opens "images\imgNN.hex" relative to the working directory,
# so run GHDL from the project root regardless of where the script was called.
Push-Location $projRoot
try {

    # --- Analyze RTL ----------------------------------------------------------
    Write-Host "Analyzing RTL sources..."
    $srcPaths = @($srcFiles.FullName)
    & ghdl -a $stdOpt $srcPaths
    if ($LASTEXITCODE -ne 0) { throw "GHDL analysis of src/ failed." }

    # --- Analyze testbenches --------------------------------------------------
    Write-Host "Analyzing testbenches..."
    $tbPaths = @($tbFiles.FullName)
    & ghdl -a $stdOpt $tbPaths
    if ($LASTEXITCODE -ne 0) { throw "GHDL analysis of tb/ failed." }

    # --- Elaborate ------------------------------------------------------------
    Write-Host "Elaborating $tbName..."
    & ghdl -e $stdOpt $tbName
    if ($LASTEXITCODE -ne 0) { throw "GHDL elaboration of $tbName failed." }

    # --- Run with VCD output --------------------------------------------------
    Write-Host "Running $tbName -> $vcdFile"
    $vcdArg = "--vcd=$vcdFile"
    $runOutput = & ghdl -r $stdOpt $tbName $vcdArg 2>&1
    $runExit = $LASTEXITCODE

    foreach ($line in $runOutput) { Write-Host $line }
    $runText = ($runOutput | ForEach-Object { $_.ToString() }) -join "`n"

    # The testbench deliberately ends with
    #   assert false report "SIM OK" severity failure;
    # so GHDL exits non-zero by design. Accept that specific ending only.
    if ($runText -notmatch "SIM OK") {
        throw "GHDL run did not reach 'SIM OK' (exit code $runExit)."
    }
    if ($runText -match "RESULT MISMATCH|WRONG RESULT COUNT|WRONG PIXEL COUNT|HANDSHAKE ERROR|invalid hex byte") {
        throw "GHDL run reported an unexpected error."
    }

    # --- Extract the counts reported by the testbench -------------------------
    $counts = [regex]::Match($runText, "checked (\d+) results, (\d+) mismatches, (\d+) pixels")
    if (-not $counts.Success) {
        throw "Could not find the result/pixel summary in the GHDL output."
    }
    $results    = [int]$counts.Groups[1].Value
    $mismatches = [int]$counts.Groups[2].Value
    $pixels     = [int]$counts.Groups[3].Value
    if ($results -ne 10 -or $mismatches -ne 0 -or $pixels -ne 40960) {
        throw "Unexpected totals: $results results, $mismatches mismatches, $pixels pixels."
    }

    # --- Verify the waveform --------------------------------------------------
    if (-not (Test-Path $vcdFile -PathType Leaf)) {
        throw "VCD file was not created: $vcdFile"
    }
    $vcdSize = (Get-Item $vcdFile).Length
    if ($vcdSize -le 0) {
        throw "VCD file is empty: $vcdFile"
    }

    # --- PHASE 7: verify results.csv and the threshold sweep table -------------
    if ($runText -notmatch "THRESHOLD SWEEP") {
        throw "GHDL run did not print the threshold sweep table."
    }
    if ($runText -notmatch "chosen threshold=150, accuracy=100%") {
        throw "Selected threshold did not achieve 100% accuracy."
    }
    if (-not (Test-Path $resultsCsv -PathType Leaf)) {
        throw "results.csv was not created: $resultsCsv"
    }
    $csvRows = @(Get-Content $resultsCsv | Where-Object { $_.Trim() -ne "" })
    if ($csvRows.Count -ne 11) {
        throw "results.csv must contain 1 header + 10 rows, found $($csvRows.Count) lines."
    }
    if ($csvRows[0] -ne "image,label,best_id,distance,match") {
        throw "results.csv header is wrong: $($csvRows[0])"
    }

    # --- PHASE 4: run the preprocessing unit testbench ------------------------
    Write-Host "Elaborating $tbPreName..."
    & ghdl -e $stdOpt $tbPreName
    if ($LASTEXITCODE -ne 0) { throw "GHDL elaboration of $tbPreName failed." }

    Write-Host "Running $tbPreName -> $vcdPre"
    $preOutput = & ghdl -r $stdOpt $tbPreName "--vcd=$vcdPre" 2>&1
    foreach ($line in $preOutput) { Write-Host $line }
    $preText = ($preOutput | ForEach-Object { $_.ToString() }) -join "`n"

    if ($preText -notmatch "SIM OK") {
        throw "GHDL run of $tbPreName did not reach 'SIM OK'."
    }
    if ($preText -match "RAMP CHECK ERROR|PREPROCESS MISMATCH|WRONG CHECK COUNT|HANDSHAKE ERROR") {
        throw "$tbPreName reported an unexpected error."
    }
    $preCounts = [regex]::Match($preText, "checked (\d+) bytes, (\d+) mismatches")
    if (-not $preCounts.Success) {
        throw "Could not find the byte summary in the $tbPreName output."
    }
    $preBytes = [int]$preCounts.Groups[1].Value
    $preMismatches = [int]$preCounts.Groups[2].Value
    if ($preBytes -ne 4096 -or $preMismatches -ne 0) {
        throw "Unexpected $tbPreName totals: $preBytes bytes, $preMismatches mismatches."
    }
    if (-not (Test-Path $vcdPre -PathType Leaf)) {
        throw "VCD file was not created: $vcdPre"
    }
    $preVcdSize = (Get-Item $vcdPre).Length
    if ($preVcdSize -le 0) {
        throw "VCD file is empty: $vcdPre"
    }

    # --- PHASE 5: run the feature-extraction unit testbench -------------------
    Write-Host "Elaborating $tbFeatName..."
    & ghdl -e $stdOpt $tbFeatName
    if ($LASTEXITCODE -ne 0) { throw "GHDL elaboration of $tbFeatName failed." }

    Write-Host "Running $tbFeatName -> $vcdFeat"
    $featOutput = & ghdl -r $stdOpt $tbFeatName "--vcd=$vcdFeat" 2>&1
    foreach ($line in $featOutput) { Write-Host $line }
    $featText = ($featOutput | ForEach-Object { $_.ToString() }) -join "`n"

    if ($featText -notmatch "SIM OK") {
        throw "GHDL run of $tbFeatName did not reach 'SIM OK'."
    }
    if ($featText -match "MISMATCH|FEATURE TEST FAILED|WRONG") {
        throw "$tbFeatName reported an unexpected error."
    }
    $sadMatch = [regex]::Match($featText, "SAD = (\d+)")
    $lbpMatch = [regex]::Match($featText, "bin 7C \(01111100\) count = (\d+)")
    $totMatch = [regex]::Match($featText, "histogram total = (\d+)")
    if (-not $sadMatch.Success -or -not $lbpMatch.Success -or -not $totMatch.Success) {
        throw "Could not find the hand-computed SAD/LBP summary in the $tbFeatName output."
    }
    if ([int]$sadMatch.Groups[1].Value -ne 80 -or
        [int]$lbpMatch.Groups[1].Value -ne 6 -or
        [int]$totMatch.Groups[1].Value -ne 36) {
        throw "Unexpected $tbFeatName values: SAD=$($sadMatch.Groups[1].Value), " +
              "LBP7C=$($lbpMatch.Groups[1].Value), total=$($totMatch.Groups[1].Value)."
    }
    if (-not (Test-Path $vcdFeat -PathType Leaf)) {
        throw "VCD file was not created: $vcdFeat"
    }
    $featVcdSize = (Get-Item $vcdFeat).Length
    if ($featVcdSize -le 0) {
        throw "VCD file is empty: $vcdFeat"
    }

    # --- PHASE 7: run the refactored reusable-reader testbench ----------------
    Write-Host "Elaborating $tbReaderName..."
    & ghdl -e $stdOpt $tbReaderName
    if ($LASTEXITCODE -ne 0) { throw "GHDL elaboration of $tbReaderName failed." }

    Write-Host "Running $tbReaderName -> $vcdReader"
    $readerOutput = & ghdl -r $stdOpt $tbReaderName "--vcd=$vcdReader" 2>&1
    foreach ($line in $readerOutput) { Write-Host $line }
    $readerText = ($readerOutput | ForEach-Object { $_.ToString() }) -join "`n"
    if ($readerText -notmatch "SIM OK") {
        throw "GHDL run of $tbReaderName did not reach 'SIM OK'."
    }
    if ($readerText -match "PIXEL MISMATCH|WRONG PIXEL COUNT") {
        throw "$tbReaderName reported an unexpected error."
    }
    $readerCounts = [regex]::Match($readerText, "checked (\d+) pixels, (\d+) mismatches")
    if (-not $readerCounts.Success -or
        [int]$readerCounts.Groups[1].Value -ne 40960 -or
        [int]$readerCounts.Groups[2].Value -ne 0) {
        throw "Unexpected $tbReaderName totals."
    }

    Write-Host ""
    Write-Host "=== SIMULATION SUMMARY ==="
    Write-Host "  $tbName : SIM OK, $results results, $pixels pixels, $mismatches mismatches"
    Write-Host "              VCD: $vcdFile ($vcdSize bytes)"
    Write-Host "              CSV: $resultsCsv (10 rows), threshold=150, accuracy=100%"
    Write-Host "  $tbPreName : SIM OK, $preBytes ramp bytes checked, $preMismatches mismatches"
    Write-Host "              VCD: $vcdPre ($preVcdSize bytes)"
    Write-Host "  $tbFeatName : SIM OK, SAD=80, LBP(01111100)=6, 36 windows checked"
    Write-Host "              VCD: $vcdFeat ($featVcdSize bytes)"
    Write-Host "  $tbReaderName : SIM OK, 40960 pixels, 0 mismatches"
    Write-Host "              VCD: $vcdReader"
    Write-Host "  Open with : gtkwave `"$vcdFile`""

} finally {
    Pop-Location
}
