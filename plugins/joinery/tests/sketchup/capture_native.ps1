param(
    [Parameter(Mandatory)] [string]$Evidence,
    [switch]$Inspect,
    [switch]$DismissRoundCorner,
    [long]$CloseInspectedModal
)

$ErrorActionPreference = 'Stop'
$project = (Resolve-Path -LiteralPath "$PSScriptRoot\..\..").Path
$root = Join-Path $project '.artifacts\native'
$directory = (Resolve-Path -LiteralPath $Evidence).Path
if (-not $directory.StartsWith($root + '\', [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Evidence directory is outside .artifacts/native.'
}
$launch = Get-Content -LiteralPath (Join-Path $directory 'launch.json') -Raw | ConvertFrom-Json
$proc = Get-Process -Id $launch.pid
if ($proc.ProcessName -ne 'SketchUp' -or $launch.existing_pids -contains $proc.Id) {
    throw 'The PID does not belong to a dedicated SketchUp test.'
}

Add-Type -AssemblyName System.Drawing
if (-not ('JoineryNativeWindows' -as [type])) {
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class JoineryNativeWindows {
    public struct Window { public IntPtr Handle; public string Caption; public Rect Bounds; }
    [StructLayout(LayoutKind.Sequential)]
    public struct Rect { public int Left, Top, Right, Bottom; }
    private delegate bool Callback(IntPtr handle, IntPtr param);
    [DllImport("user32.dll")] private static extern bool EnumWindows(Callback callback, IntPtr param);
    [DllImport("user32.dll")] private static extern bool EnumChildWindows(IntPtr handle, Callback callback, IntPtr param);
    [DllImport("user32.dll")] private static extern int GetWindowText(IntPtr handle, StringBuilder text, int size);
    [DllImport("user32.dll")] private static extern int GetWindowThreadProcessId(IntPtr handle, out int pid);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr handle);
    [DllImport("user32.dll")] private static extern IntPtr GetDlgItem(IntPtr handle, int itemId);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr handle, out Rect bounds);
    [DllImport("user32.dll")] private static extern bool SetProcessDpiAwarenessContext(IntPtr value);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern IntPtr SendMessageTimeout(
      IntPtr handle, uint message, IntPtr size, StringBuilder text, uint flags, uint timeout, out IntPtr result);
    [DllImport("user32.dll")] private static extern bool PostMessage(IntPtr handle, uint message, IntPtr first, IntPtr second);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr handle, IntPtr hdc, uint flags);
    public static Window[] List(int testPid) {
        SetProcessDpiAwarenessContext(new IntPtr(-4));
        List<Window> windows = new List<Window>();
        EnumWindows(delegate (IntPtr handle, IntPtr unused) {
            int pid;
            GetWindowThreadProcessId(handle, out pid);
            if (pid != testPid || !IsWindowVisible(handle)) return true;
            StringBuilder caption = new StringBuilder(512);
            GetWindowText(handle, caption, caption.Capacity);
            Rect bounds;
            GetWindowRect(handle, out bounds);
            if (caption.Length > 0) windows.Add(new Window { Handle = handle, Caption = caption.ToString(), Bounds = bounds });
            return true;
        }, IntPtr.Zero);
        return windows.ToArray();
    }
    public static bool DismissRoundCorner(int testPid) {
        foreach (Window window in List(testPid)) {
            if (window.Caption != "SketchUp") continue;
            bool recognized = false;
            IntPtr no = IntPtr.Zero;
            EnumChildWindows(window.Handle, delegate(IntPtr handle, IntPtr unused) {
                StringBuilder text = new StringBuilder(1024);
                IntPtr result;
                SendMessageTimeout(handle, 0xD, new IntPtr(1024), text, 2, 300, out result);
                string caption = text.ToString();
                if (caption.Contains("LibFredo6") && caption.Contains("RoundCorner")) recognized = true;
                if (caption.Replace("&", "") == "No") no = handle;
                return true;
            }, IntPtr.Zero);
            if (recognized && no != IntPtr.Zero) return PostMessage(no, 0xF5, IntPtr.Zero, IntPtr.Zero);
        }
        return false;
    }
    public static bool CloseInspectedModal(int testPid, IntPtr handle) {
        foreach (Window window in List(testPid)) {
            if (window.Handle != handle) continue;
            if (window.Caption == "SketchUp") {
                return PostMessage(handle, 0x0010, IntPtr.Zero, IntPtr.Zero);
            }
            if (window.Caption == "File Version Warning") {
                IntPtr okay = GetDlgItem(handle, 1);
                return okay != IntPtr.Zero ? PostMessage(okay, 0xF5, IntPtr.Zero, IntPtr.Zero) :
                    PostMessage(handle, 0x0010, IntPtr.Zero, IntPtr.Zero);
            }
        }
        return false;
    }
}
'@
}

function Get-WindowImage($Window) {
    $bounds = $Window.Bounds
    $bitmap = [System.Drawing.Bitmap]::new($bounds.Right - $bounds.Left, $bounds.Bottom - $bounds.Top)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    try {
        $surface = $graphics.GetHdc()
        try {
            if (![JoineryNativeWindows]::PrintWindow($Window.Handle, $surface, 2)) {
                throw "Windows could not capture $($Window.Caption)."
            }
        } finally { $graphics.ReleaseHdc($surface) }
    } finally { $graphics.Dispose() }
    $bitmap
}

$windows = @([JoineryNativeWindows]::List($proc.Id))
if ($CloseInspectedModal) {
    if (!(Test-Path -LiteralPath (Join-Path $directory "window-$CloseInspectedModal.png"))) {
        throw 'Capture and inspect the exact test window before closing its prompt.'
    }
    if (![JoineryNativeWindows]::CloseInspectedModal($proc.Id, [IntPtr]$CloseInspectedModal)) {
        throw 'The inspected modal is no longer open in its dedicated SketchUp process.'
    }
    return
}
if ($DismissRoundCorner) {
    [JoineryNativeWindows]::DismissRoundCorner($proc.Id)
    return
}
if ($Inspect) {
    foreach ($window in $windows) {
        Write-Output "$( $window.Handle ) $( $window.Caption )"
        $image = Get-WindowImage $window
        try { $image.Save((Join-Path $directory "window-$($window.Handle).png"), [System.Drawing.Imaging.ImageFormat]::Png) }
        finally { $image.Dispose() }
    }
    return
}
$desktop = $windows | Where-Object { $_.Caption -match '^kontak-dua-balok-disposable\*? - SketchUp' } | Select-Object -First 1
$panel = $windows | Where-Object { $_.Caption -eq 'Joinery Studio' } | Select-Object -First 1
if (!$desktop -or !$panel) { throw 'The test model and Joinery panel must both be visible.' }

$image = Get-WindowImage $desktop
$panelImage = Get-WindowImage $panel
try {
    $graphics = [System.Drawing.Graphics]::FromImage($image)
    try {
        $graphics.DrawImageUnscaled($panelImage, ($panel.Bounds.Left - $desktop.Bounds.Left), ($panel.Bounds.Top - $desktop.Bounds.Top))
    } finally { $graphics.Dispose() }
    $image.Save((Join-Path $directory 'desktop.png'), [System.Drawing.Imaging.ImageFormat]::Png)
} finally {
    $panelImage.Dispose()
    $image.Dispose()
}
