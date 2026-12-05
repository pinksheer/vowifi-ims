# Build an arm64 module on Windows, using IMS stubs from the target device.
[CmdletBinding()]
param(
    [string]$AndroidSdk = $env:ANDROID_HOME,
    [string]$JavaHome = $env:JAVA_HOME,
    [string]$GoExecutable = 'go',
    [string]$NdkVersion = '28.2.13676358',
    [ValidateSet('debug', 'release')]
    [string]$BuildType = 'debug',
    [switch]$SkipCore
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path $PSScriptRoot -Parent

function Invoke-Checked {
    param([string]$Executable, [string[]]$Arguments)
    & $Executable @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "$Executable failed with exit code $LASTEXITCODE"
    }
}

if (-not $AndroidSdk -or -not (Test-Path "$AndroidSdk/platforms/android-37.0/android.jar")) {
    throw 'Pass -AndroidSdk with Android SDK platform android-37.0 installed.'
}
if (-not $JavaHome -or -not (Test-Path "$JavaHome/bin/java.exe")) {
    throw 'Pass -JavaHome with a JDK 17 or newer (JDK 21 recommended).'
}
$stubJar = "$projectRoot/android/imsservice/libs/ims-stubs.jar"
if (-not (Test-Path $stubJar)) {
    throw 'Generate android/imsservice/libs/ims-stubs.jar from the target device first; see docs/PORTING.md.'
}

$environmentNames = @('JAVA_HOME', 'ANDROID_HOME', 'ANDROID_NDK_HOME', 'GOPATH', 'GOMODCACHE', 'GOCACHE', 'PATH')
$savedEnvironment = @{}
foreach ($name in $environmentNames) {
    $savedEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
}
try {
    $env:JAVA_HOME = (Resolve-Path $JavaHome).Path
    $env:ANDROID_HOME = (Resolve-Path $AndroidSdk).Path
    $env:GOPATH = "$projectRoot/tools/build/gopath"
    $env:GOMODCACHE = "$projectRoot/tools/build/go-mod"
    $env:GOCACHE = "$projectRoot/tools/build/go-cache"
    $env:PATH = "$JavaHome/bin;$env:GOPATH/bin;$env:PATH"

    $aar = "$projectRoot/android/app/libs/vowificore.aar"
    if (-not $SkipCore) {
        $go = (Get-Command $GoExecutable -ErrorAction Stop).Source
        $env:PATH = "$(Split-Path $go -Parent);$env:PATH"
        $env:ANDROID_NDK_HOME = "$AndroidSdk/ndk/$NdkVersion"
        if (-not (Test-Path "$env:ANDROID_NDK_HOME/source.properties")) {
            throw "Install NDK $NdkVersion or pass -NdkVersion with an installed version."
        }
        New-Item -ItemType Directory -Force -Path (Split-Path $aar -Parent) | Out-Null
        Invoke-Checked -Executable $go -Arguments @('-C', "$projectRoot/core", 'install',
            'golang.org/x/mobile/cmd/gomobile', 'golang.org/x/mobile/cmd/gobind')
        Push-Location "$projectRoot/core"
        try {
            Invoke-Checked -Executable "$env:GOPATH/bin/gomobile.exe" -Arguments @('bind',
                '-target=android/arm64', '-androidapi', '26', '-javapkg', 'app.vowifi.core',
                '-ldflags=-s -w', '-o', $aar, './mobile')
        } finally { Pop-Location }
    } elseif (-not (Test-Path $aar)) {
        throw '-SkipCore requires an existing android/app/libs/vowificore.aar.'
    }

    Push-Location "$projectRoot/android"
    try {
        Invoke-Checked -Executable './gradlew.bat' -Arguments @("assemble$BuildType", '--console=plain')
    } finally { Pop-Location }

    $apk = "$projectRoot/android/app/build/outputs/apk/$BuildType/app-$BuildType.apk"
    $moduleRoot = "$projectRoot/module"
    New-Item -ItemType Directory -Force -Path "$moduleRoot/system/priv-app/VoWiFi", "$projectRoot/dist" | Out-Null
    Copy-Item -LiteralPath $apk -Destination "$moduleRoot/system/priv-app/VoWiFi/VoWiFi.apk" -Force
    # Match tools/build_module.sh: native libraries load directly from the APK.
    if (Test-Path "$moduleRoot/system/priv-app/VoWiFi/lib") {
        throw 'Remove the obsolete module/system/priv-app/VoWiFi/lib directory before packaging.'
    }
    $zipPath = "$projectRoot/dist/vowifi-ims-module.zip"
    $moduleEntries = @('README.md', 'module.prop', 'customize.sh', 'service.sh', 'uninstall.sh',
        'action.sh', 'webroot', 'META-INF', 'system') | ForEach-Object { Join-Path $moduleRoot $_ }
    Compress-Archive -LiteralPath $moduleEntries -DestinationPath $zipPath -Force
    Write-Output "Built: $zipPath"
    Get-FileHash -Algorithm SHA256 -LiteralPath $zipPath
} finally {
    foreach ($name in $environmentNames) {
        [Environment]::SetEnvironmentVariable($name, $savedEnvironment[$name], 'Process')
    }
}
