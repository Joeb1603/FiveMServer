# Capture the FiveM game window as it appears on screen (NUI included). Used by screenshot.py --window.
# Usage: window_capture.ps1 <out.png>. The window must be visible (not minimised or covered).
param([Parameter(Mandatory = $true)][string]$Out)

Add-Type -AssemblyName System.Drawing
Add-Type @"
using System; using System.Runtime.InteropServices;
public class Win {
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h, ref POINT p);
    public struct RECT { public int L, T, R, B; }
    public struct POINT { public int X, Y; }
}
"@
[Win]::SetProcessDPIAware() | Out-Null

$proc = Get-Process | Where-Object { $_.MainWindowHandle -ne 0 -and $_.MainWindowTitle -like 'FiveM*' -and $_.ProcessName -like '*GTAProcess*' } | Select-Object -First 1
if (-not $proc) {
    $proc = Get-Process | Where-Object { $_.MainWindowHandle -ne 0 -and $_.MainWindowTitle -like 'FiveM*by Cfx.re*' } | Select-Object -First 1
}
if (-not $proc) { Write-Output 'FiveM game window not found'; exit 1 }
$h = $proc.MainWindowHandle
if ([Win]::IsIconic($h)) { Write-Output 'FiveM window is minimised'; exit 1 }

$r = New-Object Win+RECT
[Win]::GetClientRect($h, [ref]$r) | Out-Null
$p = New-Object Win+POINT
[Win]::ClientToScreen($h, [ref]$p) | Out-Null
$w = $r.R - $r.L; $hgt = $r.B - $r.T
if ($w -le 0 -or $hgt -le 0) { Write-Output 'FiveM window has no client area'; exit 1 }

$bmp = New-Object System.Drawing.Bitmap $w, $hgt
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.CopyFromScreen($p.X, $p.Y, 0, 0, (New-Object System.Drawing.Size $w, $hgt))
$bmp.Save($Out, [System.Drawing.Imaging.ImageFormat]::Png)
Write-Output $Out
