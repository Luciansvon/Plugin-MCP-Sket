param(
    [ValidateSet('phase0_preview', 'blind_mortise_tenon', 'joint_lifecycle', 'solid_operator_matrix', 'joint_reopen', 'catalog_validation', 'diagram_catalog')]
    [string]$Suite = 'phase0_preview',
    [string]$SketchUpExe = 'C:\Program Files\SketchUp\SketchUp 2027\SketchUp\SketchUp.exe',
    [switch]$Capture,
    [string]$Package,
    [string]$Fixture,
    [string]$BOMPackage,
    [string]$OpenCutListPackage
)

$ErrorActionPreference = 'Stop'
$project = (Resolve-Path -LiteralPath "$PSScriptRoot\..\..").Path
$sourceModel = Join-Path $project 'tests\fixtures\kontak-dua-balok.skp'
$native = Join-Path $project '.artifacts\native'
if ($Fixture) {
    $sourceModel = (Resolve-Path -LiteralPath $Fixture).Path
    if (!$sourceModel.StartsWith($native + '\', [StringComparison]::OrdinalIgnoreCase) -or [IO.Path]::GetExtension($sourceModel) -ne '.skp') {
        throw 'Reopen testing accepts only a SketchUp output from .artifacts/native.'
    }
}
if ($Suite -eq 'joint_reopen' -and (!$Fixture -or !$Package)) {
    throw 'Reopen testing requires the output model path and a Joinery package.'
}
$rbz = if ($Package) { (Resolve-Path -LiteralPath $Package).Path } else { Join-Path $project 'dist\Joinery-Studio-0.1.0.rbz' }
$bomRbz = if ($BOMPackage) { (Resolve-Path -LiteralPath $BOMPackage).Path }
$cutListRbz = if ($OpenCutListPackage) { (Resolve-Path -LiteralPath $OpenCutListPackage).Path }
$artifactName = switch ($Suite) {
    'phase0_preview' { 'phase0' }
    'joint_lifecycle' { 'lifecycle' }
    'solid_operator_matrix' { 'geometry-matrix' }
    'joint_reopen' { 'reopen' }
    'catalog_validation' { 'catalog' }
    'diagram_catalog' { 'diagram-catalog' }
    default { 'blind' }
}
$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
$artifact = Join-Path $project ".artifacts\native\$artifactName\$timestamp"
New-Item -ItemType Directory -Path $artifact | Out-Null
$fixtureCopy = Join-Path $artifact 'kontak-dua-balok-disposable.skp'
Copy-Item -LiteralPath $sourceModel -Destination $fixtureCopy
if ($Package) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::ExtractToDirectory($rbz, (Join-Path $artifact 'package'))
}
if ($BOMPackage) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::ExtractToDirectory($bomRbz, (Join-Path $artifact 'bom-package'))
}
if ($OpenCutListPackage) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::ExtractToDirectory($cutListRbz, (Join-Path $artifact 'opencutlist-package'))
}
$before = @(Get-Process -Name SketchUp -ErrorAction SilentlyContinue | ForEach-Object { $_.Id })
$startup = Join-Path $PSScriptRoot "$Suite.rb"
$processOptions = @{
    FilePath = $SketchUpExe
    ArgumentList = @('-RubyStartup', ('"' + $startup + '"'), '-RubyStartupArg', ('"' + $artifact + '"'), ('"' + $fixtureCopy + '"'))
    PassThru = $true
    WindowStyle = 'Normal'
}
$process = Start-Process @processOptions

[ordered]@{
    pid = $process.Id
    existing_pids = $before
    fixture_source = $sourceModel
    fixture_copy = $fixtureCopy
    fixture_sha256 = (Get-FileHash -LiteralPath $fixtureCopy -Algorithm SHA256).Hash.ToLowerInvariant()
    baseline_rbz_sha256 = if (Test-Path -LiteralPath $rbz) { (Get-FileHash -LiteralPath $rbz -Algorithm SHA256).Hash.ToLowerInvariant() }
    bom_rbz_sha256 = if ($bomRbz) { (Get-FileHash -LiteralPath $bomRbz -Algorithm SHA256).Hash.ToLowerInvariant() }
    opencutlist_rbz_sha256 = if ($cutListRbz) { (Get-FileHash -LiteralPath $cutListRbz -Algorithm SHA256).Hash.ToLowerInvariant() }
} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $artifact 'launch.json') -Encoding utf8

[PSCustomObject]@{ pid = $process.Id; evidence = $artifact } | ConvertTo-Json -Compress

if ($Capture -and $Suite -in @('phase0_preview', 'diagram_catalog')) {
    $deadline = (Get-Date).AddSeconds(90)
    $resultPath = Join-Path $artifact 'result.json'
    while ((Get-Date) -lt $deadline -and !$process.HasExited) {
        if (Test-Path -LiteralPath $resultPath) {
            $result = Get-Content -LiteralPath $resultPath -Raw | ConvertFrom-Json -ErrorAction SilentlyContinue
            if ($result.status -eq 'failed') { throw $result.error }
            if ($result.status -in @('contact_captured', 'diagram_captured')) {
                & "$PSScriptRoot\capture_native.ps1" -Evidence $artifact
                break
            }
        }
        Start-Sleep -Milliseconds 250
    }
}
