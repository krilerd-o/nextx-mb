# Records the 3 demo videos Google Play needs for the foreground-service declaration
# (Play Console -> App content -> Foreground service permissions).
#
# Plug the Android phone into this PC by USB (USB debugging on), open MOAI NEXTT,
# sign in with a TEST account, then run:
#   powershell -ExecutionPolicy Bypass -File scripts\record_fgs_demo.ps1
# Each clip: press Enter to start, do the steps shown, press Enter to stop.
# Files land in D:\NEXTX Kit\release\fgs-videos (MP4, max 3 minutes each).
param(
    [string]$OutDir = 'D:\NEXTX Kit\release\fgs-videos',
    [string]$Adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
)
$ErrorActionPreference = 'Stop'
if (-not (Test-Path $Adb)) { $Adb = 'adb' }
New-Item -ItemType Directory -Force $OutDir | Out-Null

$devices = (& $Adb devices) -match "`tdevice$"
if (-not $devices) { throw 'No phone found. Plug it in by USB, allow USB debugging on the phone, then run again.' }
Write-Host "Phone: $($devices[0].Split("`t")[0])" -ForegroundColor Green
Write-Host 'Use a TEST account and sample data only - these videos go to Google.' -ForegroundColor Yellow
# Some vendors (e.g. Huawei/HarmonyOS) strip screenrecord from the shell.
$probe = & $Adb shell 'command -v screenrecord || echo MISSING'
if ($probe -match 'MISSING') {
    throw 'This phone has no adb screenrecord. Use the phone''s own Screen Recorder (control panel) instead - see docs/FGS_VIDEOS.md.'
}

$clips = @(
    @{ File = '1-phone-call.mp4'; Title = 'FOREGROUND_SERVICE_PHONE_CALL (voice call)'; Steps = @(
        'Phone B (another test user) calls this phone from a chat - or call phone B from here',
        'Show the incoming call screen, tap Accept',
        'Press Home: pull down the notification shade - the "ongoing call" notification is there',
        'Turn the screen off for ~5 seconds, turn it on: the call is still connected',
        'Open the app again from the notification, tap Hang up - the notification goes away') },
    @{ File = '2-microphone.mp4'; Title = 'FOREGROUND_SERVICE_MICROPHONE (meeting recording)'; Steps = @(
        'ISAAC -> AI Notebook -> open a notebook -> tap "Record meeting"',
        'Allow the microphone if asked (shows the permission prompt)',
        'Pull down the notification shade: "Recording" with time + Pause / Resume / Stop',
        'Turn the screen off ~10 seconds, turn it on: the timer kept running',
        'Switch to another app and back: still recording',
        'Tap Pause, Resume, then Stop from the notification - the notification goes away') },
    @{ File = '3-camera.mp4'; Title = 'FOREGROUND_SERVICE_CAMERA (video call)'; Steps = @(
        'Start a VIDEO call with phone B, phone B answers',
        'Show both cameras on screen',
        'Tap minimize (or press Home): the call bubble / notification shows, video keeps going',
        'Open another app for a few seconds - phone B still sees this phone''s camera',
        'Come back, tap Hang up') }
)

foreach ($c in $clips) {
    Write-Host ''
    Write-Host "=== $($c.Title) ===" -ForegroundColor Cyan
    $i = 1; foreach ($s in $c.Steps) { Write-Host "  $i. $s"; $i++ }
    Read-Host 'Press Enter to START recording'
    $remote = "/sdcard/$($c.File)"
    $job = Start-Job -ScriptBlock { param($a, $r) & $a shell screenrecord --time-limit 180 --bit-rate 6000000 $r } -ArgumentList $Adb, $remote
    Write-Host 'Recording... (max 3 minutes)' -ForegroundColor Red
    Read-Host 'Press Enter to STOP'
    & $Adb shell pkill -INT screenrecord 2>$null | Out-Null
    Wait-Job $job -Timeout 10 | Out-Null; Remove-Job $job -Force
    Start-Sleep 2
    $local = Join-Path $OutDir $c.File
    & $Adb pull $remote $local | Out-Null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $local)) { throw "Recording failed: $($c.File) was not created on the phone." }
    & $Adb shell rm $remote | Out-Null
    Write-Host "Saved $local" -ForegroundColor Green
}
Write-Host ''
Write-Host "Done. Upload the 3 files to YouTube as Unlisted (titles: docs/FGS_VIDEOS.md), then send the links." -ForegroundColor Green
explorer.exe $OutDir
