# Report the game window's size, and with -Width/-Height make its client area exactly that size.
param([int]$Width = 0, [int]$Height = 0)

Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class Win {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
}
"@
[Win]::SetProcessDPIAware() | Out-Null
Add-Type -AssemblyName System.Windows.Forms
$screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
"primary screen: $($screen.Width)x$($screen.Height)"
$proc = Get-Process | Where-Object { $_.ProcessName -match 'GTAProcess' -and $_.MainWindowHandle -ne 0 } | Select-Object -First 1
if (-not $proc) { "no game window"; exit 1 }
$h = $proc.MainWindowHandle
$w = New-Object Win+RECT; $c = New-Object Win+RECT
[Win]::GetWindowRect($h, [ref]$w) | Out-Null; [Win]::GetClientRect($h, [ref]$c) | Out-Null
"window: $($proc.ProcessName) at $($w.Left),$($w.Top) size $($w.Right - $w.Left)x$($w.Bottom - $w.Top), client $($c.Right)x$($c.Bottom), maximised=$([Win]::IsZoomed($h)) minimised=$([Win]::IsIconic($h))"
if ($Width -gt 0 -and $Height -gt 0) {
    if ([Win]::IsZoomed($h) -or [Win]::IsIconic($h)) { [Win]::ShowWindow($h, 9) | Out-Null; Start-Sleep -Milliseconds 400 }   # SW_RESTORE
    [Win]::GetWindowRect($h, [ref]$w) | Out-Null; [Win]::GetClientRect($h, [ref]$c) | Out-Null
    $bw = ($w.Right - $w.Left) - $c.Right; $bh = ($w.Bottom - $w.Top) - $c.Bottom   # borders and title bar
    [Win]::SetWindowPos($h, [IntPtr]::Zero, 0, 0, $Width + $bw, $Height + $bh, 0x0414) | Out-Null   # NOZORDER | NOACTIVATE | NOSENDCHANGING (lets a window be larger than the screen)
    Start-Sleep -Milliseconds 800
    [Win]::GetWindowRect($h, [ref]$w) | Out-Null; [Win]::GetClientRect($h, [ref]$c) | Out-Null
    "now: at $($w.Left),$($w.Top) size $($w.Right - $w.Left)x$($w.Bottom - $w.Top), client $($c.Right)x$($c.Bottom)"
}
