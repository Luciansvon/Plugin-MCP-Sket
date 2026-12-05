param(
    [string]$SketchUpExe = 'C:\Program Files\SketchUp\SketchUp 2027\SketchUp\SketchUp.exe',
    [string]$Fixture = ''
)

$ErrorActionPreference = 'Stop'
if (!(Test-Path -LiteralPath $SketchUpExe)) {
    throw "SketchUp executable tidak ditemukan: $SketchUpExe"
}

$project = (Resolve-Path -LiteralPath "$PSScriptRoot\..\..").Path
$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
$artifact = Join-Path $project ".artifacts\native\phase1\$timestamp"
New-Item -ItemType Directory -Path $artifact -Force | Out-Null

$startup = Join-Path $PSScriptRoot 'phase1_smoke.rb'
$before = @(Get-Process -Name SketchUp -ErrorAction SilentlyContinue | ForEach-Object { $_.Id })

$argTokens = @('-RubyStartup', "`"$startup`"", '-RubyStartupArg', "`"$artifact`"")
$disposableSkp = ''
if ($Fixture -and (Test-Path -LiteralPath $Fixture)) {
    $disposableSkp = Join-Path $artifact 'disposable-fixture.skp'
    Copy-Item -LiteralPath $Fixture -Destination $disposableSkp
    $argTokens += "`"$disposableSkp`""
}

$testMcpDir = Join-Path $artifact 'mcp_state'
New-Item -ItemType Directory -Path $testMcpDir -Force | Out-Null

$prevMcpDir = $env:BIMA_SKETCHUP_MCP_DIR
$env:BIMA_SKETCHUP_MCP_DIR = $testMcpDir
try {
    $process = Start-Process -FilePath $SketchUpExe -ArgumentList $argTokens -PassThru
} finally {
    if ($null -eq $prevMcpDir) {
        Remove-Item Env:BIMA_SKETCHUP_MCP_DIR -ErrorAction SilentlyContinue
    } else {
        $env:BIMA_SKETCHUP_MCP_DIR = $prevMcpDir
    }
}

[ordered]@{
    pid = $process.Id
    existing_pids = $before
    artifact_dir = $artifact
    fixture = $disposableSkp
} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $artifact 'launch.json') -Encoding utf8

[PSCustomObject]@{ pid = $process.Id; evidence = $artifact } | ConvertTo-Json -Compress
