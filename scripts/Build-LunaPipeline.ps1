<#
.SYNOPSIS
    End-to-end VTX JS - Luna engineering-spec to calibrated MuJoCo asset pipeline.
.DESCRIPTION
    Deterministic, zero-scripted-physics pipeline:
      1. Procedural VTX JS PBR & UV-livery textures (12 textures: petrol-carbon weave, VTX≡ wings, Meridian skyline)
      2. Procedural UV-mapped 3D airframe & zero-gap control-surface meshes (47 exterior .obj meshes)
      3. Professional deep 3D recessed glass-cockpit avionics & moving controls (17 .obj meshes)
      4. MJCF compilation from specs/vtx_js_luna_spec.json + manifest.json -> models/vtx_js_luna.xml
      5. Full-hierarchy PBR glTF 2.0 (.glb) export -> assets/luna/vtx_js_luna.glb
      6. Iterative MuJoCo solver, aerodynamics, and Munk moment calibration
      7. Automated pytest verification suite
      8. Offscreen 8x MSAA visual & cockpit inspection renders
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

function Invoke-Checked {
    param([string]$Label, [scriptblock]$Command)
    & $Command
    if ($LASTEXITCODE -ne 0) {
        throw "$Label failed with exit code $LASTEXITCODE"
    }
}

Write-Host "=== VTX JS - Luna End-to-End MuJoCo Asset Pipeline ===" -ForegroundColor Cyan

if (-not $SkipAssets) {
    Write-Host "[1/8] Generating 12 procedural VTX JS PBR & UV livery textures..." -ForegroundColor Yellow
    Invoke-Checked "build_luna_textures.py" { & $Python (Join-Path $RepoRoot "tools/luna/build_luna_textures.py") }

    Write-Host "[2/8] Generating 47 UV-mapped exterior airframe & zero-gap control meshes..." -ForegroundColor Yellow
    Invoke-Checked "build_luna_meshes.py" { & $Python (Join-Path $RepoRoot "tools/luna/build_luna_meshes.py") }

    Write-Host "[3/8] Generating functional 3D glass-cockpit avionics & wired interior controls..." -ForegroundColor Yellow
    Invoke-Checked "build_luna_cockpit.py" { & $Python (Join-Path $RepoRoot "tools/luna/build_luna_cockpit.py") }
}

Write-Host "[4/8] Compiling pure-MuJoCo MJCF model from engineering spec + mesh manifest..." -ForegroundColor Yellow
Invoke-Checked "build_luna_mjcf.py" { & $Python (Join-Path $RepoRoot "tools/luna/build_luna_mjcf.py") }

Write-Host "[5/8] Exporting editable .blend & PBR glTF 2.0 (.glb) -> assets/luna/vtx_js_luna.{blend,glb}..." -ForegroundColor Yellow
$BlenderCmd = Get-Command blender -ErrorAction SilentlyContinue
if ($BlenderCmd) {
    Invoke-Checked "build_luna_blender.py" { & $BlenderCmd.Source --background --factory-startup --python-exit-code 1 --python (Join-Path $RepoRoot "tools/luna/build_luna_blender.py") -- --no-render }
} else {
    Write-Host "  (Blender not on PATH; using pure-Python GLB exporter fallback)" -ForegroundColor DarkYellow
    Invoke-Checked "export_luna_glb.py" { & $Python (Join-Path $RepoRoot "tools/luna/export_luna_glb.py") }
}

if (-not $SkipCalibration) {
    Write-Host "[6/8] Running MuJoCo aero/Munk/solver calibration suite..." -ForegroundColor Yellow
    Invoke-Checked "calibrate_luna.py" { & $Python (Join-Path $RepoRoot "tools/luna/calibrate_luna.py") }
}

Write-Host "[7/8] Running pytest simulation & control verification..." -ForegroundColor Yellow
Invoke-Checked "pytest" { & $Python -m pytest (Join-Path $RepoRoot "tests/test_luna_sim.py") -v }

if (-not $SkipRenders) {
    $RenderScript = Join-Path $RepoRoot "scripts/render_luna_views.py"
    if (Test-Path $RenderScript) {
        Write-Host "[8/8] Rendering 8x MSAA exterior & glass-cockpit verification views..." -ForegroundColor Yellow
        Invoke-Checked "render_luna_views.py" { & $Python $RenderScript }
    }
}

Write-Host "=== Pipeline Complete: models/vtx_js_luna.xml & assets/luna/vtx_js_luna.glb ready ===" -ForegroundColor Green
Write-Host "Fly manually with on-screen VTX HUD: tools/luna/manual_flight_session.py" -ForegroundColor DarkCyan
