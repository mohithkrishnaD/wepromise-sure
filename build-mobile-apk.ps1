param(
  [switch]$SkipTests,
  [switch]$DebugApk
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $RepoRoot

Write-Host "Checking Docker..." -ForegroundColor Cyan
docker info *> $null
if ($LASTEXITCODE -ne 0) {
  throw "Docker Desktop is not running. Start Docker Desktop first, then re-run this script."
}

Write-Host "Ensuring local Flutter builder image (sure-flutter-builder:local)..." -ForegroundColor Cyan
docker build -f Dockerfile.mobile -t sure-flutter-builder:local .
if ($LASTEXITCODE -ne 0) {
  throw "Failed to build Dockerfile.mobile"
}

$BuildMode = if ($DebugApk) { "debug" } else { "release" }
$TestCmd = if ($SkipTests) { "echo 'Skipping flutter test'" } else { "flutter test" }
$VersionName = "1.2.0"
$BuildNumber = [int](Get-Date -Format "yyMMddHH")

$ContainerScript = @"
set -e
rm -rf /tmp/repo
mkdir -p /tmp/repo
cp -a /work/mobile /tmp/repo/mobile
if [ -d /work/design ]; then
  cp -a /work/design /tmp/repo/design
fi
cd /tmp/repo/mobile

flutter pub get
flutter analyze --no-fatal-infos
$TestCmd

if [ "$BuildMode" = "release" ]; then
  if [ ! -f /keystore/local-release.jks ]; then
    echo "Generating one-time personal signing keystore in Docker volume sure_mobile_keystore..."
    keytool -genkeypair -v \
      -keystore /keystore/local-release.jks \
      -storepass surelocalpass \
      -keypass surelocalpass \
      -alias surelocal \
      -keyalg RSA -keysize 2048 -validity 10000 \
      -dname "CN=Sure Local, OU=Personal, O=Local, L=Local, ST=Local, C=IN"
  fi
  cat > /tmp/repo/mobile/android/key.properties <<EOF
storePassword=surelocalpass
keyPassword=surelocalpass
keyAlias=surelocal
storeFile=/keystore/local-release.jks
EOF
  flutter build apk --release --build-name=$VersionName --build-number=$BuildNumber
  APK_SRC="build/app/outputs/flutter-apk/app-release.apk"
else
  flutter build apk --debug --build-name=$VersionName --build-number=$BuildNumber
  APK_SRC="build/app/outputs/flutter-apk/app-debug.apk"
fi

mkdir -p /work/build-apk
cp "`$APK_SRC" /work/build-apk/sure-mobile.apk
ls -lh /work/build-apk/sure-mobile.apk
"@

# Pipe through `tr -d '\r'` inside Linux so PowerShell's pipeline CRLF never leaks to bash
Write-Host "Running Flutter analyze, tests, and building $BuildMode APK v$VersionName ($BuildNumber) in Docker..." -ForegroundColor Cyan
$ContainerScript | docker run --rm -i `
  -v "${RepoRoot}:/work" `
  -v "sure_flutter_pub_cache:/root/.pub-cache" `
  -v "sure_gradle_cache:/root/.gradle" `
  -v "sure_mobile_keystore:/keystore" `
  sure-flutter-builder:local bash -c "tr -d '\r' | bash -s"

if ($LASTEXITCODE -ne 0) {
  throw "Mobile APK build failed with exit code $LASTEXITCODE"
}

$ApkOut = Join-Path $RepoRoot "build-apk\sure-mobile.apk"
if (Test-Path $ApkOut) {
  $Hash = (Get-FileHash -Path $ApkOut -Algorithm SHA256).Hash.ToLower()
  $SizeBytes = (Get-Item $ApkOut).Length
  $Meta = @{
    version = $VersionName
    build_number = $BuildNumber
    build_mode = $BuildMode
    filename = "sure-mobile.apk"
    size_bytes = $SizeBytes
    sha256 = $Hash
    built_at = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
  } | ConvertTo-Json
  $MetaPath = Join-Path $RepoRoot "build-apk\release.json"
  [System.IO.File]::WriteAllText($MetaPath, $Meta + "`n", (New-Object System.Text.UTF8Encoding($false)))
}

Write-Host ""
Write-Host "Done! Copy this APK to your Android phone to install:" -ForegroundColor Green
Write-Host "  $RepoRoot\build-apk\sure-mobile.apk" -ForegroundColor Yellow
