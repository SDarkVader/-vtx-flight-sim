<#
.SYNOPSIS
    End-to-end VTX JS - Luna engineering-spec to calibrated MuJoCo asset pipeline.
.DESCRIPTION
    Deterministic, zero-scripted-physics pipeline:
      1. Procedural VTX JS PBR & UV-livery textures (12 textures: petrol-carbon weave, VTX≡ wings, Meridian skyline)
      2. Procedural UV-mapped 3D airframe & zero-gap control-surface meshes (47 exterior .obj meshes)
      3. Professional unified single-screen glass-cockpit avionics & moving controls (13 .obj meshes)
      4. MJCF compilation from specs/vtx_js_luna_spec.json + manifest.json -> models/vtx_js_luna.xml
      5. Iterative MuJoCo solver, aerodynamics, and Munk moment calibration
      6. Automated pytest verification suite
      7. Offscreen 8x MSAA visual & cockpit inspection renders
#>
[CmdletBinding()]
param(
    [switch]$SkipAssets,
    [switch]$SkipCalibration,
    [switch]$SkipRenders
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$Python = Join-Path $RepoRoot ".venv/Scripts/python.exe"
if (-not (Test-Path $Python)) {
    $Python = Join-Path $RepoRoot ".venv/bin/python"
}
if (-not (Test-Path $Python)) {
    throw "Virtual environment Python not found in .venv. Create it with: python -m venv .venv && .venv/Scripts/pip install mujoco numpy matplotlib pillow pytest"
}

Write-Host "=== VTX JS - Luna End-to-End MuJoCo Asset Pipeline ===" -ForegroundColor Cyan

if (-not $SkipAssets) {
    Write-Host "[1/7] Generating 12 procedural VTX JS PBR & UV livery textures..." -ForegroundColor Yellow
    & $Python (Join-Path $RepoRoot "tools/luna/build_luna_textures.py")

    Write-Host "[2/7] Generating 47 UV-mapped exterior airframe & zero-gap control meshes..." -ForegroundColor Yellow
    & $Python (Join-Path $RepoRoot "tools/luna/build_luna_meshes.py")

    Write-Host "[3/7] Generating unified glass-cockpit avionics & moving interior controls..." -ForegroundColor Yellow
    & $Python (Join-Path $RepoRoot "tools/luna/build_luna_cockpit.py")
}

Write-Host "[4/7] Compiling pure-MuJoCo MJCF model from engineering spec + mesh manifest..." -ForegroundColor Yellow
& $Python (Join-Path $RepoRoot "tools/luna/build_luna_mjcf.py")

if (-not $SkipCalibration) {
    Write-Host "[5/7] Running MuJoCo aero/Munk/solver calibration suite..." -ForegroundColor Yellow
    & $Python (Join-Path $RepoRoot "tools/luna/calibrate_luna.py")
}

Write-Host "[6/7] Running pytest simulation & control verification..." -ForegroundColor Yellow
& $Python -m pytest (Join-Path $RepoRoot "tests/test_luna_sim.py") -v

if (-not $SkipRenders) {
    $RenderScript = Join-Path $RepoRoot "scripts/render_luna_views.py"
    if (Test-Path $RenderScript) {
        Write-Host "[7/7] Rendering 8x MSAA exterior & glass-cockpit verification views..." -ForegroundColor Yellow
        & $Python $RenderScript
    }
}

Write-Host "=== Pipeline Complete: models/vtx_js_luna.xml ready for manual flight ===" -ForegroundColor Green
Write-Host "Fly manually with on-screen VTX HUD: tools/luna/manual_flight_session.py" -ForegroundColor DarkCyan
