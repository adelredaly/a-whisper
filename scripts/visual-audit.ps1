<#
  Visual audit for A Whisper.

  Runs on a real Windows desktop: installs the build (or uses the copy that is
  already installed), opens it, and photographs every section in the rail plus
  the states around them, so the result can be looked at afterwards.

    pwsh -NoProfile -File scripts\visual-audit.ps1 `
         -Installer .\A-Whisper_0.13.15_x64-setup.exe -Out visual-audit

  Nothing in the app is changed. The only thing this touches is the app's own
  settings store, so the run can show Post Process and Debug (the rail hides
  both until they are switched on) and so What's New does not cover the app.

  Two passes:
    A  default install: Post Process and Debug off, the rail as a new user
       sees it.
    B  Post Process, Debug and Experimental switched on, so every section and
       the Experimental group are photographed.

  Per section: the page as it opens, then scrolled to the bottom (where the
  top band and the last rows live). Plus: the models legend open, About with
  "More details" open, a dropdown open, the rail collapsed and reopened.

  Tooltips are not photographed: they need the pointer held still over a
  control, which is a separate pass.
#>
param(
  [string]$Installer = '',
  [string]$ExePath = '',
  [string]$Out = 'visual-audit',
  [int]$SettleMs = 1100
)

$ErrorActionPreference = 'Stop'
if (-not $ExePath) { $ExePath = Join-Path $env:LOCALAPPDATA 'A Whisper\a-whisper.exe' }
$Out = [System.IO.Path]::GetFullPath($Out)
New-Item -ItemType Directory -Force -Path $Out | Out-Null

Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes

Add-Type @"
using System;
using System.Text;
using System.Runtime.InteropServices;
public class VA {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr p);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int max);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr h, int x, int y, int w, int ht, bool repaint);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, int dx, int dy, int d, UIntPtr e);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  public static IntPtr Find(int pid) {
    IntPtr found = IntPtr.Zero;
    EnumWindows((h, l) => {
      uint p; GetWindowThreadProcessId(h, out p);
      if (p == (uint)pid && IsWindowVisible(h)) {
        var sb = new StringBuilder(512); GetWindowText(h, sb, 512);
        if (sb.ToString().Contains("A Whisper")) { found = h; return false; }
      }
      return true;
    }, IntPtr.Zero);
    return found;
  }
  public static void Click(int x, int y) {
    SetCursorPos(x, y - 4); System.Threading.Thread.Sleep(120);
    SetCursorPos(x, y); System.Threading.Thread.Sleep(220);
    mouse_event(0x0002, 0, 0, 0, UIntPtr.Zero); System.Threading.Thread.Sleep(50);
    mouse_event(0x0004, 0, 0, 0, UIntPtr.Zero);
  }
  public static void Wheel(int notches) {
    mouse_event(0x0800, 0, 0, notches * 120, UIntPtr.Zero);
  }
}
"@

$script:Handle = [IntPtr]::Zero
$script:Rect = New-Object VA+RECT
$script:App = $null
$script:Shots = New-Object System.Collections.Generic.List[string]
$script:Notes = New-Object System.Collections.Generic.List[string]

function Write-Step([string]$text) { Write-Host "`n=== $text ===" -ForegroundColor Cyan }
function Write-Note([string]$text) {
  Write-Host "  note: $text" -ForegroundColor Yellow
  $script:Notes.Add($text) | Out-Null
}

# ---- the app window ---------------------------------------------------------
function Stop-App {
  if ($script:App -and -not $script:App.HasExited) {
    Stop-Process -Id $script:App.Id -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2
  }
  Get-Process -Name 'a-whisper' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
  $script:Handle = [IntPtr]::Zero
}

function Start-App {
  Stop-App
  $script:App = Start-Process -FilePath $ExePath -PassThru
  $deadline = (Get-Date).AddSeconds(90)
  while ((Get-Date) -lt $deadline) {
    Start-Sleep -Milliseconds 500
    $h = [VA]::Find($script:App.Id)
    if ($h -ne [IntPtr]::Zero) { $script:Handle = $h; break }
  }
  if ($script:Handle -eq [IntPtr]::Zero) { throw 'the app window never appeared' }
  [void][VA]::ShowWindow($script:Handle, 5)
  [void][VA]::SetForegroundWindow($script:Handle)
  Start-Sleep -Seconds 4
  [void][VA]::GetWindowRect($script:Handle, [ref]$script:Rect)
  $w = $script:Rect.Right - $script:Rect.Left
  $h2 = $script:Rect.Bottom - $script:Rect.Top
  if ($w -le 0 -or $h2 -le 0) { throw 'the app window has no size' }

  # The app remembers where it was last left, and on the runner that put its
  # bottom edge behind the taskbar: the last rows of every page, and the top of
  # the footer, were photographed as desktop. Put it at the top-left of the work
  # area and shrink it only if it would not fit.
  $work = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
  $fitW = [math]::Min($w, $work.Width - 8)
  $fitH = [math]::Min($h2, $work.Height - 8)
  [void][VA]::MoveWindow($script:Handle, $work.X + 4, $work.Y + 4, $fitW, $fitH, $true)
  Start-Sleep -Milliseconds 800
  [void][VA]::GetWindowRect($script:Handle, [ref]$script:Rect)
  $w = $script:Rect.Right - $script:Rect.Left
  $h2 = $script:Rect.Bottom - $script:Rect.Top
  Write-Host "  window: $w x $h2 at $($script:Rect.Left),$($script:Rect.Top) (work area $($work.Width)x$($work.Height))"
}

# ---- photographs -----------------------------------------------------------
function Shot([string]$name) {
  $r = $script:Rect
  $w = $r.Right - $r.Left
  $ht = $r.Bottom - $r.Top
  $bmp = New-Object System.Drawing.Bitmap $w, $ht
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.CopyFromScreen($r.Left, $r.Top, 0, 0, $bmp.Size)
  $g.Dispose()
  $path = Join-Path $Out "$name.png"
  $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
  # A window that failed to paint photographs as one flat colour. Say so here
  # rather than leaving it to whoever opens the file.
  $colours = New-Object 'System.Collections.Generic.HashSet[string]'
  for ($y = 0; $y -lt $ht; $y += 8) {
    for ($x = 0; $x -lt $w; $x += 8) { [void]$colours.Add($bmp.GetPixel($x, $y).ToArgb().ToString()) }
  }
  $bmp.Dispose()
  $script:Shots.Add($path) | Out-Null
  if ($colours.Count -lt 24) { Write-Note "$name.png looks blank ($($colours.Count) colours)" }
  Write-Host "  $name.png  ($($colours.Count) colours)"
}

# ---- driving it ------------------------------------------------------------
function Click-Rel([int]$dx, [int]$dy) {
  [VA]::Click($script:Rect.Left + $dx, $script:Rect.Top + $dy)
  Start-Sleep -Milliseconds $SettleMs
}

# The same words appear twice on screen: the rail row and the page's own
# heading. A rail row is what the run wants whenever one exists, so matches
# inside the 200px rail win; anything else falls back to the first match.
function Get-NamedPoint([string]$name) {
  try {
    $root = [System.Windows.Automation.AutomationElement]::FromHandle($script:Handle)
    if (-not $root) { return $null }
    $cond = New-Object System.Windows.Automation.PropertyCondition(
      [System.Windows.Automation.AutomationElement]::NameProperty, $name)
    $all = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, $cond)
    if (-not $all -or $all.Count -eq 0) { return $null }
    $first = $null
    for ($i = 0; $i -lt $all.Count; $i++) {
      $b = $all[$i].Current.BoundingRectangle
      if ($b.Width -le 1 -or $b.Height -le 1) { continue }
      $point = @{ X = [int]($b.X + $b.Width / 2); Y = [int]($b.Y + $b.Height / 2) }
      if (-not $first) { $first = $point }
      if ($b.X -lt ($script:Rect.Left + 200)) { return $point }
    }
    return $first
  } catch {
    return $null
  }
}

function Click-Named([string]$name) {
  $p = Get-NamedPoint $name
  if (-not $p) { return $false }
  [VA]::Click($p.X, $p.Y)
  Start-Sleep -Milliseconds $SettleMs
  return $true
}

function Scroll-Bottom {
  $cx = $script:Rect.Left + 200 + [int](($script:Rect.Right - $script:Rect.Left - 200) / 2)
  $cy = $script:Rect.Top + [int](($script:Rect.Bottom - $script:Rect.Top) / 2)
  [void][VA]::SetCursorPos($cx, $cy)
  Start-Sleep -Milliseconds 150
  for ($i = 0; $i -lt 14; $i++) { [VA]::Wheel(-3); Start-Sleep -Milliseconds 80 }
  Start-Sleep -Milliseconds 700
}

function Scroll-Top {
  $cx = $script:Rect.Left + 200 + [int](($script:Rect.Right - $script:Rect.Left - 200) / 2)
  $cy = $script:Rect.Top + [int](($script:Rect.Bottom - $script:Rect.Top) / 2)
  [void][VA]::SetCursorPos($cx, $cy)
  Start-Sleep -Milliseconds 150
  for ($i = 0; $i -lt 16; $i++) { [VA]::Wheel(3); Start-Sleep -Milliseconds 80 }
  Start-Sleep -Milliseconds 500
}

function Send-Escape {
  [void][VA]::SetForegroundWindow($script:Handle)
  Start-Sleep -Milliseconds 300
  [System.Windows.Forms.SendKeys]::SendWait('{ESC}')
  Start-Sleep -Milliseconds 700
}

# ---- the app's own settings, so the run can see the hidden sections --------
function Set-Store([hashtable]$values) {
  $path = Join-Path $env:APPDATA 'com.awhisper.app\settings_store.json'
  if (-not (Test-Path $path)) { throw "settings store not found at $path" }
  $raw = Get-Content $path -Raw | ConvertFrom-Json
  if (-not $raw.settings) {
    $raw | Add-Member -NotePropertyName settings -NotePropertyValue ([pscustomobject]@{}) -Force
  }
  foreach ($k in $values.Keys) {
    $raw.settings | Add-Member -NotePropertyName $k -NotePropertyValue $values[$k] -Force
  }
  $raw | ConvertTo-Json -Depth 100 | Set-Content $path -Encoding UTF8
  Write-Host "  store: $(($values.Keys | Sort-Object) -join ', ')"
}

# ---- install ---------------------------------------------------------------
if ($Installer) {
  Write-Step 'Install'
  $setup = [System.IO.Path]::GetFullPath($Installer)
  if (-not (Test-Path $setup)) { throw "installer not found: $setup" }
  $proc = Start-Process -FilePath $setup -ArgumentList '/S' -PassThru -Wait
  if ($proc.ExitCode -ne 0) { throw "installer exited with $($proc.ExitCode)" }
  Write-Host "  installed from $setup"
}
if (-not (Test-Path $ExePath)) { throw "installed exe not found: $ExePath" }
$version = (Get-Item $ExePath).VersionInfo.FileVersion
Write-Host "  app: $ExePath (version $version)"

# One launch with the app's own defaults, only so it writes its store.
Write-Step 'Warm launch (so the app writes its settings store)'
Start-App
Stop-App

# The rail, in the order the app draws it. Each row is 34px tall with a 2px
# gap, and the first one starts 58px down, so row i sits at 75 + 36i. The row
# is only the fallback: the name is tried first.
$RAIL = @('General', 'History', 'System Audio', 'Models', 'Advanced', 'Post Process', 'Debug', 'About')
$RAIL_TOP = 75
$RAIL_PITCH = 36

function Get-VisibleRail([bool]$postProcess, [bool]$debug) {
  $list = New-Object System.Collections.Generic.List[string]
  foreach ($name in $RAIL) {
    if ($name -eq 'Post Process' -and -not $postProcess) { continue }
    if ($name -eq 'Debug' -and -not $debug) { continue }
    $list.Add($name) | Out-Null
  }
  return $list
}

function Invoke-Pass([string]$prefix, [bool]$postProcess, [bool]$debug, [bool]$experimental) {
  Set-Store @{
    onboarding_completed          = $true
    show_whats_new_on_update      = $false
    whats_new_last_seen_version   = "$version"
    post_process_enabled          = $postProcess
    debug_mode                    = $debug
    experimental_enabled          = $experimental
    layout                        = 'rail'
  }
  Start-App
  $visible = Get-VisibleRail $postProcess $debug
  Write-Host "  rail: $($visible -join ' | ')"

  for ($i = 0; $i -lt $visible.Count; $i++) {
    $name = $visible[$i]
    $slug = ($name.ToLower() -replace '[^a-z0-9]', '')
    $row = $RAIL_TOP + $RAIL_PITCH * $i
    $clicked = Click-Named $name
    if (-not $clicked) {
      Write-Host "  '$name' not found by name; clicking row $row"
      Click-Rel 100 $row
    }
    Start-Sleep -Milliseconds 500
    Shot "$prefix-$slug"
    Scroll-Bottom
    Shot "$prefix-$slug-bottom"
    Scroll-Top

    # The states that only exist inside one page.
    if ($name -eq 'Models') {
      if (Click-Named 'How models are graded') { Shot "$prefix-models-legend"; Send-Escape }
      else { Write-Note 'models legend button not found by name' }
    }
    if ($name -eq 'About') {
      if (Click-Named 'More details') {
        Start-Sleep -Milliseconds 400
        Shot "$prefix-about-more-details"
        Scroll-Bottom
        Shot "$prefix-about-more-details-bottom"
        Scroll-Top
      } else { Write-Note 'About "More details" not found by name' }
      # One dropdown open: the window layout picker, whose trigger reads Rail.
      if (Click-Named 'Rail') {
        Start-Sleep -Milliseconds 400
        Shot "$prefix-dropdown-open"
        Send-Escape
      } else { Write-Note 'layout dropdown not found by name' }
    }
  }

  # The rail put away and brought back.
  if (Click-Named 'Collapse sidebar') {
    Start-Sleep -Milliseconds 500
    Shot "$prefix-rail-collapsed"
    if (Click-Named 'Show sidebar') {
      Start-Sleep -Milliseconds 500
      Shot "$prefix-rail-reopened"
    } else { Write-Note 'reopen control not found by name' }
  } else { Write-Note 'collapse control not found by name' }

  Stop-App
}

Write-Step 'Pass A: a fresh install (Post Process and Debug off)'
Invoke-Pass 'a' $false $false $false

Write-Step 'Pass B: Post Process, Debug and Experimental on'
Invoke-Pass 'b' $true $true $true

# ---- what the run produced -------------------------------------------------
Write-Step 'Result'
$manifest = Join-Path $Out 'manifest.txt'
$lines = New-Object System.Collections.Generic.List[string]
$lines.Add("A Whisper visual audit") | Out-Null
$lines.Add("version: $version") | Out-Null
$lines.Add("exe: $ExePath") | Out-Null
$lines.Add("window: $($script:Rect.Right - $script:Rect.Left) x $($script:Rect.Bottom - $script:Rect.Top)") | Out-Null
$lines.Add("taken: $(Get-Date -Format o)") | Out-Null
$lines.Add('') | Out-Null
$lines.Add('photographs:') | Out-Null
foreach ($s in $script:Shots) { $lines.Add("  $(Split-Path $s -Leaf)  $([math]::Round((Get-Item $s).Length / 1KB, 1)) KB") | Out-Null }
$lines.Add('') | Out-Null
$lines.Add('notes:') | Out-Null
if ($script:Notes.Count -eq 0) { $lines.Add('  none') | Out-Null }
foreach ($n in $script:Notes) { $lines.Add("  $n") | Out-Null }
$lines | Set-Content $manifest -Encoding UTF8
Write-Host "  $($script:Shots.Count) photographs in $Out"
Write-Host "  manifest: $manifest"
foreach ($n in $script:Notes) { Write-Host "  note: $n" -ForegroundColor Yellow }

if ($script:Shots.Count -lt 12) { throw "only $($script:Shots.Count) photographs were taken" }
