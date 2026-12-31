<#
  Visual audit for A Whisper.  (v3)

  Runs on a real Windows desktop: installs the build (or uses the copy that is
  already installed), opens it, and photographs every section in the rail plus
  the states around them, so the result can be looked at afterwards.

    pwsh -NoProfile -File scripts\visual-audit.ps1 `
         -Installer .\A-Whisper_0.13.18_x64-setup.exe -Out audit/v0.13.18

  Four modes, so the same surfaces are photographed in each configuration:

    -Mode ab     the two passes used so far (prefixes a and b), dark, English,
                 window as the app remembers it.  This is the default.
    -Mode light  the same sweep in the light theme (prefix l).
    -Mode ar     the same sweep in Arabic, right to left (prefix r).  Also
                 writes text-dump.txt and latin-strings.txt: every visible
                 label in the window, and the ones that still contain Latin
                 letters while the app is meant to be in Arabic.
    -Mode wide   the same sweep in a ~1100px window (prefix w), to check that
                 nothing overlaps once the row has room.

  Run each mode with its own -Out, or the same -Out to collect them together.

  The four runs the workflow makes, all against the same build:

    pwsh -File scripts\visual-audit.ps1 -Out audit/v0.13.18                       # a, b
    pwsh -File scripts\visual-audit.ps1 -Mode light -Out audit/v0.13.18-light      # l
    pwsh -File scripts\visual-audit.ps1 -Mode ar    -Out audit/v0.13.18-ar         # r
    pwsh -File scripts\visual-audit.ps1 -Mode wide  -Out audit/v0.13.18-wide       # w

  The wide run asks the desktop for a bigger resolution first (the runner boots
  at 1024x768, which cannot hold a 1100px window).  If that is refused the run
  still happens at the widest the screen allows, and the manifest says so.

  Nothing in the app is changed.  The only thing this touches is the app's own
  settings store, so the run can show Post Process and Debug (the rail hides
  both until they are switched on), so it can switch theme and language, and
  so What's New does not cover the app.

  Photographs are of the client area, not of the window rectangle.  A frameless
  window still carries an invisible resize border of about 7px a side, so
  capturing GetWindowRect put a strip of the desktop down the left edge of every
  shot - on the runner a pale orange band, which is not something the app draws.

  Pass A is a fresh install: Post Process and Debug off, the rail as a new user
  sees it.  Pass B switches Post Process, Debug and Experimental on, so every
  section and the Experimental group are photographed.

  Per section: the page as it opens, then scrolled to the bottom (where the
  top band and the last rows live).  Plus: the models legend open, About with
  "More details" open, a dropdown open, the rail collapsed and reopened.

  Tooltips are not photographed: they need the pointer held still over a
  control, which is a separate pass.

  Needs PowerShell 7 (pwsh): the Arabic names below are non-ASCII and Windows
  PowerShell 5.1 would misread the file.  Every name is only a hint - each one
  falls back to the row's coordinates - so a renamed label degrades to a note
  rather than a missing photograph.
#>
param(
  [string]$Installer = '',
  [string]$ExePath = '',
  [string]$Out = 'visual-audit',
  [ValidateSet('ab', 'light', 'ar', 'wide')][string]$Mode = 'ab',
  [string]$Theme = '',
  [string]$Language = '',
  [int]$Width = 0,
  [int]$SettleMs = 1100,
  # Only the two Arabic dialect rows: does the Models page offer them, does the
  # search find them, and does downloading one leave the other alone.
  [switch]$ModelProofOnly
)

$ErrorActionPreference = 'Stop'
if (-not $ExePath) { $ExePath = Join-Path $env:LOCALAPPDATA 'A Whisper\a-whisper.exe' }
$Out = [System.IO.Path]::GetFullPath($Out)
New-Item -ItemType Directory -Force -Path $Out | Out-Null

if ($PSVersionTable.PSVersion.Major -lt 7) {
  Write-Host 'warning: run this with pwsh 7; the Arabic names will not read correctly here' -ForegroundColor Yellow
}

# ---- what this run is -------------------------------------------------------
# A mode sets defaults; an explicit -Theme / -Language / -Width wins over it.
switch ($Mode) {
  'light' { if (-not $Theme) { $Theme = 'light' }; if (-not $Language) { $Language = 'en' } }
  'ar' { if (-not $Theme) { $Theme = 'dark' }; if (-not $Language) { $Language = 'ar' } }
  'wide' { if (-not $Theme) { $Theme = 'dark' }; if (-not $Language) { $Language = 'en' }; if ($Width -le 0) { $Width = 1100 } }
  default { if (-not $Theme) { $Theme = 'dark' }; if (-not $Language) { $Language = 'en' } }
}

# The store is read by the app as serde snake_case, so it has to arrive in
# exactly that shape; a misspelt theme would silently fall back to the default
# and the run would photograph the wrong colours.
$Theme = "$Theme".Trim().ToLowerInvariant()
$Language = "$Language".Trim().ToLowerInvariant()
$KnownThemes = @('system', 'light', 'dark', 'midnight', 'graphite', 'ember', 'moss', 'plum')
if ($Theme -notin $KnownThemes) { throw "unknown theme '$Theme' (one of: $($KnownThemes -join ', '))" }
$Rtl = $Language -in @('ar', 'he', 'fa', 'ur')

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
  [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h, ref POINT p);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr h, int x, int y, int w, int ht, bool repaint);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, int dx, int dy, int d, UIntPtr e);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }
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

# The runner boots at 1024x768, which cannot hold a 1100px window.  Ask for a
# bigger desktop before the window is placed; if the request is refused the run
# still happens, at whatever width the desktop allows, and the manifest says so.
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class Disp {
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Ansi)]
  public struct DEVMODE {
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst=32)] public string dmDeviceName;
    public short dmSpecVersion, dmDriverVersion, dmSize, dmDriverExtra;
    public int dmFields, dmPositionX, dmPositionY, dmDisplayOrientation, dmDisplayFixedOutput;
    public short dmColor, dmDuplex, dmYResolution, dmTTOption, dmCollate;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst=32)] public string dmFormName;
    public short dmLogPixels;
    public int dmBitsPerPel, dmPelsWidth, dmPelsHeight, dmDisplayFlags, dmDisplayFrequency;
    public int dmICMMethod, dmICMIntent, dmMediaType, dmDitherType, dmReserved1, dmReserved2, dmPanningWidth, dmPanningHeight;
  }
  [DllImport("user32.dll", CharSet=CharSet.Ansi)] public static extern bool EnumDisplaySettings(string dev, int mode, ref DEVMODE dm);
  [DllImport("user32.dll")] public static extern int ChangeDisplaySettings(ref DEVMODE dm, int flags);
  public static bool Set(int w, int h) {
    DEVMODE dm = new DEVMODE();
    dm.dmDeviceName = ""; dm.dmFormName = "";
    dm.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE));
    if (!EnumDisplaySettings(null, -1, ref dm)) return false;
    dm.dmPelsWidth = w; dm.dmPelsHeight = h;
    dm.dmFields = 0x80000 | 0x100000;   // DM_PELSWIDTH | DM_PELSHEIGHT
    return ChangeDisplaySettings(ref dm, 0) == 0;
  }
}
"@

$script:Handle = [IntPtr]::Zero
$script:Rect = New-Object VA+RECT
$script:Window = New-Object VA+RECT
$script:ClientOrigin = $null
$script:App = $null
$script:Shots = New-Object System.Collections.Generic.List[string]
$script:Notes = New-Object System.Collections.Generic.List[string]
$script:Texts = New-Object System.Collections.Generic.List[string]

function Write-Step([string]$text) { Write-Host "`n=== $text ===" -ForegroundColor Cyan }
function Write-Note([string]$text) {
  Write-Host "  note: $text" -ForegroundColor Yellow
  $script:Notes.Add($text) | Out-Null
}

# The window is frameless, and Windows still draws an invisible resize border
# around one - about 7px a side.  GetWindowRect therefore describes a rectangle
# bigger than anything the app draws, and photographing it put a strip of the
# desktop into every shot (on the runner that strip is a pale orange band down
# the left edge, which reads as an app bug and is not one).  The capture rect is
# the client area, moved into screen coordinates: GetClientRect for the size,
# ClientToScreen for where its top-left corner actually is.
function Update-CaptureRect {
  $cr = New-Object VA+RECT
  [void][VA]::GetClientRect($script:Handle, [ref]$cr)
  $cw = $cr.Right
  $ch = $cr.Bottom
  if ($cw -le 0 -or $ch -le 0) {
    # No client area to speak of: fall back to the window rectangle.
    [void][VA]::GetWindowRect($script:Handle, [ref]$script:Rect)
    return
  }
  $pt = New-Object VA+POINT
  $pt.X = 0
  $pt.Y = 0
  [void][VA]::ClientToScreen($script:Handle, [ref]$pt)
  $script:Rect.Left = $pt.X
  $script:Rect.Top = $pt.Y
  $script:Rect.Right = $pt.X + $cw
  $script:Rect.Bottom = $pt.Y + $ch
  $script:ClientOrigin = @{ X = $pt.X; Y = $pt.Y }
}

# Where the client area starts on screen, cached for the run.  Every click, the
# cursor the wheel scrolls under, and the manifest are placed from this origin,
# so a click lands on the pixel the photograph shows rather than on the window
# rectangle's corner, which sits an invisible border further out.  The cache is
# dropped whenever the app is stopped, because the next launch gets a new window.
function Get-ClientOrigin {
  if ($null -ne $script:ClientOrigin) { return $script:ClientOrigin }
  if ($script:Handle -eq [IntPtr]::Zero) { return @{ X = 0; Y = 0 } }
  $pt = New-Object VA+POINT
  $pt.X = 0
  $pt.Y = 0
  [void][VA]::ClientToScreen($script:Handle, [ref]$pt)
  $script:ClientOrigin = @{ X = $pt.X; Y = $pt.Y }
  return $script:ClientOrigin
}

# The middle of the content pane, right of the rail: where the wheel goes so a
# scroll does not land on the rail.
function Get-ContentMid {
  $o = Get-ClientOrigin
  $w = $script:Rect.Right - $script:Rect.Left
  $h = $script:Rect.Bottom - $script:Rect.Top
  return @{ X = $o.X + 200 + [int](($w - 200) / 2); Y = $o.Y + [int]($h / 2) }
}

# ---- the app window ---------------------------------------------------------
function Stop-App {
  if ($script:App -and -not $script:App.HasExited) {
    Stop-Process -Id $script:App.Id -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2
  }
  Get-Process -Name 'a-whisper' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
  $script:Handle = [IntPtr]::Zero
  $script:ClientOrigin = $null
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

  # The window rectangle and the client rectangle differ by the invisible
  # resize border, so the border is measured once and every size below is in
  # client pixels: a "1100px window" means 1100px of app, not 1100px including
  # a border nobody can see.
  [void][VA]::GetWindowRect($script:Handle, [ref]$script:Window)
  Update-CaptureRect
  $borderW = ($script:Window.Right - $script:Window.Left) - ($script:Rect.Right - $script:Rect.Left)
  $borderH = ($script:Window.Bottom - $script:Window.Top) - ($script:Rect.Bottom - $script:Rect.Top)
  if ($borderW -lt 0) { $borderW = 0 }
  if ($borderH -lt 0) { $borderH = 0 }

  $w = $script:Rect.Right - $script:Rect.Left
  $h2 = $script:Rect.Bottom - $script:Rect.Top
  if ($w -le 0 -or $h2 -le 0) { throw 'the app window has no client area' }

  # The app remembers where it was last left, and on the runner that put its
  # bottom edge behind the taskbar: the last rows of every page, and the top of
  # the footer, were photographed as desktop. Put it at the top-left of the work
  # area and shrink it only if it would not fit.
  $work = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
  $wantW = if ($Width -gt 0) { $Width } else { $w }
  $fitW = [math]::Min($wantW + $borderW, $work.Width - 8)
  $fitH = [math]::Min($h2 + $borderH, $work.Height - 8)
  if ($Width -gt 0 -and ($fitW - $borderW) -lt $Width) {
    Write-Note "asked for a $Width px window, the desktop only allows $($fitW - $borderW) px (work area $($work.Width)x$($work.Height))"
  }
  [void][VA]::MoveWindow($script:Handle, $work.X + 4, $work.Y + 4, $fitW, $fitH, $true)
  Start-Sleep -Milliseconds 900
  Update-CaptureRect
  $w = $script:Rect.Right - $script:Rect.Left
  $h2 = $script:Rect.Bottom - $script:Rect.Top
  Write-Host "  client: $w x $h2 at $($script:Rect.Left),$($script:Rect.Top) (border ${borderW}x${borderH}, work area $($work.Width)x$($work.Height))"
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

# ---- reading the window's own text -----------------------------------------
# Every label the window is showing, so a language pass can be checked for
# strings that never left English.  Collected from the same tree the clicks
# use, so it is what is really on screen, not what the locale files say.
function Dump-Texts([string]$page) {
  try {
    $root = [System.Windows.Automation.AutomationElement]::FromHandle($script:Handle)
    if (-not $root) { return }
    $all = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants,
      [System.Windows.Automation.Condition]::TrueCondition)
    if (-not $all) { return }
    for ($i = 0; $i -lt $all.Count; $i++) {
      $e = $all[$i]
      $n = $e.Current.Name
      if (-not $n) { continue }
      $n = $n.Trim()
      if (-not $n) { continue }
      $b = $e.Current.BoundingRectangle
      if ($b.Width -le 1 -or $b.Height -le 1) { continue }
      if ($b.X + $b.Width -lt $script:Rect.Left -or $b.X -gt $script:Rect.Right) { continue }
      if ($b.Y + $b.Height -lt $script:Rect.Top -or $b.Y -gt $script:Rect.Bottom) { continue }
      $type = $e.Current.ControlType.ProgrammaticName -replace '^ControlType\.', ''
      $script:Texts.Add("$page`t$type`t$n") | Out-Null
    }
  } catch {
    Write-Note "could not read the window's text on $page"
  }
}

# Words that are allowed to stay in Latin letters in a non-Latin UI: product
# and model names, provider names, units, hotkeys, versions, paths, grades.
$LatinAllowed = @(
  'A Whisper', 'Whisper', 'Parakeet', 'Qwen', 'GigaAM', 'MedASR', 'Cohere', 'Voxstral', 'SenseVoice',
  'TDT', 'CTC', 'RNN', 'GPU', 'CPU', 'RAM', 'MB', 'GB', 'KB', 'OpenAI', 'Anthropic', 'Groq',
  'Gemini', 'OpenRouter', 'Deepgram', 'AssemblyAI', 'ElevenLabs', 'Mistral', 'Together', 'Fireworks',
  'NEW', 'PAID', 'FREE', 'Beta', 'Ctrl', 'Shift', 'Alt', 'Space', 'Esc', 'WAV', 'MP3', 'M4A',
  'JSON', 'TXT', 'GGUF', 'Hugging', 'github', 'adelredaly'
)

function Test-LatinLeak([string]$text) {
  if ($text -notmatch '[A-Za-z]{2}') { return $false }
  if ($text -match '^v?\d') { return $false }              # versions and counts
  if ($text -match '[\\/]') { return $false }              # paths
  if ($text -match '^\d') { return $false }
  if ($text -match '^[A-F][+\-\u2212]?$') { return $false }  # grade chips
  foreach ($w in $LatinAllowed) { if ($text -like "*$w*") { return $false } }
  return $true
}

# ---- driving it ------------------------------------------------------------
function Click-Rel([int]$dx, [int]$dy) {
  $o = Get-ClientOrigin
  [VA]::Click($o.X + $dx, $o.Y + $dy)
  Start-Sleep -Milliseconds $SettleMs
}

function Click-Mid {
  $mid = Get-ContentMid
  [VA]::Click($mid.X, $mid.Y)
  Start-Sleep -Milliseconds $SettleMs
}

# The same words appear twice on screen: the rail row and the page's own
# heading. A rail row is what the run wants whenever one exists, so matches
# inside the 200px rail win; anything else falls back to the first match.
# The rail is on the right when the window is right to left.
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
      $o = Get-ClientOrigin
      $cw = $script:Rect.Right - $script:Rect.Left
      $inRail = if ($Rtl) { $b.X -gt ($o.X + $cw - 200) } else { $b.X -lt ($o.X + 200) }
      if ($inRail) { return $point }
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

# A label that may or may not have been translated: try every spelling given.
function Click-NamedAny([string[]]$names) {
  foreach ($n in $names) {
    if (-not $n) { continue }
    if (Click-Named $n) { return $n }
  }
  return $null
}

function Scroll-Bottom {
  $mid = Get-ContentMid
  [void][VA]::SetCursorPos($mid.X, $mid.Y)
  Start-Sleep -Milliseconds 150
  for ($i = 0; $i -lt 14; $i++) { [VA]::Wheel(-3); Start-Sleep -Milliseconds 80 }
  Start-Sleep -Milliseconds 700
}

function Scroll-Top {
  $mid = Get-ContentMid
  [void][VA]::SetCursorPos($mid.X, $mid.Y)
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
Write-Host "  mode: $Mode  theme: $Theme  language: $Language  width: $(if ($Width -gt 0) { $Width } else { 'as remembered' })"

if ($Width -gt 0) {
  $want = [math]::Max($Width + 200, 1600)
  $ok = $false
  try { $ok = [Disp]::Set($want, 900) } catch { $ok = $false }
  if ($ok) {
    Start-Sleep -Seconds 2
    Write-Host "  desktop: asked for ${want}x900"
  } else {
    Write-Note "could not resize the desktop to ${want}x900; the window will be clamped to the screen"
  }
}

# ---- the two dialect rows, on the Models page -------------------------------
# A screenshot alone cannot say whether a row is offered; these assertions can.
# They run on the installed build, in English, with Arabic as the only language.
function Get-Names {
  $root = [System.Windows.Automation.AutomationElement]::FromHandle($script:Handle)
  $all = $root.FindAll(
    [System.Windows.Automation.TreeScope]::Descendants,
    [System.Windows.Automation.Condition]::TrueCondition)
  $names = New-Object System.Collections.Generic.List[string]
  for ($i = 0; $i -lt $all.Count; $i++) {
    $n = $all[$i].Current.Name
    if ($n) { $names.Add($n) | Out-Null }
  }
  return ,$names
}

function Find-Edit {
  $root = [System.Windows.Automation.AutomationElement]::FromHandle($script:Handle)
  $cond = New-Object System.Windows.Automation.PropertyCondition(
    [System.Windows.Automation.AutomationElement]::ControlTypeProperty,
    [System.Windows.Automation.ControlType]::Edit)
  $edits = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, $cond)
  for ($i = 0; $i -lt $edits.Count; $i++) {
    $b = $edits[$i].Current.BoundingRectangle
    if ($b.Width -ge 80 -and $b.Height -ge 10) { return $edits[$i] }
  }
  return $null
}

# The app is a GUI binary: its stdout only reaches a redirected file, not the
# pipeline, so this runs it the way the model proof does.
function Get-ModelRows {
  $o = Join-Path $env:TEMP 'list-models.out.json'
  $e = Join-Path $env:TEMP 'list-models.err.txt'
  $p = Start-Process -FilePath $ExePath -ArgumentList @('--list-models', '--json') -PassThru -NoNewWindow `
       -RedirectStandardOutput $o -RedirectStandardError $e
  if (-not $p.WaitForExit(120000)) {
    try { $p.Kill($true) } catch {}
    return $null
  }
  if ($p.ExitCode -ne 0) {
    Write-Host "  --list-models exited $($p.ExitCode): $((Get-Content $e -Raw))"
    return $null
  }
  $text = if (Test-Path $o) { Get-Content $o -Raw } else { '' }
  $start = $text.IndexOf('[')
  if ($start -lt 0) { return $null }
  try { return ($text.Substring($start) | ConvertFrom-Json) } catch { return $null }
}

function Invoke-ModelListProof {
  $problems = New-Object System.Collections.Generic.List[string]
  $q4 = 'whisper-large-v3-arabic-dialectal-v2-Q4_0.gguf'
  $q8 = 'whisper-large-v3-arabic-dialectal-v2-Q8_0.gguf'

  Set-Store @{
    onboarding_completed        = $true
    show_whats_new_on_update    = $false
    whats_new_last_seen_version = "$version"
    layout                      = 'rail'
    theme                       = $Theme
    app_language                = $Language
    spoken_languages            = @('ar')
  }
  # The size is the backend's number, not the page's rendering of it: read it
  # from --list-models before the window opens.
  $before = Get-ModelRows
  if (-not $before) {
    $problems.Add('--list-models --json gave nothing before the window opened') | Out-Null
  } else {
    $before | ConvertTo-Json -Depth 4 | Set-Content (Join-Path $Out 'models-before.json') -Encoding UTF8
    foreach ($want in @(@{ id = $q4; mb = 859 }, @{ id = $q8; mb = 1591 })) {
      $r = $before | Where-Object { $_.id -like "*$($want.id)" } | Select-Object -First 1
      if (-not $r) {
        $problems.Add("$($want.id) is not in --list-models") | Out-Null
      } elseif ([int]$r.size_mb -ne $want.mb) {
        $problems.Add("$($want.id) says $($r.size_mb) MB, expected $($want.mb)") | Out-Null
      } else {
        Write-Host "  $($want.id): $($r.size_mb) MB"
      }
    }
  }

  Start-App
  if (-not (Click-NamedAny @('Models', 'النماذج'))) {
    Click-Rel 100 ($RAIL_TOP + $RAIL_PITCH * 3)
  }
  Start-Sleep -Milliseconds 900
  Shot 'models-page'
  $names = Get-Names
  foreach ($want in @('(Q4_0)', '(Q8_0)')) {
    if (-not ($names | Where-Object { $_ -like "*$want*" })) {
      $problems.Add("no row named *$want* on the Models page") | Out-Null
    }
  }
  # What the page shows is for the eye, in the photograph; the numbers above
  # are what the app will actually download.
  foreach ($want in @('859 MB', '1.6 GB')) {
    if (-not ($names | Where-Object { $_ -like "*$want*" })) {
      Write-Note "the page does not show '$want' as text (the photograph has what it shows)"
    }
  }

  # The search: both rows, in the curated group, and nothing under Untested.
  $edit = Find-Edit
  $typed = $false
  if (Click-NamedAny @('Search models', 'ابحث في النماذج')) {
    $typed = $true
  } elseif ($edit) {
    $b = $edit.Current.BoundingRectangle
    [VA]::Click([int]($b.X + $b.Width / 2), [int]($b.Y + $b.Height / 2))
    Start-Sleep -Milliseconds 400
    $typed = $true
    Write-Note 'the search box was reached as an edit field, not by name'
  }
  if (-not $typed) {
    $problems.Add('no search box in the accessibility tree') | Out-Null
  } else {
    [System.Windows.Forms.SendKeys]::SendWait('dialectal')
    Start-Sleep -Milliseconds 1200
    Shot 'models-dialectal-search'
    $found = Get-Names
    $rows = @($found | Where-Object { $_ -like '*Arabic Dialectal v2*' })
    if ($rows.Count -lt 2) {
      $problems.Add("the search 'dialectal' shows $($rows.Count) dialect row(s), not 2") | Out-Null
    }
    if (-not ($found | Where-Object { $_ -like '*For your languages*' })) {
      $problems.Add('the dialect rows are not under "For your languages" (curated)') | Out-Null
    }
    if ($found | Where-Object { $_ -eq 'Untested' }) {
      $problems.Add('the dialect rows landed under "Untested"') | Out-Null
    }
    $found | Set-Content (Join-Path $Out 'models-search-names.txt') -Encoding UTF8

    # Download the smaller one, and only it.
    $row = $null
    $root = [System.Windows.Automation.AutomationElement]::FromHandle($script:Handle)
    $all = $root.FindAll(
      [System.Windows.Automation.TreeScope]::Descendants,
      [System.Windows.Automation.Condition]::TrueCondition)
    for ($i = 0; $i -lt $all.Count; $i++) {
      if ($all[$i].Current.Name -like '*Arabic Dialectal v2 (Q4_0)*') { $row = $all[$i]; break }
    }
    if (-not $row) {
      $problems.Add('the Q4_0 row could not be clicked') | Out-Null
    } else {
      $rb = $row.Current.BoundingRectangle
      [VA]::Click([int]($rb.X + 40), [int]($rb.Y + $rb.Height / 2))
      Start-Sleep -Milliseconds 2500
      Shot 'models-q4-downloading'
      $done = $false
      foreach ($dir in @("$env:APPDATA\com.awhisper.app\models", "$env:LOCALAPPDATA\com.awhisper.app\models")) {
        $file = Join-Path $dir $q4
        $deadline = (Get-Date).AddSeconds(900)
        while ((Get-Date) -lt $deadline) {
          if ((Test-Path $file) -and ((Get-Item $file).Length -eq 901544160)) { $done = $true; break }
          Start-Sleep -Seconds 5
        }
        if ($done) { Write-Host "  Q4_0 on disk: $file" ; break }
      }
      if (-not $done) {
        $problems.Add('Q4_0 never finished downloading (901,544,160 bytes)') | Out-Null
      }
      Shot 'models-q4-downloaded'
    }
  }

  Stop-App
  $models = Get-ModelRows
  if (-not $models) {
    $problems.Add('--list-models --json gave nothing after the download') | Out-Null
  } else {
    $models | ConvertTo-Json -Depth 4 | Set-Content (Join-Path $Out 'models-after-download.json') -Encoding UTF8
    $r4 = $models | Where-Object { $_.id -like "*$q4" }
    $r8 = $models | Where-Object { $_.id -like "*$q8" }
    if (-not $r4 -or -not $r8) {
      $problems.Add('the two dialect models are not both in --list-models') | Out-Null
    } else {
      if (-not $r4.is_downloaded) { $problems.Add('Q4_0 is not downloaded after the proof download') | Out-Null }
      if ($r8.is_downloaded) { $problems.Add('Q8_0 reads as downloaded, but only Q4_0 was') | Out-Null }
      Write-Host "  Q4_0 downloaded=$($r4.is_downloaded)  Q8_0 downloaded=$($r8.is_downloaded)"
    }
  }

  if ($problems.Count -gt 0) {
    foreach ($p in $problems) { Write-Host "  FAIL: $p" -ForegroundColor Red }
    throw "the Models page proof failed: $($problems.Count) problem(s)"
  }
  Write-Host '  the two dialect rows are offered, searchable, curated, and download one at a time'
}

# One launch with the app's own defaults, only so it writes its store.
Write-Step 'Warm launch (so the app writes its settings store)'
Start-App
Stop-App

if ($ModelProofOnly) {
  Write-Step 'The two dialect rows on the Models page'
  Invoke-ModelListProof
  Write-Host "  photographs and dumps in $Out"
  exit 0
}

# The rail, in the order the app draws it. Each row is 34px tall with a 2px
# gap, and the first one starts 58px down, so row i sits at 75 + 36i. The row
# is only the fallback: the name is tried first.
$RAIL_NAMES = @(
  @{ en = 'General'; ar = 'عام' },
  @{ en = 'History'; ar = 'السجل' },
  @{ en = 'System Audio'; ar = 'صوت النظام' },
  @{ en = 'Models'; ar = 'النماذج' },
  @{ en = 'Advanced'; ar = 'متقدم' },
  @{ en = 'Post Process'; ar = 'معالجة لاحقة' },
  @{ en = 'Debug'; ar = 'تصحيح الأخطاء' },
  @{ en = 'About'; ar = 'حول' }
)
$RAIL_TOP = 75
$RAIL_PITCH = 36

function Get-RailName($entry) {
  if ($Language -eq 'ar' -and $entry.ar) { return $entry.ar }
  return $entry.en
}

function Get-VisibleRail([bool]$postProcess, [bool]$debug) {
  $list = New-Object System.Collections.Generic.List[object]
  foreach ($entry in $RAIL_NAMES) {
    if ($entry.en -eq 'Post Process' -and -not $postProcess) { continue }
    if ($entry.en -eq 'Debug' -and -not $debug) { continue }
    $list.Add($entry) | Out-Null
  }
  return $list
}

function Invoke-Pass([string]$prefix, [bool]$postProcess, [bool]$debug, [bool]$experimental) {
  Set-Store @{
    onboarding_completed        = $true
    show_whats_new_on_update    = $false
    whats_new_last_seen_version = "$version"
    post_process_enabled        = $postProcess
    debug_mode                  = $debug
    experimental_enabled        = $experimental
    layout                      = 'rail'
    theme                       = $Theme
    app_language                = $Language
    spoken_languages            = @($Language)
  }
  Start-App
  $visible = Get-VisibleRail $postProcess $debug
  Write-Host "  rail: $(($visible | ForEach-Object { Get-RailName $_ }) -join ' | ')"

  for ($i = 0; $i -lt $visible.Count; $i++) {
    $entry = $visible[$i]
    $name = Get-RailName $entry
    $slug = ($entry.en.ToLower() -replace '[^a-z0-9]', '')
    $row = $RAIL_TOP + $RAIL_PITCH * $i
    $clicked = Click-NamedAny @($name, $entry.en)
    if (-not $clicked) {
      Write-Host "  '$name' not found by name; clicking row $row"
      if ($Rtl) { Click-Rel ($script:Rect.Right - $script:Rect.Left - 100) $row }
      else { Click-Rel 100 $row }
    }
    Start-Sleep -Milliseconds 500
    Shot "$prefix-$slug"
    Dump-Texts "$prefix-$slug"
    Scroll-Bottom
    Shot "$prefix-$slug-bottom"
    Scroll-Top

    # The states that only exist inside one page.
    if ($entry.en -eq 'Models') {
      if (Click-NamedAny @('How models are graded', 'كيف تُقيَّم النماذج')) { Shot "$prefix-models-legend"; Send-Escape }
      else { Write-Note 'models legend button not found by name' }
    }
    if ($entry.en -eq 'About') {
      if (Click-NamedAny @('More details', 'مزيد من التفاصيل')) {
        Start-Sleep -Milliseconds 400
        Shot "$prefix-about-more-details"
        Scroll-Bottom
        Shot "$prefix-about-more-details-bottom"
        Scroll-Top
      } else { Write-Note 'About "More details" not found by name' }
      # One dropdown open: the window layout picker, whose trigger reads Rail.
      if (Click-NamedAny @('Rail', 'الشريط')) {
        Start-Sleep -Milliseconds 400
        Shot "$prefix-dropdown-open"
        Send-Escape
      } else { Write-Note 'layout dropdown not found by name' }
    }
  }

  # The rail put away and brought back.  Neither control is always exposed to
  # the accessibility tree (0.13.19 answers to neither name), so each click
  # falls back to the row it sits on: the footer's last line for the collapse
  # control, the footer's left corner once the rail is a strip.
  $cw = $script:Rect.Right - $script:Rect.Left
  $ch = $script:Rect.Bottom - $script:Rect.Top
  $collapsed = $false
  if (Click-NamedAny @('Collapse sidebar', 'Collapse', 'طيّ الشريط الجانبي')) {
    $collapsed = $true
  } else {
    Click-Rel $(if ($Rtl) { $cw - 35 } else { 35 }) ($ch - 76)
    $collapsed = $true
    Write-Note 'collapse control reached by position (not by name)'
  }
  if ($collapsed) {
    Start-Sleep -Milliseconds 500
    Shot "$prefix-rail-collapsed"
    if (Click-NamedAny @('Show sidebar', 'إظهار الشريط الجانبي')) {
      Start-Sleep -Milliseconds 500
      Shot "$prefix-rail-reopened"
    } else {
      Click-Rel $(if ($Rtl) { $cw - 60 } else { 60 }) ($ch - 36)
      Start-Sleep -Milliseconds 600
      Shot "$prefix-rail-reopened"
      Write-Note 'reopen control reached by position (not by name)'
    }
  }

  Stop-App
}

switch ($Mode) {
  'ab' {
    Write-Step 'Pass A: a fresh install (Post Process and Debug off)'
    Invoke-Pass 'a' $false $false $false
    Write-Step 'Pass B: Post Process, Debug and Experimental on'
    Invoke-Pass 'b' $true $true $true
  }
  'light' {
    Write-Step 'Light theme: every section'
    Invoke-Pass 'l' $true $true $true
  }
  'ar' {
    Write-Step 'Arabic, right to left: every section'
    Invoke-Pass 'r' $true $true $true
  }
  'wide' {
    Write-Step "Wide window ($Width px): every section"
    Invoke-Pass 'w' $true $true $true
  }
}

# ---- what the run produced -------------------------------------------------
Write-Step 'Result'

$textPath = Join-Path $Out 'text-dump.txt'
$script:Texts | Set-Content $textPath -Encoding UTF8
Write-Host "  every visible label: $textPath ($($script:Texts.Count) entries)"

# The strings that are still in Latin letters while the app is in another
# language.  A page that shows one of these has a label nobody translated.
if ($Language -ne 'en') {
  $leaks = New-Object System.Collections.Generic.List[string]
  $seen = New-Object 'System.Collections.Generic.HashSet[string]'
  foreach ($line in $script:Texts) {
    $parts = $line -split "`t"
    if ($parts.Count -lt 3) { continue }
    if (Test-LatinLeak $parts[2]) {
      $key = "$($parts[0])`t$($parts[2])"
      if ($seen.Add($key)) { $leaks.Add($key) | Out-Null }
    }
  }
  $leakPath = Join-Path $Out 'latin-strings.txt'
  $leaks | Set-Content $leakPath -Encoding UTF8
  Write-Host "  still in Latin letters: $leakPath ($($leaks.Count) entries)"
  if ($leaks.Count -gt 0) {
    Write-Note "$($leaks.Count) labels are still in English while the app is in '$Language' - see latin-strings.txt"
  }
}

$manifest = Join-Path $Out 'manifest.txt'
$lines = New-Object System.Collections.Generic.List[string]
$lines.Add("A Whisper visual audit") | Out-Null
$lines.Add("version: $version") | Out-Null
$lines.Add("exe: $ExePath") | Out-Null
$lines.Add("mode: $Mode") | Out-Null
$lines.Add("theme: $Theme") | Out-Null
$lines.Add("language: $Language") | Out-Null
$lines.Add("window: $($script:Rect.Right - $script:Rect.Left) x $($script:Rect.Bottom - $script:Rect.Top) (client area)") | Out-Null
$o = Get-ClientOrigin
$lines.Add("client origin: $($o.X),$($o.Y) (clicks and wheel placed from here)") | Out-Null
$lines.Add("asked width: $(if ($Width -gt 0) { $Width } else { 'as remembered' })") | Out-Null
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
