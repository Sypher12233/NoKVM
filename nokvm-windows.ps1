# NoKVM for Windows 10 and 11: switch a Dell monitor between computers.
# Tested codes are for a Dell U2722DE. They vary by model and maker: see OTHER-MONITORS.md.
# Sends DDC/CI commands over the video cable using Windows' own dxva2.dll.
# Nothing else to install, and no administrator rights needed.
#
#   powershell -ExecutionPolicy Bypass -File .\nokvm-windows.ps1 install

param([string]$Command = 'help', [string]$First = '', [string]$Second = '')

$ErrorActionPreference = 'Stop'

$AppDir   = Join-Path $env:LOCALAPPDATA 'NoKVM'
$Self     = Join-Path $AppDir 'nokvm-windows.ps1'
$Conf     = Join-Path $AppDir 'config.txt'
$LastFile = Join-Path $AppDir 'last.txt'
$Shim     = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\nokvm.cmd'

$PauseMs = 400     # between checks and retries
$Tries   = 25      # attempts per command

# Monitor registers
$INPUT_SOURCE = 0x60
$USB_SWITCH   = 0xE7
$SPLIT_INPUT  = 0xE8
$SPLIT_MODE   = 0xE9

$Ports = @(
    @{ Code = 27; Name = 'USB-C' },
    @{ Code = 15; Name = 'DisplayPort 1' },
    @{ Code = 16; Name = 'DisplayPort 2' },
    @{ Code = 17; Name = 'HDMI 1' },
    @{ Code = 18; Name = 'HDMI 2' }
)

# Kept to C# 5, the version built into Windows PowerShell.
$Native = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

namespace NoKVM {
    public class Screen {
        public IntPtr Handle;
        public string Name;
    }

    public static class Ddc {
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct PhysicalMonitor {
            public IntPtr Handle;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Name;
        }
        delegate bool EnumProc(IntPtr monitor, IntPtr dc, IntPtr rect, IntPtr data);

        [DllImport("user32.dll")]
        static extern bool EnumDisplayMonitors(IntPtr dc, IntPtr clip, EnumProc proc, IntPtr data);
        [DllImport("dxva2.dll", SetLastError = true)]
        static extern bool GetNumberOfPhysicalMonitorsFromHMONITOR(IntPtr monitor, out uint count);
        [DllImport("dxva2.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        static extern bool GetPhysicalMonitorsFromHMONITOR(IntPtr monitor, uint count, [Out] PhysicalMonitor[] list);
        [DllImport("dxva2.dll", SetLastError = true)]
        static extern bool DestroyPhysicalMonitor(IntPtr handle);
        [DllImport("dxva2.dll", SetLastError = true)]
        static extern bool SetVCPFeature(IntPtr handle, byte code, uint value);
        [DllImport("dxva2.dll", SetLastError = true)]
        static extern bool GetVCPFeatureAndVCPFeatureReply(IntPtr handle, byte code, IntPtr type, out uint current, out uint max);

        public static Screen[] Open() {
            List<Screen> found = new List<Screen>();
            EnumProc each = delegate(IntPtr monitor, IntPtr dc, IntPtr rect, IntPtr data) {
                uint count;
                if (GetNumberOfPhysicalMonitorsFromHMONITOR(monitor, out count) && count > 0) {
                    PhysicalMonitor[] list = new PhysicalMonitor[count];
                    if (GetPhysicalMonitorsFromHMONITOR(monitor, count, list)) {
                        foreach (PhysicalMonitor p in list) {
                            Screen s = new Screen();
                            s.Handle = p.Handle;
                            s.Name = p.Name;
                            found.Add(s);
                        }
                    }
                }
                return true;
            };
            EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, each, IntPtr.Zero);
            GC.KeepAlive(each);
            return found.ToArray();
        }

        public static void Close(Screen s) { DestroyPhysicalMonitor(s.Handle); }

        // -1 when the monitor does not answer
        public static long Get(Screen s, byte code) {
            uint current, max;
            return GetVCPFeatureAndVCPFeatureReply(s.Handle, code, IntPtr.Zero, out current, out max) ? (long)current : -1;
        }

        public static bool Set(Screen s, byte code, uint value) { return SetVCPFeature(s.Handle, code, value); }
    }
}
'@

$NativeUi = @'
using System;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace NoKVM {
    public class Hotkeys : NativeWindow {
        const int WM_HOTKEY = 0x0312;
        const uint CTRL_ALT_WIN_NOREPEAT = 0x0001 | 0x0002 | 0x0008 | 0x4000;

        [StructLayout(LayoutKind.Sequential)]
        struct Msg { public IntPtr hwnd; public uint message; public IntPtr w; public IntPtr l; public uint time; public int x; public int y; public uint extra; }

        [DllImport("user32.dll", SetLastError = true)]
        static extern bool RegisterHotKey(IntPtr window, int id, uint modifiers, uint key);
        [DllImport("user32.dll")]
        static extern bool UnregisterHotKey(IntPtr window, int id);
        [DllImport("user32.dll")]
        static extern bool PeekMessage(out Msg m, IntPtr window, uint min, uint max, uint remove);

        public event Action<int> Pressed;

        public Hotkeys() { CreateHandle(new CreateParams()); }
        public bool Add(int key) { return RegisterHotKey(Handle, key, CTRL_ALT_WIN_NOREPEAT, (uint)key); }
        public void Remove(int key) { UnregisterHotKey(Handle, key); }

        // Drop presses that arrived while a switch was still running.
        public void Flush() {
            Msg m;
            while (PeekMessage(out m, Handle, WM_HOTKEY, WM_HOTKEY, 1)) { }
        }

        protected override void WndProc(ref Message m) {
            if (m.Msg == WM_HOTKEY && Pressed != null) Pressed(m.WParam.ToInt32());
            base.WndProc(ref m);
        }
    }
}
'@

# ---------- config: lines of "input|code|name" or "key|value" ----------

function Get-Conf([string]$Key, [string]$Default = '') {
    if (Test-Path $Conf) {
        foreach ($line in (Get-Content $Conf)) {
            $p = $line.Split('|')
            if ($p[0] -eq $Key -and $p.Count -ge 2) { return $p[1].Trim() }
        }
    }
    return $Default
}

function Get-Devices {
    if (-not (Test-Path $Conf)) { return }
    foreach ($line in (Get-Content $Conf)) {
        $p = $line.Split('|')
        if ($p[0] -eq 'input' -and $p.Count -ge 3) {
            [pscustomobject]@{ Code = [int]$p[1]; Name = $p[2].Trim() }
        }
    }
}

function Get-SplitCode { [int](Get-Conf 'split_code' '36') }
function Get-UsbCode   { [int](Get-Conf 'usb_code' '65280') }

function Get-PortName([int]$Code) {
    foreach ($p in $Ports) { if ($p.Code -eq $Code) { return $p.Name } }
    return "input $Code"
}

# Name (any case) or raw code -> code
function Resolve-Device([string]$Name) {
    if (-not $Name) { throw 'say which device' }
    foreach ($d in @(Get-Devices)) { if ($d.Name -eq $Name) { return $d.Code } }
    if ($Name -match '^\d+$') { return [int]$Name }
    throw "no device called '$Name'. Run: nokvm setup"
}

# ---------- monitor ----------

$script:Screen = $null

function Import-Native {
    if (-not ('NoKVM.Ddc' -as [type])) { Add-Type -TypeDefinition $Native }
}

function Close-Screen {
    if ($script:Screen) { [NoKVM.Ddc]::Close($script:Screen); $script:Screen = $null }
}

# The monitor to control: the one set in the config, else a Dell that answers,
# else any that answers. A laptop's own screen does not answer.
function Open-Screen {
    if ($script:Screen) { return $true }
    Import-Native
    $all  = @([NoKVM.Ddc]::Open())
    $pick = $null
    $fixed = Get-Conf 'monitor'
    if ($fixed) {
        $i = [int]$fixed - 1
        if ($i -ge 0 -and $i -lt $all.Count) { $pick = $all[$i] }
    } else {
        $ordered = @($all | Where-Object { $_.Name -match 'dell' }) + @($all | Where-Object { $_.Name -notmatch 'dell' })
        foreach ($s in $ordered) {
            if ([NoKVM.Ddc]::Get($s, $INPUT_SOURCE) -ge 0) { $pick = $s; break }
        }
    }
    foreach ($s in $all) { if ($s -ne $pick) { [NoKVM.Ddc]::Close($s) } }
    $script:Screen = $pick
    return [bool]$pick
}

# Low byte of a register, or -1 when there is no reply. Some Dells answer
# 3855 (0x0F0F) for 15.
function Read-Code([int]$Register) {
    if (-not (Open-Screen)) { return -1 }
    $v = [NoKVM.Ddc]::Get($script:Screen, [byte]$Register)
    if ($v -lt 0) { Close-Screen; return -1 }
    return [int]($v -band 255)
}

function Write-Code([int]$Register, [int]$Value) {
    if (-not (Open-Screen)) { return $false }
    if ([NoKVM.Ddc]::Set($script:Screen, [byte]$Register, [uint32]$Value)) { return $true }
    Close-Screen
    return $false
}

function Wait-Pause { Start-Sleep -Milliseconds $PauseMs }

# Entering or leaving split screen can make Windows lose the monitor for a few
# seconds, so keep trying before giving up.
function Set-Code([int]$Register, [int]$Value) {
    for ($i = 1; $i -le $Tries; $i++) {
        if (Write-Code $Register $Value) { return }
        Wait-Pause
    }
    throw "the monitor did not answer. Check it is connected directly, and that DDC/CI is On in its menu (Others)."
}

# Wait until the monitor reports the new value. Gives up quietly.
function Wait-Code([int]$Register, [int]$Value) {
    for ($i = 1; $i -le 5; $i++) {
        Wait-Pause
        if ((Read-Code $Register) -eq ($Value -band 255)) { return }
    }
}

function Test-Support([int]$Register) {
    for ($i = 1; $i -le 3; $i++) {
        if ((Read-Code $Register) -ge 0) { return 'yes' }
        Wait-Pause
    }
    return 'no'
}

# ---------- actions ----------

function Assert-Split { if ((Get-Conf 'split') -eq 'no') { throw 'side by side is turned off for this monitor' } }

function Switch-To([int]$Code) {
    if ((Get-Conf 'split') -ne 'no' -and (Read-Code $SPLIT_MODE) -ne 0) {
        Set-Code $SPLIT_MODE 0; Wait-Code $SPLIT_MODE 0
    }
    if ((Read-Code $INPUT_SOURCE) -ne $Code) { Set-Code $INPUT_SOURCE $Code }
}

function Save-Sides([int]$Left, [int]$Right) { Set-Content -Path $LastFile -Value "$Left $Right" -Encoding Ascii }

function Start-Split([int]$Left, [int]$Right) {
    Assert-Split
    if ($Left -eq $Right) { throw 'pick two different devices' }
    if ((Read-Code $INPUT_SOURCE) -ne $Left) { Set-Code $INPUT_SOURCE $Left; Wait-Code $INPUT_SOURCE $Left }
    $null = Write-Code $SPLIT_INPUT $Right      # early, so the split opens on the right device
    Wait-Pause
    $mode = Get-SplitCode
    Set-Code $SPLIT_MODE $mode; Wait-Code $SPLIT_MODE $mode
    Set-Code $SPLIT_INPUT $Right                # again: some Dells reset it on entering split
    Save-Sides $Left $Right
}

# Left and right as the monitor reports them. Nothing when unclear.
function Read-Sides {
    $l = Read-Code $INPUT_SOURCE
    $r = Read-Code $SPLIT_INPUT
    if ($l -lt 0 -or $r -lt 0) { return }
    $r = $r -band 31
    $codes = @(Get-Devices | ForEach-Object { $_.Code })
    if ($l -ne $r -and $codes -contains $l -and $codes -contains $r) { return @($l, $r) }
}

# Last pair used, else the first other device with this PC, else the first two.
function Get-DefaultSides {
    if (Test-Path $LastFile) {
        $p = @((Get-Content $LastFile -TotalCount 1).Trim() -split '\s+')
        if ($p.Count -eq 2) { return @([int]$p[0], [int]$p[1]) }
    }
    $codes = @(Get-Devices | ForEach-Object { $_.Code })
    if ($codes.Count -lt 2) { throw 'side by side needs two named devices. Run: nokvm setup' }
    $me = [int](Get-Conf 'self' '0')
    if ($codes -contains $me) { return @(@($codes | Where-Object { $_ -ne $me })[0], $me) }
    return @($codes[0], $codes[1])
}

# Side by side, or swap the sides when it is already on.
function Switch-Sides {
    Assert-Split
    if ((Read-Code $SPLIT_MODE) -le 0) {
        $s = @(Get-DefaultSides)
        Start-Split $s[0] $s[1]
        return
    }
    $s = @(Read-Sides)
    if ($s.Count -ne 2) { $s = @(Get-DefaultSides) }
    $left = $s[1]; $right = $s[0]
    # Quick way: swap without leaving split. Check it, else rebuild the split.
    Set-Code $INPUT_SOURCE $left; Wait-Code $INPUT_SOURCE $left
    Set-Code $SPLIT_INPUT $right; Wait-Pause
    $now = @(Read-Sides)
    if ($now.Count -eq 2 -and $now[0] -eq $left -and $now[1] -eq $right) { Save-Sides $left $right; return }
    Set-Code $SPLIT_MODE 0; Wait-Code $SPLIT_MODE 0
    Start-Split $left $right
}

function Stop-Split { Assert-Split; Set-Code $SPLIT_MODE 0 }

function Switch-Usb {
    if ((Get-Conf 'usb') -eq 'no') { throw 'the USB switch is turned off for this monitor' }
    Set-Code $USB_SWITCH (Get-UsbCode)
}

# One command at a time, so a double press cannot scramble the order.
function Invoke-Locked([scriptblock]$Action) {
    $lock = New-Object System.Threading.Mutex($false, 'NoKVM.Command')
    $mine = $false
    try {
        try { $mine = $lock.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $mine = $true }
        if ($mine) { & $Action }
    } finally {
        if ($mine) { $lock.ReleaseMutex() }
        $lock.Dispose()
    }
}

# ---------- check and setup ----------

function Show-Check {
    Import-Native
    Close-Screen
    Write-Host 'Displays:'
    $n = 0
    foreach ($s in @([NoKVM.Ddc]::Open())) {
        $n++
        $answer = if ([NoKVM.Ddc]::Get($s, $INPUT_SOURCE) -ge 0) { 'answers' } else { 'no DDC/CI reply' }
        Write-Host "  [$n] $($s.Name) ($answer)"
        [NoKVM.Ddc]::Close($s)
    }
    if ($n -eq 0) { Write-Host '  none found' }
    $cur = Read-Code $INPUT_SOURCE
    if ($cur -lt 0) {
        Write-Host "Input now:     no reply. Turn on DDC/CI in the monitor's menu (Others),"
        Write-Host '               and avoid docks or adapters that block DDC.'
        return
    }
    Write-Host "Input now:     $(Get-PortName $cur) ($cur)"
    Write-Host "Split screen:  $(Test-Support $SPLIT_MODE)"
    Write-Host "USB switching: $(Test-Support $USB_SWITCH)"
    Write-Host "(A 'yes' means the monitor answered. Try the feature to be sure.)"
}

function Invoke-Setup {
    $null = New-Item -ItemType Directory -Force -Path $AppDir
    $keep = @()
    if (Test-Path $Conf) { $keep = @(Get-Content $Conf | Where-Object { $_ -match '^(monitor|split_code|usb_code)\|' }) }
    Show-Check
    $cur = Read-Code $INPUT_SOURCE
    if ($cur -lt 0) { throw 'cannot reach the monitor, so nothing was saved' }
    Write-Host ''
    Write-Host 'Name the device on each port, the same as on your other computers.'
    Write-Host 'Press Enter for a port you do not use.'
    $devices = @()
    foreach ($p in $Ports) {
        $name = (Read-Host "  $($p.Name)") -replace '[^A-Za-z0-9 _.-]', ''
        $name = $name.Trim()
        if (-not $name) { continue }
        if (@($devices | Where-Object { $_.Name -eq $name }).Count) {
            Write-Host "    '$name' is already used, so this one is '$name 2'"
            $name = "$name 2"
        }
        $devices += [pscustomobject]@{ Code = $p.Code; Name = $name }
    }
    if (-not $devices.Count) { throw 'no devices named, nothing saved' }

    $me = $null
    while (-not $me) {
        $answer = (Read-Host "Which of those is this PC? ($(($devices | ForEach-Object { $_.Name }) -join ', '))").Trim()
        $me = $devices | Where-Object { $_.Name -eq $answer } | Select-Object -First 1
        if (-not $me) { Write-Host '  Type one of the names above.' }
    }

    $lines  = @($devices | ForEach-Object { "input|$($_.Code)|$($_.Name)" })
    $lines += "self|$($me.Code)"
    $lines += "split|$(Test-Support $SPLIT_MODE)"
    $lines += "usb|$(Test-Support $USB_SWITCH)"
    $lines += $keep
    Set-Content -Path $Conf -Value $lines -Encoding Ascii
    if (Test-Path $LastFile) { Remove-Item $LastFile }
    Write-Host 'Saved. Change it any time with: nokvm setup'
}

# ---------- tray icon and shortcuts ----------

function New-TrayIcon {
    $bmp = New-Object System.Drawing.Bitmap 32, 32
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.FillRectangle([System.Drawing.Brushes]::DodgerBlue, 1, 6, 14, 16)
    $g.FillRectangle([System.Drawing.Brushes]::Orange, 17, 6, 14, 16)
    $g.FillRectangle([System.Drawing.Brushes]::Gray, 10, 25, 12, 3)
    $g.Dispose()
    return [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
}

# Runs one menu line or shortcut: "to 27", "split 27 17", "flip", "single", "usb"
function Invoke-Job([string]$Job) {
    $p = $Job -split ' '
    try {
        Invoke-Locked {
            switch ($p[0]) {
                'to'     { Switch-To ([int]$p[1]) }
                'split'  { Start-Split ([int]$p[1]) ([int]$p[2]) }
                'flip'   { Switch-Sides }
                'single' { Stop-Split }
                'usb'    { Switch-Usb }
            }
        }
    } catch {
        $script:Tray.ShowBalloonTip(5000, 'NoKVM', "$($_.Exception.Message)", 'Warning')
    }
    $script:Keys.Flush()
}

# Adds a menu line, and a Ctrl+Alt+Win shortcut when a key is given.
function Add-Job($Items, [string]$Text, [string]$Key, [string]$Job) {
    $item = New-Object System.Windows.Forms.ToolStripMenuItem $Text
    $item.Tag = $Job
    $item.add_Click({ param($s, $e) Invoke-Job $s.Tag })
    if ($Key) {
        $id = [int][char]$Key
        if ($script:Keys.Add($id)) {
            $script:Jobs[$id] = $Job
            $item.ShortcutKeyDisplayString = "Ctrl+Alt+Win+$Key"
        } else { $script:Taken += $Key }
    }
    $null = $Items.Add($item)
}

function Add-Line($Items) { $null = $Items.Add((New-Object System.Windows.Forms.ToolStripSeparator)) }

function New-Menu {
    $script:Jobs = @{}
    $script:Taken = @()
    $menu = New-Object System.Windows.Forms.ContextMenuStrip
    $devices = @(Get-Devices)
    $n = 0
    foreach ($d in $devices) { $n++; Add-Job $menu.Items $d.Name "$n" "to $($d.Code)" }
    if ((Get-Conf 'split') -ne 'no' -and $devices.Count -ge 2) {
        Add-Line $menu.Items
        Add-Job $menu.Items 'Side by side / flip' 'S' 'flip'
        $choose = New-Object System.Windows.Forms.ToolStripMenuItem 'Choose sides'
        foreach ($a in $devices) {
            foreach ($b in $devices) {
                if ($a.Code -ne $b.Code) { Add-Job $choose.DropDownItems "$($a.Name) + $($b.Name)" '' "split $($a.Code) $($b.Code)" }
            }
        }
        $null = $menu.Items.Add($choose)
        Add-Job $menu.Items 'Exit side by side' '0' 'single'
    }
    if ((Get-Conf 'usb') -ne 'no') {
        Add-Line $menu.Items
        Add-Job $menu.Items 'Switch keyboard and mouse (USB)' 'K' 'usb'
    }
    Add-Line $menu.Items
    $close = New-Object System.Windows.Forms.ToolStripMenuItem 'Quit NoKVM'
    $close.add_Click({ [System.Windows.Forms.Application]::Exit() })
    $null = $menu.Items.Add($close)
    # Tick the device that is showing.
    $menu.add_Opening({
        param($s, $e)
        $cur = Read-Code $INPUT_SOURCE
        foreach ($i in $s.Items) { if ("$($i.Tag)" -like 'to *') { $i.Checked = ($i.Tag -eq "to $cur") } }
    })
    return , $menu
}

function Start-Tray {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    if (-not ('NoKVM.Hotkeys' -as [type])) {
        Add-Type -TypeDefinition $NativeUi -ReferencedAssemblies System.Windows.Forms
    }
    Import-Native

    $single = New-Object System.Threading.Mutex($false, 'NoKVM.Tray')
    try { if (-not $single.WaitOne(0)) { return } } catch [System.Threading.AbandonedMutexException] { }
    $script:Quit = New-Object System.Threading.EventWaitHandle($false, [System.Threading.EventResetMode]::AutoReset, 'NoKVM.Quit')

    $script:Keys = New-Object NoKVM.Hotkeys
    $script:Keys.add_Pressed({ param($id) if ($script:Jobs.ContainsKey($id)) { Invoke-Job $script:Jobs[$id] } })
    $script:Tray = New-Object System.Windows.Forms.NotifyIcon
    $script:Tray.Icon = New-TrayIcon
    $script:Tray.Text = 'NoKVM'
    $script:Tray.ContextMenuStrip = New-Menu
    $script:Tray.Visible = $true
    if ($script:Taken.Count) {
        $script:Tray.ShowBalloonTip(8000, 'NoKVM', "Another app already uses Ctrl+Alt+Win with: $($script:Taken -join ', '). Use this menu instead.", 'Warning')
    }

    # Lets install and uninstall close a running copy.
    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 500
    $timer.add_Tick({ if ($script:Quit.WaitOne(0)) { [System.Windows.Forms.Application]::Exit() } })
    $timer.Start()

    try { [System.Windows.Forms.Application]::Run() }
    finally {
        $timer.Stop()
        foreach ($id in @($script:Jobs.Keys)) { $script:Keys.Remove($id) }
        $script:Tray.Visible = $false
        $script:Tray.Dispose()
        Close-Screen
        $single.ReleaseMutex()
    }
}

function Stop-Tray {
    $single = New-Object System.Threading.Mutex($false, 'NoKVM.Tray')
    $free = $false
    try {
        try { $free = $single.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $free = $true }
        if (-not $free) {
            $quit = New-Object System.Threading.EventWaitHandle($false, [System.Threading.EventResetMode]::AutoReset, 'NoKVM.Quit')
            $null = $quit.Set()
            try { $free = $single.WaitOne(15000) } catch [System.Threading.AbandonedMutexException] { $free = $true }
            $quit.Dispose()
        }
        if (-not $free) { throw 'the old copy is still running. Quit it from its tray icon, then try again.' }
    } finally {
        if ($free) { $single.ReleaseMutex() }
        $single.Dispose()
    }
}

# ---------- install / uninstall ----------

function Get-StartupLink { Join-Path ([Environment]::GetFolderPath('Startup')) 'NoKVM.lnk' }

function Install-NoKvm {
    Stop-Tray
    $null = New-Item -ItemType Directory -Force -Path $AppDir
    if ($PSCommandPath -ne $Self) { Copy-Item -Path $PSCommandPath -Destination $Self -Force }

    if (@(Get-Devices).Count) { Write-Host 'Keeping your device names. Change them with: nokvm setup' }
    else { Invoke-Setup }

    $shimDir = Split-Path $Shim
    if (Test-Path $shimDir) {
        Set-Content -Path $Shim -Encoding Ascii -Value @(
            '@echo off'
            'powershell -NoProfile -ExecutionPolicy Bypass -File "%LOCALAPPDATA%\NoKVM\nokvm-windows.ps1" %*'
        )
    }

    $link = (New-Object -ComObject WScript.Shell).CreateShortcut((Get-StartupLink))
    $link.TargetPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $link.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$Self`" tray"
    $link.WindowStyle = 7
    $link.Description = 'NoKVM monitor switcher'
    $link.Save()
    Start-Process (Get-StartupLink)

    Write-Host ''
    Write-Host 'Done. Look for the blue and orange icon in the tray, near the clock (it may be under the ^ arrow).'
    Show-Help
}

function Uninstall-NoKvm {
    Stop-Tray
    foreach ($f in @((Get-StartupLink), $Shim, $Conf, $LastFile, $Self)) {
        if (Test-Path $f) { Remove-Item $f -Force }
    }
    if ((Test-Path $AppDir) -and -not @(Get-ChildItem $AppDir -Force).Count) { Remove-Item $AppDir }
    Write-Host 'Removed.'
}

function Show-Help {
    Write-Host 'Shortcuts (hold Ctrl + Alt + Windows):'
    $n = 0
    foreach ($d in @(Get-Devices)) { $n++; Write-Host "  $n   $($d.Name), full screen" }
    Write-Host '  S   side by side, press again to flip'
    Write-Host '  0   exit side by side'
    Write-Host '  K   switch keyboard and mouse (side by side only)'
    Write-Host 'Commands: nokvm to NAME | split LEFT RIGHT | flip | single | usb | check | setup | uninstall'
}

function Invoke-Main {
    switch ($Command) {
        'to'        { $c = Resolve-Device $First; Invoke-Locked { Switch-To $c } }
        'split'     { $l = Resolve-Device $First; $r = Resolve-Device $Second; Invoke-Locked { Start-Split $l $r } }
        'flip'      { Invoke-Locked { Switch-Sides } }
        'single'    { Invoke-Locked { Stop-Split } }
        'usb'       { Invoke-Locked { Switch-Usb } }
        'check'     { Show-Check }
        'setup'     {
            Invoke-Setup
            if (Test-Path (Get-StartupLink)) { Stop-Tray; Start-Process (Get-StartupLink) }
        }
        'tray'      { Start-Tray }
        'install'   { Install-NoKvm }
        'uninstall' { Uninstall-NoKvm }
        default     { Show-Help }
    }
}

# Dot-sourcing loads the functions without running anything, for tests.
if ($MyInvocation.InvocationName -ne '.') {
    try { Invoke-Main }
    catch { Write-Host "NoKVM: $($_.Exception.Message)" -ForegroundColor Red; exit 1 }
    finally { if ('NoKVM.Ddc' -as [type]) { Close-Screen } }
}
