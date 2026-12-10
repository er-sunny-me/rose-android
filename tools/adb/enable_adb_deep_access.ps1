$ErrorActionPreference = "Stop"
$env:Path = "$env:LOCALAPPDATA\Android\Sdk\platform-tools;$env:Path"

$pkg = "com.gema.gema_agent"
$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$apk = Join-Path $repoRoot "build\app\outputs\flutter-apk\app-release.apk"

Write-Host "Checking connected Android device..."
$devs = adb devices | Select-String -Pattern "\tdevice$"
if (-not $devs) {
    Write-Error "No authorized ADB device found. Connect USB cable and enable USB Debugging."
    exit 1
}

if (Test-Path $apk) {
    Write-Host "Installing/updating Rose Agent APK..."
    adb install -r $apk
}

Write-Host "Granting permanent deep permissions & battery whitelist..."
adb shell pm grant $pkg android.permission.RECORD_AUDIO 2>$null
adb shell pm grant $pkg android.permission.CAMERA 2>$null
adb shell pm grant $pkg android.permission.READ_CONTACTS 2>$null
adb shell pm grant $pkg android.permission.CALL_PHONE 2>$null
adb shell pm grant $pkg android.permission.POST_NOTIFICATIONS 2>$null
adb shell pm grant $pkg android.permission.WRITE_SECURE_SETTINGS 2>$null
adb shell pm grant $pkg android.permission.DUMP 2>$null
adb shell pm grant $pkg android.permission.PACKAGE_USAGE_STATS 2>$null
adb shell appops set $pkg SCHEDULE_EXACT_ALARM allow 2>$null
adb shell appops set $pkg SYSTEM_ALERT_WINDOW allow 2>$null
adb shell appops set $pkg RUN_ANY_IN_BACKGROUND allow 2>$null
adb shell appops set $pkg PROJECT_MEDIA allow 2>$null
adb shell dumpsys deviceidle whitelist +$pkg

Write-Host "Enabling Rose Accessibility Service..."
$accSvc = "$pkg/$pkg.AgentAccessibilityService"
$curAcc = (adb shell settings get secure enabled_accessibility_services).Trim()
if ($curAcc -eq "null" -or [string]::IsNullOrWhiteSpace($curAcc)) {
    adb shell settings put secure enabled_accessibility_services $accSvc
} elseif ($curAcc -notlike "*$accSvc*") {
    adb shell settings put secure enabled_accessibility_services "$curAcc`:$accSvc"
}
adb shell settings put secure accessibility_enabled 1

Write-Host "Enabling Local ADB TCP port 5555 (works after unplugging USB!)..."
adb tcpip 5555
Start-Sleep -Seconds 2

Write-Host "Launching Rose Agent..."
adb shell am start -n "$pkg/.MainActivity"

Write-Host "DONE! Now unplug USB wire, open Permissions tab in Rose -> tap 'Connect & Authorize' and tap Always Allow."
