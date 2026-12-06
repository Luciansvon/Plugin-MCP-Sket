
param(
    [string]$SketchUpExe = 'C:\Program Files\SketchUp\SketchUp 2027\SketchUp\SketchUp.exe',
    [Parameter(Mandatory = $true)][string]$Evidence,
    [string]$Fixture = ''
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath "$PSScriptRoot\..\..\..\..").Path
if (!(Test-Path -LiteralPath $SketchUpExe -PathType Leaf)) { throw 'SketchUp Desktop 2027 tidak ditemukan.' }
New-Item -ItemType Directory -Path $Evidence -ErrorAction Stop | Out-Null
$dir = (Resolve-Path -LiteralPath $Evidence).Path
if (!$Fixture) {
    $Fixture = Join-Path (Split-Path -Parent $SketchUpExe) 'Resources/en-US/Templates/Temp01a - Simple.skp'
}
if (!(Test-Path -LiteralPath $Fixture -PathType Leaf)) { throw 'Fixture SketchUp tidak ditemukan.' }
$disposable = Join-Path $dir 'starting-fixture.skp'
Copy-Item -LiteralPath $Fixture -Destination $disposable
$plugins = (New-Item -ItemType Directory -Path (Join-Path $dir 'Plugins')).FullName
python (Join-Path $root 'scripts/install_ecosystem.py') --plugin hub --plugin ecodraft --target $plugins
if ($LASTEXITCODE) { exit $LASTEXITCODE }
$mcpDir = (New-Item -ItemType Directory -Path (Join-Path $dir 'mcp-state')).FullName
$before = @(Get-Process -Name SketchUp -ErrorAction SilentlyContinue | ForEach-Object { $_.Id })
$previousAudit = $env:BIMA_ECODRAFT_NATIVE_DIR
$previousMcp = $env:BIMA_SKETCHUP_MCP_DIR
$env:BIMA_ECODRAFT_NATIVE_DIR = $dir
$env:BIMA_SKETCHUP_MCP_DIR = $mcpDir
$startup = Join-Path $PSScriptRoot 'native_smoke.rb'
try {
    $arguments = @('-RubyStartup', ('"' + $startup + '"'), '-RubyStartupArg', ('"' + $dir + '"'), ('"' + $disposable + '"'))
    $process = Start-Process -FilePath $SketchUpExe -ArgumentList $arguments -PassThru -WindowStyle Hidden
} finally {
    $env:BIMA_ECODRAFT_NATIVE_DIR = $previousAudit
    $env:BIMA_SKETCHUP_MCP_DIR = $previousMcp
}
[ordered]@{ pid = $process.Id; existing_pids = $before; fixture = $disposable } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $dir 'launch.json') -Encoding utf8
[pscustomobject]@{ pid = $process.Id; evidence = $dir } | ConvertTo-Json -Compress
