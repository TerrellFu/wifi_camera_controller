# Resize the Flutter-launched Chrome Phone Shell window.
# Avoid --web-browser-flag --window-size=W,H: Flutter multi-option splits on
# commas, so bare "980" is opened as IPv4 http://0.0.3.212/.
param(
    [int]$Width = 0,
    [int]$Height = 0,
    [int]$TimeoutSec = 120
)

$ErrorActionPreference = 'SilentlyContinue'
if ($Width -le 0) { $Width = if ($env:SHELL_WINDOW_W) { [int]$env:SHELL_WINDOW_W } else { 480 } }
if ($Height -le 0) { $Height = if ($env:SHELL_WINDOW_H) { [int]$env:SHELL_WINDOW_H } else { 980 } }

Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class PhoneShellWin {
  [DllImport("user32.dll", SetLastError=true)]
  public static extern bool MoveWindow(IntPtr hWnd, int X, int Y, int nWidth, int nHeight, bool bRepaint);
}
"@

$deadline = (Get-Date).AddSeconds($TimeoutSec)
while ((Get-Date) -lt $deadline) {
    $ids = @(
        Get-CimInstance Win32_Process -Filter "Name = 'chrome.exe'" |
            Where-Object { $_.CommandLine -match 'flutter_tools_chrome_device' } |
            ForEach-Object { $_.ProcessId }
    )
    if ($ids.Count -gt 0) {
        $win = Get-Process -Id $ids -ErrorAction SilentlyContinue |
            Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero -and $_.MainWindowTitle } |
            Select-Object -First 1
        if ($win) {
            [void][PhoneShellWin]::MoveWindow($win.MainWindowHandle, 60, 30, $Width, $Height, $true)
            Write-Host ("Resized Phone Shell Chrome to {0}x{1} (pid {2})" -f $Width, $Height, $win.Id)
            exit 0
        }
    }
    Start-Sleep -Milliseconds 400
}

Write-Host 'Phone Shell Chrome window not found for resize (timed out).'
exit 1
