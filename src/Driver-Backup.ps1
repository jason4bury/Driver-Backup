<#
.SYNOPSIS
    Driver Backup - Back up your PC's drivers and put them back after a fresh Windows.

.DESCRIPTION
    PowerShell/WPF tool for backing up and restoring Windows drivers.

    Project layout (house style):
        <project>\Source\               the git repo (this script is in Source\src\)
        <project>\Source\assets\        icon (.ico) and logo (.png)
        <project>\Builds\               "Driver Backup v<version>\" release folders, their zips and
                                        "Driver Backup.lnk", made by Build.cmd (no exe)
    Settings and data: %APPDATA%\Driver Backup

.NOTES
    Author:    Jason Rhodes
    Copyright: (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
    Version:   see $script:AppVersion below and CHANGELOG.md
    Runs in Windows PowerShell 5.1 on an STA thread (WPF needs it).
#>

#Requires -Version 5.1

$ErrorActionPreference = 'Stop'

# The version lives here and in CHANGELOG.md; Build.cmd stops if they disagree.
# Two-digit minor: 1.00, 1.01 ... 1.10. The release folder is "Driver Backup v<version>".
$script:AppName     = 'Driver Backup'
$script:AppVersion  = '1.07'
$script:Description = 'PowerShell/WPF tool for backing up and restoring Windows drivers'
$script:Copyright   = 'Copyright (c) 2026 Jason Rhodes'
$script:RepoUrl     = 'https://github.com/jason4bury/Driver-Backup'
$script:IsPrivate   = $false   # private tools keep their data in <project>\Data, inside the vault
$script:AppId       = 'jason4bury.Driver-Backup'   # taskbar ID; the shortcut made by New-DriverBackupShortcut.ps1 uses the same one

# ---------------------------------------------------------------------------
#  Where is everything? No exe: this script runs from Source\src\ (while
#  developing) or from a release folder, Builds\Driver Backup v<version>\ (or
#  wherever the release zip was unpacked), with assets\ beside it.
# ---------------------------------------------------------------------------
# WPF needs an STA thread. Started any other way, restart in Windows PowerShell with -STA.
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"")
    return
}

# One taskbar button with the tool's own icon (not PowerShell's), and pinning it pins the tool.
try {
    Add-Type -Namespace 'HomeTool' -Name 'Shell' -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);'
    [void][HomeTool.Shell]::SetCurrentProcessExplicitAppUserModelID($script:AppId)
} catch { Write-Verbose "No taskbar ID: $($_.Exception.Message)" }

$script:ProgramDir = Split-Path -Parent $PSCommandPath
$script:AssetsDir  = @((Join-Path $script:ProgramDir 'assets'), (Join-Path (Split-Path -Parent $script:ProgramDir) 'assets')) |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $script:AssetsDir) { $script:AssetsDir = Join-Path $script:ProgramDir 'assets' }

function Get-DataDir {
    <# Public tools: %APPDATA%\<App Name>. Private tools: <project>\Data, beside Source\ and
       Builds\, so nothing is written to the unencrypted drive. Never inside Source\ (keeps
       personal data out of git) or a release folder (each version has its own, so data kept
       there would be left behind by the next version). #>
    if (-not $script:IsPrivate) { return (Join-Path $env:APPDATA $script:AppName) }
    $up = Split-Path -Parent $script:ProgramDir
    # Source\src\<script> or Builds\<App> v<x.yy>\<script>: <project> is two levels up.
    if (@('Source', 'Builds') -contains (Split-Path -Leaf $up)) { return (Join-Path (Split-Path -Parent $up) 'Data') }
    return (Join-Path $script:ProgramDir 'Data')   # an unpacked release zip somewhere else
}
$script:DataDir      = Get-DataDir
$script:SettingsPath = Join-Path $script:DataDir 'settings.json'
$script:LogPath      = Join-Path $script:DataDir "$($script:AppName).log"
if (-not (Test-Path -LiteralPath $script:DataDir)) { New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null }


Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, Microsoft.VisualBasic

# ---------------------------------------------------------------------------
#  Home Tools folder picker (shared helper, v1.00)
#
#  Windows' own Explorer-style "Select Folder" box (IFileOpenDialog with
#  FOS_PICKFOLDERS) in place of the old "Browse For Folder" tree.
#
#  HomeTools.FolderDialog has the same members as
#  System.Windows.Forms.FolderBrowserDialog, so a tool swaps
#      New-Object System.Windows.Forms.FolderBrowserDialog
#  for
#      New-Object HomeTools.FolderDialog
#  and keeps the rest of its code (Description, SelectedPath, ShowDialog,
#  Dispose, the "-eq 'OK'" checks).
#
#  - Description becomes the box's title; SelectedPath is where it opens
#    (or the nearest folder above it that still exists).
#  - ShowDialog() / ShowDialog($owner): $owner can be a WinForms form, a WPF
#    window, a window handle or nothing (then the active window owns it).
#  - Returns [System.Windows.Forms.DialogResult] OK / Cancel when WinForms is
#    loaded, or the text 'OK' / 'Cancel' when it isn't (compares the same).
#  - No generic collections, so it compiles in Windows PowerShell 5.1 and
#    PowerShell 7 alike.
#
#  Canonical copy: E:\Created\_shared\Folder-Picker\Folder-Picker.ps1.
#  Tools are single-file builds, so each tool carries its own copy of this block.
# ---------------------------------------------------------------------------
if (-not ('HomeTools.FolderDialog' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
namespace HomeTools {
    [ComImport, Guid("DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7")] internal class FileOpenDialogCom { }
    [ComImport, Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IShellItem {
        void BindToHandler(IntPtr pbc, ref Guid bhid, ref Guid riid, out IntPtr ppv);
        void GetParent(out IShellItem ppsi);
        void GetDisplayName(uint sigdnName, [MarshalAs(UnmanagedType.LPWStr)] out string ppszName);
        void GetAttributes(uint sfgaoMask, out uint psfgaoAttribs);
        void Compare(IShellItem psi, uint hint, out int piOrder);
    }
    [ComImport, Guid("42f85136-db7e-439c-85f1-e4075d135fc8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IFileOpenDialog {
        [PreserveSig] int Show(IntPtr parent);
        void SetFileTypes(uint cFileTypes, IntPtr rgFilterSpec);
        void SetFileTypeIndex(uint iFileType);
        void GetFileTypeIndex(out uint piFileType);
        void Advise(IntPtr pfde, out uint pdwCookie);
        void Unadvise(uint dwCookie);
        void SetOptions(uint fos);
        void GetOptions(out uint pfos);
        void SetDefaultFolder(IShellItem psi);
        void SetFolder(IShellItem psi);
        void GetFolder(out IShellItem ppsi);
        void GetCurrentSelection(out IShellItem ppsi);
        void SetFileName([MarshalAs(UnmanagedType.LPWStr)] string pszName);
        void GetFileName([MarshalAs(UnmanagedType.LPWStr)] out string pszName);
        void SetTitle([MarshalAs(UnmanagedType.LPWStr)] string pszTitle);
        void SetOkButtonLabel([MarshalAs(UnmanagedType.LPWStr)] string pszText);
        void SetFileNameLabel([MarshalAs(UnmanagedType.LPWStr)] string pszLabel);
        void GetResult(out IShellItem ppsi);
    }
    public class FolderDialog : IDisposable {
        [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
        private static extern void SHCreateItemFromParsingName(string pszPath, IntPtr pbc, ref Guid riid, out IShellItem ppv);
        [DllImport("user32.dll")] private static extern IntPtr GetActiveWindow();

        public string Description = "";
        public string SelectedPath = "";
        public string InitialDirectory = "";
        public string OkButtonLabel = "";
        public bool ShowNewFolderButton = true;      // kept for FolderBrowserDialog code; the new box always has New folder
        public bool UseDescriptionForTitle = true;
        public bool AutoUpgradeEnabled = true;      // kept for FolderBrowserDialog code; always the new box
        public object RootFolder;                    // kept for FolderBrowserDialog code; not used
        public object Tag;

        public object ShowDialog() { return ShowDialog(null); }

        public object ShowDialog(object owner) {
            IFileOpenDialog dlg = (IFileOpenDialog)new FileOpenDialogCom();
            try {
                uint options;
                dlg.GetOptions(out options);
                dlg.SetOptions(options | 0x20 | 0x40 | 0x800);   // pick folders, file system only, must exist
                if (!string.IsNullOrEmpty(Description)) { dlg.SetTitle(Description.Replace("\r", " ").Replace("\n", " ")); }
                if (!string.IsNullOrEmpty(OkButtonLabel)) { dlg.SetOkButtonLabel(OkButtonLabel); }
                string start = NearestFolder(string.IsNullOrEmpty(SelectedPath) ? InitialDirectory : SelectedPath);
                if (start != null) {
                    try { Guid g = typeof(IShellItem).GUID; IShellItem item; SHCreateItemFromParsingName(start, IntPtr.Zero, ref g, out item); dlg.SetFolder(item); }
                    catch (Exception) { }
                }
                if (dlg.Show(OwnerHandle(owner)) != 0) { return Result("Cancel"); }
                IShellItem result;
                dlg.GetResult(out result);
                string path;
                result.GetDisplayName(0x80058000, out path);   // SIGDN_FILESYSPATH
                SelectedPath = path;
                return Result("OK");
            } finally { Marshal.ReleaseComObject(dlg); }
        }

        public void Reset() { Description = ""; SelectedPath = ""; InitialDirectory = ""; OkButtonLabel = ""; }
        public void Dispose() { }

        private static string NearestFolder(string path) {
            try {
                string p = string.IsNullOrEmpty(path) ? null : path.Trim().Trim('"');
                while (!string.IsNullOrEmpty(p)) {
                    if (Directory.Exists(p)) { return p; }
                    p = Path.GetDirectoryName(p);
                }
            } catch (Exception) { }
            return null;
        }

        private static IntPtr OwnerHandle(object owner) {
            try {
                if (owner is IntPtr) { return (IntPtr)owner; }
                if (owner != null) {
                    PropertyInfo h = owner.GetType().GetProperty("Handle");
                    if (h != null && h.PropertyType == typeof(IntPtr)) { return (IntPtr)h.GetValue(owner, null); }
                    Type helper = FindType("System.Windows.Interop.WindowInteropHelper");   // WPF window
                    if (helper != null) {
                        object w = Activator.CreateInstance(helper, new object[] { owner });
                        return (IntPtr)helper.GetProperty("Handle").GetValue(w, null);
                    }
                }
            } catch (Exception) { }
            return GetActiveWindow();
        }

        private static object Result(string name) {
            Type t = FindType("System.Windows.Forms.DialogResult");
            if (t != null) { return Enum.Parse(t, name); }
            return name;
        }

        private static Type FindType(string fullName) {
            foreach (Assembly a in AppDomain.CurrentDomain.GetAssemblies()) {
                Type t = a.GetType(fullName, false);
                if (t != null) { return t; }
            }
            return null;
        }
    }
}
'@
}


# ---------------------------------------------------------------------------
#  Small helpers
# ---------------------------------------------------------------------------
function Write-AppLog {
    param([string]$Message)
    try { Add-Content -LiteralPath $script:LogPath -Value ('{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message) -Encoding UTF8 }
    catch { Write-Verbose "Couldn't write the log: $($_.Exception.Message)" }
}

function Get-AssetImage {
    <# A frozen BitmapImage for a WPF Image or window Icon, or $null if the asset is missing. #>
    param([string]$Name)
    $path = Join-Path $script:AssetsDir $Name
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    if ($Name -like '*.ico') { return [Windows.Media.Imaging.BitmapFrame]::Create((New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))), 'None', 'OnLoad') }   # every size of the .ico, so the taskbar and title bar get a sharp, full-size icon
    $img = New-Object Windows.Media.Imaging.BitmapImage
    $img.BeginInit()
    $img.StreamSource = New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))
    $img.CacheOption = 'OnLoad'
    $img.EndInit(); $img.Freeze()
    return $img
}

function Get-AppSetting {
    <# Settings from settings.json in the data folder, with the defaults for anything unset. #>
    $s = [ordered]@{
        Look = 'Light'
        BackupRoot = ''          # where backups go (Documents\Driver Backup until chosen)
    }
    if (Test-Path -LiteralPath $script:SettingsPath) {
        try {
            $j = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) { if ($s.Contains($p.Name)) { $s[$p.Name] = [string]$p.Value } }
        } catch { Write-AppLog "settings.json couldn't be read: $($_.Exception.Message)" }
    }
    return $s
}

function Save-AppSetting {
    try { [pscustomobject]$script:Settings | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8 }
    catch { Write-AppLog "settings.json couldn't be saved: $($_.Exception.Message)" }
}

# ---------------------------------------------------------------------------
#  Look: Light, Dark or System (follow Windows). Used from the next start.
# ---------------------------------------------------------------------------
$script:Settings = Get-AppSetting
function Test-DarkLook {
    switch ($script:Settings.Look) {
        'Dark' { return $true }
        'System' {
            try { return ([int](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0) }
            catch { return $false }   # no Windows look setting to read: use the light look
        }
        default { return $false }
    }
}
$script:Dark = Test-DarkLook
$script:Palette = if ($script:Dark) {
    @{ Page = '#111619'; Card = '#182024'; Line = '#2A363C'; ScrollThumb = '#2A363C'; Ink = '#E4ECEF'; Soft = '#97A7AE'; Accent = '#3B8FD1'; AccentInk = '#FFFFFF'
       Field = '#0F1416'; Hover = '#202B30'; Select = '#1D3A52'; Good = '#4CC38A'; Warn = '#E8A93E'; Bad = '#F07178'; Gold = '#F2B33D'; Band = '#151C1F' }
} else {
    @{ Page = '#F3F6F8'; Card = '#FFFFFF'; Line = '#D7DFE4'; ScrollThumb = '#818D95'; Ink = '#1A2329'; Soft = '#56656E'; Accent = '#1F68A8'; AccentInk = '#FFFFFF'
       Field = '#FFFFFF'; Hover = '#ECF3F8'; Select = '#D6E6F4'; Good = '#1E8A57'; Warn = '#9A5B00'; Bad = '#B3261E'; Gold = '#B7791F'; Band = '#E9EFF3' }
}
$script:BrushConv = New-Object Windows.Media.BrushConverter
function Get-Brush([string]$Key) { return $script:BrushConv.ConvertFromString($script:Palette[$Key]) }

function Set-TitleBar([Windows.Window]$Window) {
    <# A dark title bar in the dark look (Windows 10 20H1 and later; older Windows ignores it). #>
    if (-not $script:Dark) { return }
    try {
        if (-not ('DbDwm' -as [type])) { Add-Type -Namespace '' -Name 'DbDwm' -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);' }
        $h = (New-Object Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
        $on = 1; [void][DbDwm]::DwmSetWindowAttribute($h, 20, [ref]$on, 4)
    } catch { Write-Verbose 'no dark title bar' }
}

function Expand-Xaml([string]$Xaml) {
    <# Puts the look's colours into a window's XAML ({Page}, {Ink} ...). #>
    foreach ($k in $script:Palette.Keys) { $Xaml = $Xaml.Replace("{$k}", $script:Palette[$k]) }
    return $Xaml
}

function New-XamlWindow {
    param([Parameter(Mandatory)][string]$Xaml, [Windows.Window]$Owner)
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml](Expand-Xaml $Xaml))))
    if ($Owner) { $w.Owner = $Owner; $w.Icon = $Owner.Icon }
    $w.Add_SourceInitialized({ Set-TitleBar $this })
    return $w
}

# Shared styles: rounded buttons (normal and accent), slim scroll bars, text boxes, tick boxes,
# drop-down lists and list rows.
$script:Styles = @'
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="Padding" Value="14,6"/><Setter Property="Margin" Value="0,0,8,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Select}"/><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Accent" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="{Accent}"/><Setter Property="Foreground" Value="{AccentInk}"/><Setter Property="BorderBrush" Value="{Accent}"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderThickness="0" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.88"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Opacity" Value="0.7"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Small" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="9,4"/><Setter Property="Margin" Value="0,0,6,0"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="Icon" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="8,5"/><Setter Property="Margin" Value="0,0,4,0"/><Setter Property="FontFamily" Value="Segoe MDL2 Assets"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="BuThumb" TargetType="Thumb">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
        <Border x:Name="T" CornerRadius="4" Background="{ScrollThumb}"/>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="T" Property="Background" Value="{Soft}"/></Trigger>
          <Trigger Property="IsDragging" Value="True"><Setter TargetName="T" Property="Background" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="BuPage" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Background" Value="Transparent"/>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Vertical">
          <Setter Property="Width" Value="12"/><Setter Property="MinWidth" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" IsDirectionReversed="True" Width="6" HorizontalAlignment="Center" Margin="0,3">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Width" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Height" Value="12"/><Setter Property="MinHeight" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" Height="6" VerticalAlignment="Center" Margin="3,0">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageLeftCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageRightCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Height" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="{Field}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="CaretBrush" Value="{Ink}"/><Setter Property="Padding" Value="8,0"/><Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,8,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Box" Width="18" Height="18" CornerRadius="4" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <TextBlock x:Name="Tick" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="{AccentInk}" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Box" Property="Background" Value="{Accent}"/><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="Tick" Property="Visibility" Value="Visible"/>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ComboToggle" TargetType="ToggleButton">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToggleButton">
        <Border x:Name="B" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6">
          <TextBlock Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="{Soft}" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,12,0"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Height" Value="32"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Margin" Value="0,4,0,0"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox">
        <Grid>
          <ToggleButton Style="{StaticResource ComboToggle}" Focusable="False" ClickMode="Press"
                        IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"/>
          <ContentPresenter Content="{TemplateBinding SelectionBoxItem}" Margin="10,0,32,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          <Popup IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
            <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4" Margin="0,4,0,0"
                    MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
              <ScrollViewer MaxHeight="360" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
            </Border>
          </Popup>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="4"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Padding" Value="0"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="Foreground" Value="{Ink}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="6" Margin="0,0,0,2"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ContextMenu">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ContextMenu">
        <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4"><StackPanel IsItemsHost="True"/></Border>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="MenuItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="MenuItem">
        <Border x:Name="B" Background="Transparent" Padding="12,7" CornerRadius="4"><ContentPresenter ContentSource="Header"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Head" TargetType="TextBlock">
      <Setter Property="FontSize" Value="15"/><Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style x:Key="Label" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{Soft}"/><Setter Property="Margin" Value="0,10,0,4"/>
    </Style>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="8"/>
    </Style>
    <!-- The date calendar, in the app's own look (Windows' one stays light in the dark look) -->
    <Style x:Key="CalNav" TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Focusable" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="Transparent" CornerRadius="4" Padding="8,5"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.4"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalDay" TargetType="CalendarDayButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarDayButton">
        <Border x:Name="B" Background="Transparent" BorderBrush="Transparent" BorderThickness="1" CornerRadius="4" Margin="1" MinWidth="32" MinHeight="30">
          <TextBlock x:Name="T" Text="{TemplateBinding Content}" Foreground="{Ink}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsInactive" Value="True"><Setter TargetName="T" Property="Foreground" Value="{Soft}"/><Setter TargetName="T" Property="Opacity" Value="0.55"/></Trigger>
          <Trigger Property="IsToday" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Accent}"/><Setter TargetName="T" Property="Foreground" Value="{AccentInk}"/><Setter TargetName="T" Property="Opacity" Value="1"/></Trigger>
          <Trigger Property="IsBlackedOut" Value="True"><Setter TargetName="T" Property="Opacity" Value="0.3"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalMonth" TargetType="CalendarButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarButton">
        <Border x:Name="B" Background="Transparent" CornerRadius="4" Margin="2" MinWidth="54" MinHeight="44">
          <TextBlock x:Name="T" Text="{TemplateBinding Content}" Foreground="{Ink}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsInactive" Value="True"><Setter TargetName="T" Property="Foreground" Value="{Soft}"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="HasSelectedDays" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalItem" TargetType="CalendarItem">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarItem">
        <ControlTemplate.Resources>
          <DataTemplate x:Key="{x:Static CalendarItem.DayTitleTemplateResourceKey}">
            <TextBlock Text="{Binding}" Foreground="{Soft}" FontSize="12" HorizontalAlignment="Center" Margin="0,4,0,4"/>
          </DataTemplate>
        </ControlTemplate.Resources>
        <Grid x:Name="PART_Root">
          <StackPanel>
            <DockPanel Margin="0,0,0,4">
              <Button x:Name="PART_PreviousButton" DockPanel.Dock="Left" Style="{StaticResource CalNav}" Content="&#xE76B;" FontFamily="Segoe MDL2 Assets" FontSize="11"/>
              <Button x:Name="PART_NextButton" DockPanel.Dock="Right" Style="{StaticResource CalNav}" Content="&#xE76C;" FontFamily="Segoe MDL2 Assets" FontSize="11"/>
              <Button x:Name="PART_HeaderButton" Style="{StaticResource CalNav}" FontWeight="SemiBold"/>
            </DockPanel>
            <Grid>
            <Grid x:Name="PART_MonthView" Visibility="Visible">
              <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
              <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
            </Grid>
            <Grid x:Name="PART_YearView" Visibility="Hidden">
              <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
              <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
            </Grid>
            </Grid>
          </StackPanel>
          <Rectangle x:Name="PART_DisabledVisual" Visibility="Collapsed"/>
        </Grid>
        <ControlTemplate.Triggers>
          <DataTrigger Binding="{Binding DisplayMode, RelativeSource={RelativeSource FindAncestor, AncestorType={x:Type Calendar}}}" Value="Year">
            <Setter TargetName="PART_MonthView" Property="Visibility" Value="Collapsed"/><Setter TargetName="PART_YearView" Property="Visibility" Value="Visible"/>
          </DataTrigger>
          <DataTrigger Binding="{Binding DisplayMode, RelativeSource={RelativeSource FindAncestor, AncestorType={x:Type Calendar}}}" Value="Decade">
            <Setter TargetName="PART_MonthView" Property="Visibility" Value="Collapsed"/><Setter TargetName="PART_YearView" Property="Visibility" Value="Visible"/>
          </DataTrigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="Calendar">
      <Setter Property="CalendarItemStyle" Value="{StaticResource CalItem}"/>
      <Setter Property="CalendarDayButtonStyle" Value="{StaticResource CalDay}"/>
      <Setter Property="CalendarButtonStyle" Value="{StaticResource CalMonth}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Calendar">
        <StackPanel x:Name="PART_Root" Margin="4"><CalendarItem x:Name="PART_CalendarItem" Style="{TemplateBinding CalendarItemStyle}"/></StackPanel>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
'@

#region MESSAGES
# ---------------------------------------------------------------------------
#  Messages and questions in the app's own look (not Windows' grey MessageBox)
# ---------------------------------------------------------------------------
$script:MessageXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="Height" Width="500" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock x:Name="MsgText" TextWrapping="Wrap" LineHeight="21"/>
    <TextBox x:Name="MsgInput" Height="34" Margin="0,12,0,0" Visibility="Collapsed"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="MsgYes" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
      <Button x:Name="MsgNo" MinWidth="84" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Show-AppMessage {
    <# A message, or a question (with -NoText: $true for the first button). #>
    param([Parameter(Mandatory)][string]$Text, [string]$Title = $script:AppName, [string]$YesText = 'OK', [string]$NoText,
          [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText
    if ($NoText) { $no.Content = $NoText } else { $no.Visibility = 'Collapsed'; $yes.Margin = '0'; $yes.IsCancel = $true }
    $script:MsgAnswer = $false
    $yes.Add_Click({ $script:MsgAnswer = $true; $w.Close() })
    $no.Add_Click({ $w.Close() })
    [void]$w.ShowDialog()
    return $script:MsgAnswer
}

function Read-AppText {
    <# Asks for a line of text. Returns it, or $null when cancelled. #>
    param([string]$Text, [string]$Title = $script:AppName, [string]$Value = '', [string]$YesText = 'OK', [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $box = $w.FindName('MsgInput'); $box.Visibility = 'Visible'; $box.Text = $Value
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText; $no.Content = 'Cancel'
    $script:MsgAnswer = $null
    $yes.Add_Click({ $script:MsgAnswer = $box.Text; $w.Close() })
    $no.Add_Click({ $w.Close() })
    $w.Add_ContentRendered({ $box.Focus(); $box.SelectAll() })
    [void]$w.ShowDialog()
    return $script:MsgAnswer
}
#endregion MESSAGES

#region ABOUT-BOX
# ---------------------------------------------------------------------------
#  About box (house style): logo, name, version, the one-line description,
#  the copyright and MIT licence, the repo link and where settings live.
# ---------------------------------------------------------------------------
$script:AboutXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="WidthAndHeight" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="13" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22" MaxWidth="440">
    <StackPanel Orientation="Horizontal">
      <Image x:Name="AboutLogo" Width="64" Height="64" Margin="0,0,16,0" RenderOptions.BitmapScalingMode="HighQuality"/>
      <StackPanel VerticalAlignment="Center">
        <TextBlock x:Name="AboutName" FontSize="20" FontWeight="SemiBold"/>
        <TextBlock x:Name="AboutVersion" Foreground="{Soft}"/>
      </StackPanel>
    </StackPanel>
    <TextBlock x:Name="AboutDescription" TextWrapping="Wrap" Margin="0,14,0,0"/>
    <TextBlock x:Name="AboutData" TextWrapping="Wrap" Margin="0,10,0,0" Foreground="{Soft}"/>
    <TextBlock Margin="0,10,0,0"><Hyperlink x:Name="AboutRepo" Foreground="{Accent}"><Run x:Name="AboutRepoText"/></Hyperlink></TextBlock>
    <TextBlock x:Name="AboutCopyright" Margin="0,4,0,0" Foreground="{Soft}"/>
    <Button x:Name="AboutClose" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,16,0,0" IsDefault="True" IsCancel="True"/>
  </StackPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Show-About {
    param([Windows.Window]$Owner)
    $w = New-XamlWindow $script:AboutXaml $Owner
    $w.Title = "About $script:AppName"
    $w.FindName('AboutLogo').Source       = Get-AssetImage 'Driver-Backup.png'
    $w.FindName('AboutName').Text         = $script:AppName
    $w.FindName('AboutVersion').Text      = "Version $script:AppVersion"
    $w.FindName('AboutDescription').Text  = $script:Description
    $w.FindName('AboutData').Text         = "Settings and data: $script:DataDir"
    $w.FindName('AboutRepoText').Text     = $script:RepoUrl
    $w.FindName('AboutRepo').NavigateUri  = [Uri]$script:RepoUrl
    $w.FindName('AboutRepo').Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
    $w.FindName('AboutCopyright').Text    = "$script:Copyright  ·  MIT licence"
    $w.FindName('AboutClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}
#endregion ABOUT-BOX

# ---------------------------------------------------------------------------
#  Help
# ---------------------------------------------------------------------------
$script:HelpText = @'
=== Getting started
## What it does
Driver Backup keeps a copy of your PC's drivers: the ones that came from other companies (the graphics card, Wi-Fi, sound, printer, chipset and so on), not the ones that are part of Windows. After a fresh Windows, or on a PC with the same hardware, it puts them back, so you don't have to hunt for them on the makers' websites.
## This PC
The This PC tab lists those drivers: what each one is for (the device using it), who made it, its kind, version and date.
- Drivers that are installed but have no device using them right now (a printer that isn't plugged in, say) are listed too, marked "not in use".
- Search finds a driver by any of those words; Clear (or Esc) empties it.
- Look again reads the list again (after plugging something in, say).

=== Backing up
## Backing up
1. Tick the drivers you want (all of them are ticked at first; Tick all and Tick none do the whole list).
2. Press Back up ticked drivers. Windows asks for permission once (saving drivers needs administrator rights).
3. Each driver is saved in a folder of its own inside a new backup folder, named after the PC and the date. With them go drivers.csv (a list you can open in Excel), drivers.json (what Driver Backup reads back) and How to restore.txt.
## Where backups go
Backups go in Documents\Driver Backup unless you choose another folder (Change... on the Backups and restoring tab). A USB stick or NAS is a good place: somewhere that survives a fresh Windows.
## Your backups
- Open folder shows a backup in Explorer.
- Delete backup sends it to the Recycle Bin.

=== Restoring
## Picking a backup
On the Backups and restoring tab, pick a backup. Its drivers are listed with how they compare with this PC:
- "Not on this PC: Restore installs it" (blue): the backup has the driver but this PC doesn't. Ticked.
- "Older here (version): Restore updates it" (amber): this PC has an older version than the backup (the one in brackets). Ticked.
- "Same version here: nothing to do" (green): this PC already has it. Not ticked.
- "Newer here (version): left as it is" (grey): this PC already has a newer version, so an older driver is never put back over it. Not ticked.
Only ticked drivers are restored; the line under the list sums up the colours. You can tick or untick any of them yourself.
## Restoring
- Press Restore ticked drivers: Windows asks for permission once, then each one is added to Windows and installed on any device that matches. Some need a restart before they're used.
- A driver whose device isn't there (a printer that isn't plugged in) is kept ready for when it is.
- Open another backup... opens a backup folder from anywhere, such as a USB stick, even one made on another PC.
## After a fresh Windows
1. Copy Driver Backup and your backup folder to the new Windows (or run them from a USB stick), and start Driver Backup.
2. Press Open another backup... if the backup isn't listed.
3. Press Restore ticked drivers.
Restore the network (Wi-Fi) driver first if Windows has no internet yet.

=== More
## Look
The Look button switches between Light, Dark and the same as Windows, from the next start.
'@

function Show-Help {
    <# Help, one page per topic (buttons along the top). -Topic opens a page, such as More. #>
    param([string]$Topic = 'Getting started', $Owner = $script:Window)
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1100" Height="880" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14.5" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="24,18,24,16">
    <WrapPanel x:Name="HelpTabs" DockPanel.Dock="Top" Margin="0,0,0,14"/>
    <Button x:Name="HelpClose" DockPanel.Dock="Bottom" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,14,0,0" IsCancel="True" IsDefault="True"/>
    <Border BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="0,10,0,0">
      <ScrollViewer x:Name="HelpScroll" VerticalScrollBarVisibility="Auto"><StackPanel x:Name="HelpHost" Margin="0,0,14,0" MaxWidth="880" HorizontalAlignment="Left"/></ScrollViewer>
    </Border>
  </DockPanel>
</Window>
'@.Replace('STYLES', $script:Styles)
    $w = New-XamlWindow $x $Owner
    $w.Title = "$script:AppName Help"
    $pages = [ordered]@{}
    $name = ''
    foreach ($line in ($script:HelpText -split "`r?`n")) {
        if ($line -match '^=== (.+)$') { $name = $Matches[1]; $pages[$name] = New-Object System.Collections.Generic.List[string]; continue }
        if ($name) { $pages[$name].Add($line) }
    }
    $state = @{ Window = $w; Pages = $pages; Host = $w.FindName('HelpHost'); Scroll = $w.FindName('HelpScroll'); Tabs = $w.FindName('HelpTabs'); Buttons = @{} }
    $state.Show = {
        param($st, [string]$Page)
        $hostPanel = $st.Host
        $hostPanel.Children.Clear()
        foreach ($k in $st.Buttons.Keys) {
            $b = $st.Buttons[$k]
            if ($k -eq $Page) { $b.Style = $st.Window.FindResource('Accent') } else { $b.ClearValue([Windows.FrameworkElement]::StyleProperty) }
        }
        $title = New-Object Windows.Controls.TextBlock
        $title.Text = $Page; $title.FontSize = 22; $title.FontWeight = 'SemiBold'; $title.Margin = '0,0,0,4'
        [void]$hostPanel.Children.Add($title)
        foreach ($line in $st.Pages[$Page]) {
            if (-not $line.Trim()) { continue }
            $tb = New-Object Windows.Controls.TextBlock
            $tb.TextWrapping = 'Wrap'; $tb.LineHeight = 22
            if ($line -match '^## (.+)$') {
                $tb.Text = $Matches[1]; $tb.FontWeight = 'SemiBold'; $tb.FontSize = 16; $tb.Foreground = Get-Brush 'Accent'; $tb.Margin = '0,16,0,6'
                [void]$hostPanel.Children.Add($tb); continue
            }
            $mark = ''
            if ($line -match '^(\d+)\. (.+)$') { $mark = "$($Matches[1])."; $line = $Matches[2] }
            elseif ($line -match '^- (.+)$') { $mark = [string][char]0x2022; $line = $Matches[1] }
            if ($mark) {
                $row = New-Object Windows.Controls.DockPanel
                $row.Margin = '6,2,0,4'
                $m = New-Object Windows.Controls.TextBlock
                $m.Text = $mark; $m.Width = 26; $m.Foreground = Get-Brush 'Accent'; $m.FontWeight = 'SemiBold'; $m.LineHeight = 22
                [Windows.Controls.DockPanel]::SetDock($m, 'Left')
                $tb.Text = $line
                [void]$row.Children.Add($m); [void]$row.Children.Add($tb)
                [void]$hostPanel.Children.Add($row); continue
            }
            $tb.Text = $line; $tb.Margin = '0,0,0,6'
            [void]$hostPanel.Children.Add($tb)
        }
        $st.Scroll.ScrollToTop()
    }
    foreach ($p in $pages.Keys) {
        $b = New-Object Windows.Controls.Button
        $b.Content = $p; $b.Margin = '0,0,8,8'; $b.MinWidth = 90; $b.Tag = @{ St = $state; Page = $p }
        $b.Add_Click({ & $this.Tag.St.Show $this.Tag.St $this.Tag.Page })
        $state.Buttons[$p] = $b
        [void]$state.Tabs.Children.Add($b)
    }
    if (-not $pages.Contains($Topic)) { $Topic = @($pages.Keys)[0] }
    & $state.Show $state $Topic
    $w.FindName('HelpClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}

#region DRIVERS
# ---------------------------------------------------------------------------
#  The drivers on this PC (pnputil's list of driver packages that came from
#  other companies, named after the devices that use them)
# ---------------------------------------------------------------------------
$script:PnpUtil = Join-Path $env:SystemRoot 'System32\pnputil.exe'

function ConvertTo-DriverVersion([string]$Text) {
    <# "09/04/2024 1.0.0.5" (pnputil, always month/day/year) to a date and a version. #>
    $date = $null; $ver = $Text.Trim()
    if ($Text -match '^\s*(\d{1,2})/(\d{1,2})/(\d{4})\s+(\S+)') {
        try { $date = New-Object DateTime ([int]$Matches[3]), ([int]$Matches[1]), ([int]$Matches[2]) } catch { $date = $null }   # not a real date: shown without one
        $ver = $Matches[4]
    }
    return @{ Date = $date; Version = $ver }
}

function Get-VersionValue([string]$Text) {
    <# A version for comparing ("30.100.2042.1"); 0.0 when it isn't one. #>
    $v = $null
    $clean = ($Text -replace '[^\d\.]', '').Trim('.')
    if ($clean -and $clean.Split('.').Count -lt 2) { $clean += '.0' }
    if ([version]::TryParse($clean, [ref]$v)) { return $v }
    return [version]'0.0'
}

function Get-DriverPackages {
    <# The driver packages from other companies on this PC. #>
    $devices = @{}
    try {
        foreach ($d in Get-CimInstance Win32_PnPSignedDriver -ErrorAction Stop) {
            if ($d.InfName -notlike 'oem*.inf' -or -not $d.DeviceName) { continue }
            $k = $d.InfName.ToLowerInvariant()
            if (-not $devices.ContainsKey($k)) { $devices[$k] = New-Object Collections.Generic.List[string] }
            if (-not $devices[$k].Contains($d.DeviceName)) { $devices[$k].Add($d.DeviceName) }
        }
    } catch { Write-AppLog "Device list unavailable: $($_.Exception.Message)" }
    $list = New-Object Collections.Generic.List[object]
    $xml = $null
    try {
        $raw = (& $script:PnpUtil /enum-drivers /format xml 2>$null) -join "`n"
        if ($raw -match '<PnpUtil') { $xml = [xml]$raw.Substring($raw.IndexOf('<')) }
    } catch { Write-AppLog "pnputil xml list unavailable: $($_.Exception.Message)" }
    if ($xml) {
        foreach ($d in @($xml.PnpUtil.Driver)) {
            $inf = [string]$d.DriverName
            $v = ConvertTo-DriverVersion ([string]$d.DriverVersion)
            $list.Add((New-DriverItem $inf ([string]$d.OriginalName) ([string]$d.ProviderName) ([string]$d.ClassName) $v.Version $v.Date $devices[$inf.ToLowerInvariant()]))
        }
    } else {
        # Older Windows 10: pnputil can't give a list to read, so only drivers that a device is using are found.
        $seen = @{}
        foreach ($d in Get-CimInstance Win32_PnPSignedDriver -ErrorAction SilentlyContinue) {
            if ($d.InfName -notlike 'oem*.inf' -or $seen.ContainsKey($d.InfName)) { continue }
            $seen[$d.InfName] = $true
            $list.Add((New-DriverItem $d.InfName $d.InfName $d.DriverProviderName $d.DeviceClass $d.DriverVersion $d.DriverDate $devices[$d.InfName.ToLowerInvariant()]))
        }
    }
    return , @($list | Sort-Object { -not $_.InUse }, Name)
}

function New-DriverItem($Inf, $Original, $Provider, $Class, $Version, $Date, $Devices) {
    $devs = @($Devices | Where-Object { $_ })
    $name = if ($devs.Count) { $devs[0] + $(if ($devs.Count -gt 1) { " (and $($devs.Count - 1) more)" } else { '' }) } else { [IO.Path]::GetFileNameWithoutExtension($Original) }
    $dateText = if ($Date) { ([datetime]$Date).ToString('d MMM yyyy') } else { '' }
    $o = [pscustomobject]@{
        Use = $true; Inf = $Inf; Original = $Original; Provider = $Provider; Class = $Class; Version = $Version; Date = $Date
        Devices = ($devs -join '; '); InUse = [bool]$devs.Count; Name = $name
        Info = (@($Provider, $Class, ($Version + $(if ($dateText) { ", $dateText" } else { '' })), $Inf) | Where-Object { $_ }) -join '  ·  '
        Status = ''; StatusTone = 'Soft'; Folder = ''
    }
    if (-not $devs.Count) { $o.Status = 'not in use' }
    return $o
}

function Get-BackupRoot {
    $f = [string]$script:Settings.BackupRoot
    if ($f) { return $f }
    return (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'Driver Backup')
}

function Get-SafeName([string]$Name) {
    $n = ($Name -replace '[\\/:*?"<>|]', '-').Trim().TrimEnd('.')
    if (-not $n) { $n = 'driver' }
    if ($n.Length -gt 60) { $n = $n.Substring(0, 60).Trim() }
    return $n
}

function Get-ExcelText([string]$Text) {
    <# A CSV value Excel shows as typed (versions like 10.1 and dates stay text). #>
    if ($null -eq $Text) { return '' }
    if ($Text -match '^[\d\.\-/: ]+$' -or $Text -match '^[=+\-@]') { return '="' + $Text.Replace('"', '""') + '"' }
    return $Text
}

# ---------------------------------------------------------------------------
#  Running pnputil as administrator: one permission prompt, then a hidden
#  PowerShell does the work and writes what happened to a results file.
# ---------------------------------------------------------------------------
$script:Job = $null

function Start-ElevatedJob {
    <# $Steps: list of @{ Args = @(...); Label = '...' }. Calls $Then with the results (or $null if refused). #>
    param($Steps, [string]$Waiting, [scriptblock]$Then)
    $id = [Guid]::NewGuid().ToString('N').Substring(0, 8)
    $dir = Join-Path ([IO.Path]::GetTempPath()) "DriverBackup-$id"
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $stepsFile = Join-Path $dir 'steps.json'
    $resultFile = Join-Path $dir 'results.json'
    @($Steps) | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $stepsFile -Encoding UTF8
    $worker = @"
`$ErrorActionPreference = 'Continue'
`$steps = @(Get-Content -LiteralPath '$($stepsFile.Replace("'", "''"))' -Raw -Encoding UTF8 | ConvertFrom-Json | ForEach-Object { `$_ })
`$out = @()
foreach (`$s in `$steps) {
    if (`$s.MakeFolder) { New-Item -ItemType Directory -Path `$s.MakeFolder -Force | Out-Null }
    `$text = (& '$($script:PnpUtil)' @(`$s.Args) 2>&1 | Out-String)
    `$out += [pscustomobject]@{ Label = `$s.Label; Code = `$LASTEXITCODE; Text = `$text.Trim() }
}
`$out | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath '$($resultFile.Replace("'", "''"))' -Encoding UTF8
"@
    $workerFile = Join-Path $dir 'worker.ps1'
    Set-Content -LiteralPath $workerFile -Value $worker -Encoding UTF8
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    try {
        $proc = Start-Process -FilePath $ps -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', "`"$workerFile`"" -Verb RunAs -WindowStyle Hidden -PassThru
    } catch {
        Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
        Set-Status 'Nothing was done: Windows'' permission was not given.' 'Warn'
        & $Then $null
        return
    }
    Set-Busy $true $Waiting
    $script:Job = @{ Proc = $proc; Dir = $dir; Result = $resultFile; Then = $Then }
    $script:JobTimer.Start()
}

function Update-Job {
    $j = $script:Job
    if (-not $j -or -not $j.Proc.HasExited) { return }
    $script:JobTimer.Stop()
    $script:Job = $null
    Set-Busy $false
    $results = $null
    if (Test-Path -LiteralPath $j.Result) {
        # (Windows PowerShell hands back a JSON list as one item: ForEach-Object opens it out.)
        try { $results = @(Get-Content -LiteralPath $j.Result -Raw -Encoding UTF8 | ConvertFrom-Json | ForEach-Object { $_ }) } catch { Write-AppLog "The result file couldn't be read: $($_.Exception.Message)"; $results = $null }
    }
    Remove-Item -LiteralPath $j.Dir -Recurse -Force -ErrorAction SilentlyContinue
    Invoke-Safely { & $j.Then $results }
}

function Set-Busy([bool]$On, [string]$Text) {
    $ui = $script:UI
    $ui.Progress.Visibility = if ($On) { 'Visible' } else { 'Hidden' }
    $ui.Progress.IsIndeterminate = $On
    foreach ($b in 'BtnBackup', 'BtnRestore', 'BtnRefresh', 'BtnOpenOther', 'BtnChangeRoot', 'BtnDeleteBackup') { $ui[$b].IsEnabled = -not $On }
    if ($On -and $Text) { Set-Status $Text }
    if (-not $On) { Update-Buttons }
}

# ---------------------------------------------------------------------------
#  Backing up
# ---------------------------------------------------------------------------
function Start-Backup {
    $items = @($script:Drivers | Where-Object { $_.Use })
    if (-not $items.Count) { Set-Status 'Tick the drivers to back up first.' 'Warn'; return }
    $root = Get-BackupRoot
    try { New-Item -ItemType Directory -Path $root -Force -ErrorAction Stop | Out-Null }
    catch { [void](Show-AppMessage "The backup folder $root can't be used:`n`n$($_.Exception.Message)`n`nChoose another with Change... on the Backups tab."); return }
    $name = '{0} {1}' -f $env:COMPUTERNAME, (Get-Date).ToString('dd.MM.yy')
    $dest = Join-Path $root $name
    $i = 2
    while (Test-Path -LiteralPath $dest) { $dest = Join-Path $root "$name ($i)"; $i++ }
    $steps = @()
    $used = @{}
    foreach ($d in $items) {
        $folder = Get-SafeName ("{0} {1}" -f [IO.Path]::GetFileNameWithoutExtension($d.Original), $d.Inf.Replace('.inf', ''))
        while ($used.ContainsKey($folder)) { $folder += '_' }
        $used[$folder] = $true
        $d.Folder = $folder
        $target = Join-Path (Join-Path $dest 'drivers') $folder
        $steps += @{ Label = $d.Inf; MakeFolder = $target; Args = @('/export-driver', $d.Inf, $target) }
    }
    $script:BackupPlan = @{ Dest = $dest; Items = $items }
    Start-ElevatedJob $steps "Backing up $($items.Count) drivers to $dest ..." {
        param($Results)
        if ($null -eq $Results) { return }
        Complete-Backup $Results
    }
}

function Complete-Backup($Results) {
    $plan = $script:BackupPlan
    $codes = @{}
    foreach ($r in $Results) { $codes[[string]$r.Label] = $r }
    $ok = 0; $failed = @()
    $manifest = foreach ($d in $plan.Items) {
        $r = $codes[$d.Inf]
        $folder = Join-Path (Join-Path $plan.Dest 'drivers') $d.Folder
        $saved = $r -and $r.Code -eq 0 -and @(Get-ChildItem -LiteralPath $folder -Filter '*.inf' -ErrorAction SilentlyContinue).Count -gt 0
        if ($saved) { $ok++ } else {
            $failed += "$($d.Name): $(if ($r) { ($r.Text -split "`n" | Where-Object { $_.Trim() } | Select-Object -Last 1) } else { 'not run' })"
            Remove-Item -LiteralPath $folder -Recurse -Force -ErrorAction SilentlyContinue
        }
        [pscustomobject]@{
            Name = $d.Name; Devices = $d.Devices; Inf = $d.Inf; Original = $d.Original; Provider = $d.Provider; Class = $d.Class
            Version = $d.Version; Date = $(if ($d.Date) { ([datetime]$d.Date).ToString('yyyy-MM-dd') } else { '' }); Folder = "drivers\$($d.Folder)"; Saved = [bool]$saved
        }
    }
    if (-not $ok) {
        # Nothing was saved: no empty backup is left behind.
        Remove-Item -LiteralPath $plan.Dest -Recurse -Force -ErrorAction SilentlyContinue
        foreach ($f in $failed) { Write-AppLog "  not saved: $f" }
        [void](Show-AppMessage ("No drivers could be saved:`n`n" + (($failed | Select-Object -First 6) -join "`n")) 'Back up')
        Set-Status 'Nothing was backed up (see the log).' 'Warn'
        return
    }
    if (-not (Test-Path -LiteralPath $plan.Dest)) { New-Item -ItemType Directory -Path $plan.Dest -Force | Out-Null }
    [pscustomobject]@{ App = $script:AppName; Version = $script:AppVersion; Computer = $env:COMPUTERNAME; Windows = [Environment]::OSVersion.VersionString; Made = (Get-Date).ToString('yyyy-MM-dd HH:mm'); Drivers = @($manifest) } |
        ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $plan.Dest 'drivers.json') -Encoding UTF8
    $csv = @('Device,Provider,Kind,Version,Date,Driver file,Folder,Saved') + @($manifest | ForEach-Object {
        (@($_.Name, $_.Provider, $_.Class, (Get-ExcelText $_.Version), (Get-ExcelText $_.Date), $_.Original, $_.Folder, $(if ($_.Saved) { 'Yes' } else { 'No' })) |
            ForEach-Object { '"' + ([string]$_).Replace('"', '""') + '"' }) -join ','
    })
    [IO.File]::WriteAllLines((Join-Path $plan.Dest 'drivers.csv'), $csv, (New-Object Text.UTF8Encoding $true))
    $howto = @"
Driver backup of $env:COMPUTERNAME, made $((Get-Date).ToString('d MMMM yyyy HH:mm')) by $script:AppName $script:AppVersion.
$ok driver$(if ($ok -ne 1) { 's' }) saved, each in its own folder under "drivers".

TO RESTORE
With Driver Backup: start it, open the Backups tab (or Open another backup... and pick this folder), tick the drivers and press Restore ticked drivers.

Without Driver Backup, from an administrator PowerShell or Command Prompt:
    pnputil /add-driver "$($plan.Dest)\drivers\*.inf" /subdirs /install
(If this backup has been moved, for example to a USB stick, use its new place instead.)
Or in Device Manager: right-click the device, Update driver, Browse my computer, pick the "drivers" folder in here and tick "Include subfolders".
"@
    Set-Content -LiteralPath (Join-Path $plan.Dest 'How to restore.txt') -Value $howto -Encoding UTF8
    Write-AppLog "Backup to $($plan.Dest): $ok saved, $($failed.Count) failed"
    foreach ($f in $failed) { Write-AppLog "  not saved: $f" }
    Show-Backups (Split-Path -Leaf $plan.Dest)
    $msg = "Backed up $ok driver$(if ($ok -ne 1) { 's' }) to:`n$($plan.Dest)"
    if ($failed.Count) { $msg += "`n`n$($failed.Count) couldn't be saved:`n" + (($failed | Select-Object -First 6) -join "`n") + $(if ($failed.Count -gt 6) { "`n..." } else { '' }) }
    $open = Show-AppMessage $msg 'Back up' 'Open the folder' 'Close'
    if ($open) { Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$($plan.Dest)`"" }
    Set-Status "Backed up $ok driver$(if ($ok -ne 1) { 's' })$(if ($failed.Count) { ", $($failed.Count) not saved (see the log)" })." $(if ($failed.Count) { 'Warn' } else { 'Good' })
}

# ---------------------------------------------------------------------------
#  Backups: listing, comparing with this PC, restoring
# ---------------------------------------------------------------------------
function Read-Backup([string]$Folder) {
    $file = Join-Path $Folder 'drivers.json'
    if (-not (Test-Path -LiteralPath $file)) { return $null }
    try { $j = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json } catch { Write-AppLog "$file couldn't be read: $($_.Exception.Message)"; return $null }
    $drivers = @($j.Drivers | Where-Object { $_.Saved })
    $size = 0
    try { $size = (Get-ChildItem -LiteralPath (Join-Path $Folder 'drivers') -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum } catch { $size = 0 }   # size unknown: shown as 0
    return [pscustomobject]@{
        Path = $Folder; Name = Split-Path -Leaf $Folder; Computer = $j.Computer; Made = $j.Made; Drivers = $drivers
        Info = "$($j.Computer)  ·  $($drivers.Count) driver$(if ($drivers.Count -ne 1) { 's' })  ·  $([Math]::Round($size / 1MB, 1)) MB"
    }
}

function Show-Backups([string]$Select) {
    $ui = $script:UI
    $root = Get-BackupRoot
    $ui.TxtRoot.Text = $root
    $list = New-Object Collections.Generic.List[object]
    if (Test-Path -LiteralPath $root) {
        foreach ($d in Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue) {
            $b = Read-Backup $d.FullName
            if ($b) { $list.Add($b) }
        }
    }
    # Newest first, by when each was made (folder names are day.month.year).
    $sorted = @($list | Sort-Object Made -Descending)
    $list = New-Object Collections.Generic.List[object]
    foreach ($b in $sorted) { $list.Add($b) }
    foreach ($extra in @($script:OtherBackups)) { if (-not ($list | Where-Object { $_.Path -eq $extra.Path })) { $list.Insert(0, $extra) } }
    $ui.LstBackups.ItemsSource = $list
    $ui.TxtNoBackups.Visibility = if ($list.Count) { 'Collapsed' } else { 'Visible' }
    $pick = if ($Select) { $list | Where-Object { $_.Name -eq $Select -or $_.Path -eq $Select } | Select-Object -First 1 } else { $null }
    if (-not $pick -and $list.Count) { $pick = $list[0] }
    $ui.LstBackups.SelectedItem = $pick
    if (-not $pick) { Show-BackupDrivers $null }
}

function Show-BackupDrivers($Backup) {
    <# A backup's drivers, each compared with this PC; the ones it doesn't have, or has older, are ticked. #>
    $ui = $script:UI
    $script:Backup = $Backup
    if (-not $Backup) { $ui.LstRestore.ItemsSource = $null; $ui.TxtBackupHead.Text = 'Pick a backup on the left.'; Update-Buttons; return }
    $here = @{}
    # Windows can hold more than one version of the same driver: all of them are kept, and compared together.
    foreach ($d in $script:Drivers) {
        $k = ("$($d.Original)|$($d.Provider)").ToLowerInvariant()
        if (-not $here.ContainsKey($k)) { $here[$k] = New-Object Collections.Generic.List[object] }
        $here[$k].Add($d)
    }
    $rows = foreach ($b in $Backup.Drivers) {
        $hs = $here[("$($b.Original)|$($b.Provider)").ToLowerInvariant()]
        $status = 'Not on this PC: Restore installs it'; $tone = 'Accent'; $use = $true
        if ($hs) {
            $bv = Get-VersionValue $b.Version
            # The newest version this PC has decides (an older copy left in Windows doesn't count).
            $best = @($hs | Sort-Object { Get-VersionValue $_.Version } -Descending)[0]
            $cmp = $bv.CompareTo((Get-VersionValue $best.Version))
            if (@($hs | Where-Object { (Get-VersionValue $_.Version).CompareTo($bv) -eq 0 }).Count) { $status = 'Same version here: nothing to do'; $tone = 'Good'; $use = $false }
            elseif ($cmp -gt 0) { $status = "Older here ($($best.Version)): Restore updates it"; $tone = 'Warn' }
            else { $status = "Newer here ($($best.Version)): left as it is"; $tone = 'Soft'; $use = $false }
        }
        $date = ''
        if ($b.Date) { try { $date = ([datetime]::ParseExact($b.Date, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)).ToString('d MMM yyyy') } catch { $date = $b.Date <# an odd date: shown as saved #> } }
        [pscustomobject]@{
            Use = $use; Name = $b.Name; Status = $status; StatusBrush = (Get-Brush $tone); Folder = (Join-Path $Backup.Path $b.Folder)
            Info = (@($b.Provider, $b.Class, ($b.Version + $(if ($date) { ", $date" } else { '' })), $b.Original) | Where-Object { $_ }) -join '  ·  '
        }
    }
    $rows = @($rows | Sort-Object { -not $_.Use }, Name)
    $ui.LstRestore.ItemsSource = $rows
    $n = @($rows | Where-Object { $_.Use }).Count
    $ui.TxtBackupHead.Text = "$($Backup.Name)  ·  made $($Backup.Made) on $($Backup.Computer)  ·  $n of $($rows.Count) ticked to restore"
    Update-Buttons
}

function Start-Restore {
    $rows = @($script:UI.LstRestore.ItemsSource | Where-Object { $_.Use })
    if (-not $rows.Count) { Set-Status 'Tick the drivers to restore first.' 'Warn'; return }
    $missing = @($rows | Where-Object { -not (Test-Path -LiteralPath $_.Folder) })
    if ($missing.Count) { [void](Show-AppMessage "$($missing.Count) of the ticked drivers aren't in the backup folder any more (moved or deleted?). Untick them and try again."); return }
    if (-not (Show-AppMessage "Restore $($rows.Count) driver$(if ($rows.Count -ne 1) { 's' }) from $($script:Backup.Name)?`n`nWindows asks for permission, then each one is added and installed on any device that matches. Some need a restart before they're used." 'Restore' 'Restore' 'Cancel')) { return }
    $steps = @($rows | ForEach-Object { @{ Label = $_.Name; Args = @('/add-driver', (Join-Path $_.Folder '*.inf'), '/install') } })
    Start-ElevatedJob $steps "Restoring $($rows.Count) drivers ..." {
        param($Results)
        if ($null -eq $Results) { return }
        Complete-Restore $Results
    }
}

function Complete-Restore($Results) {
    $ok = 0; $restart = 0; $waiting = 0; $failed = @()
    foreach ($r in $Results) {
        switch ([int]$r.Code) {
            0 { $ok++ }
            3010 { $ok++; $restart++ }
            259 { $ok++; $waiting++ }   # added, but no device here needs it right now
            default { $failed += "$($r.Label): $(($r.Text -split "`n" | Where-Object { $_.Trim() } | Select-Object -Last 1))" }
        }
        Write-AppLog "Restore $($r.Label): code $($r.Code)"
    }
    $script:Drivers = Get-DriverPackages
    Show-Drivers
    Show-BackupDrivers $script:Backup
    $msg = "Restored $ok driver$(if ($ok -ne 1) { 's' })."
    if ($waiting) { $msg += "`n$(if ($waiting -eq 1) { 'One of them is' } else { "$waiting of them are" }) kept ready for when the device is plugged in." }
    if ($restart) { $msg += "`nRestart the PC to finish installing $(if ($restart -eq 1) { 'one of them' } else { "$restart of them" })." }
    if ($failed.Count) { $msg += "`n`n$($failed.Count) couldn't be restored:`n" + (($failed | Select-Object -First 6) -join "`n") }
    [void](Show-AppMessage $msg 'Restore')
    Set-Status ($msg -split "`n")[0] $(if ($failed.Count) { 'Warn' } else { 'Good' })
}

function Open-OtherBackup {
    $dlg = New-Object HomeTools.FolderDialog
    $dlg.Description = 'Pick a backup folder (the one with drivers.json in it)'
    if ($dlg.ShowDialog() -ne 'OK') { return }
    $b = Read-Backup $dlg.SelectedPath
    if (-not $b) { [void](Show-AppMessage "That folder isn't a Driver Backup backup (it has no drivers.json). Pick the folder named after the PC and the date."); return }
    $script:OtherBackups = @($script:OtherBackups) + $b
    $script:UI.TabBackups.IsChecked = $true
    Show-Backups $b.Path
}

function Set-BackupRoot {
    $dlg = New-Object HomeTools.FolderDialog
    $dlg.Description = 'Where should driver backups be kept? (A USB stick or NAS survives a fresh Windows.)'
    $dlg.SelectedPath = Get-BackupRoot
    if ($dlg.ShowDialog() -ne 'OK') { return }
    $script:Settings.BackupRoot = $dlg.SelectedPath
    Save-AppSetting
    Show-Backups
    Set-Status "Backups are now kept in $($dlg.SelectedPath)."
}

function Remove-Backup {
    $b = $script:Backup
    if (-not $b) { return }
    if (-not (Show-AppMessage "Delete the backup $($b.Name) ($($b.Drivers.Count) drivers)?`n`nIt goes to the Recycle Bin." 'Delete backup' 'Delete' 'Cancel')) { return }
    try { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($b.Path, 'OnlyErrorDialogs', 'SendToRecycleBin') }
    catch { [void](Show-AppMessage "It couldn't be deleted: $($_.Exception.Message)"); return }
    $script:OtherBackups = @($script:OtherBackups | Where-Object { $_.Path -ne $b.Path })
    Show-Backups
    Set-Status "Deleted $($b.Name). It's in the Recycle Bin."
}
#endregion DRIVERS

# ---------------------------------------------------------------------------
#  Main window
# ---------------------------------------------------------------------------
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1180" Height="760" MinWidth="900" MinHeight="560" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" FontSize="14" Background="{Page}" Foreground="{Ink}">
  <Window.Resources>
STYLES
    <Style x:Key="Tab" TargetType="RadioButton">
      <Setter Property="Foreground" Value="{Soft}"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Margin" Value="0,0,24,0"/><Setter Property="FontSize" Value="15"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <StackPanel Background="Transparent">
          <ContentPresenter Margin="2,0,2,8"/>
          <Border x:Name="U" Height="3" CornerRadius="2" Background="Transparent"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="{Ink}"/></Trigger>
          <Trigger Property="IsChecked" Value="True"><Setter Property="Foreground" Value="{Ink}"/><Setter Property="FontWeight" Value="SemiBold"/><Setter TargetName="U" Property="Background" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
  </Window.Resources>
  <DockPanel x:Name="Root">
    <Border DockPanel.Dock="Top" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,0,0,1" Padding="18,12,18,0">
      <DockPanel>
        <StackPanel DockPanel.Dock="Top" Orientation="Horizontal" Margin="0,0,0,12">
          <Image x:Name="ImgLogo" Width="34" Height="34" Margin="0,0,12,0" RenderOptions.BitmapScalingMode="HighQuality"/>
          <StackPanel VerticalAlignment="Center">
            <TextBlock Text="Driver Backup" FontSize="20" FontWeight="SemiBold"/>
            <TextBlock x:Name="TxtPc" Foreground="{Soft}" FontSize="12"/>
          </StackPanel>
        </StackPanel>
        <StackPanel Orientation="Horizontal">
          <RadioButton x:Name="TabPc" Style="{StaticResource Tab}" GroupName="T" Content="This PC" IsChecked="True"/>
          <RadioButton x:Name="TabBackups" Style="{StaticResource Tab}" GroupName="T" Content="Backups and restoring"/>
        </StackPanel>
      </DockPanel>
    </Border>
    <Border DockPanel.Dock="Bottom" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="18,10">
      <DockPanel VerticalAlignment="Center">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnLook" Style="{StaticResource Small}"/>
          <Button x:Name="BtnHelp" Content="Help" Style="{StaticResource Small}"/>
          <Button x:Name="BtnAbout" Content="About" Style="{StaticResource Small}" Margin="0"/>
        </StackPanel>
        <TextBlock x:Name="TxtStatus" VerticalAlignment="Center" TextWrapping="Wrap" Foreground="{Soft}" Margin="0,0,16,0"/>
      </DockPanel>
    </Border>
    <ProgressBar x:Name="Progress" DockPanel.Dock="Bottom" Height="3" Foreground="{Accent}" Background="{Line}" BorderThickness="0" Visibility="Hidden"/>
    <Grid Margin="16,14,16,14">
      <!-- This PC -->
      <DockPanel x:Name="PagePc">
        <DockPanel DockPanel.Dock="Top" Margin="0,0,0,10">
          <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
            <Button x:Name="BtnRefresh" Content="Look again" Style="{StaticResource Small}"/>
            <Button x:Name="BtnAll" Content="Tick all" Style="{StaticResource Small}"/>
            <Button x:Name="BtnNone" Content="Tick none" Style="{StaticResource Small}"/>
            <Button x:Name="BtnBackup" Content="Back up ticked drivers" Style="{StaticResource Accent}" Margin="6,0,0,0"/>
          </StackPanel>
          <StackPanel Orientation="Horizontal" HorizontalAlignment="Left" VerticalAlignment="Center">
            <Grid Width="260">
              <TextBox x:Name="TxtFind" Height="32" ToolTip="Find a driver by its device, maker, kind or file"/>
              <StackPanel x:Name="TxtFindHint" Orientation="Horizontal" Margin="11,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False">
                <TextBlock Text="&#xE721;" FontFamily="Segoe MDL2 Assets" FontSize="12" Foreground="{Soft}" VerticalAlignment="Center" Margin="0,1,8,0"/>
                <TextBlock Text="Find a driver" Foreground="{Soft}" VerticalAlignment="Center"/>
              </StackPanel>
            </Grid>
            <Button x:Name="BtnClearFind" Content="Clear" Style="{StaticResource Small}" Height="32" Margin="8,0,0,0" IsEnabled="False" ToolTip="Empty the find box"/>
          </StackPanel>
        </DockPanel>
        <TextBlock x:Name="TxtPcSummary" DockPanel.Dock="Top" Foreground="{Soft}" TextWrapping="Wrap" Margin="2,0,0,8"/>
        <Border Style="{StaticResource Card}" Padding="6">
          <ListBox x:Name="LstDrivers" BorderThickness="0" Background="Transparent" ScrollViewer.HorizontalScrollBarVisibility="Disabled"
                   VirtualizingPanel.IsVirtualizing="True" VirtualizingPanel.VirtualizationMode="Recycling">
            <ListBox.ItemTemplate><DataTemplate>
              <DockPanel>
                <CheckBox DockPanel.Dock="Left" IsChecked="{Binding Use}" VerticalAlignment="Top" Margin="0,2,12,0"/>
                <TextBlock DockPanel.Dock="Right" Text="{Binding Status}" Foreground="{Soft}" FontSize="12" VerticalAlignment="Top" Margin="12,3,4,0"/>
                <StackPanel>
                  <TextBlock Text="{Binding Name}" FontWeight="SemiBold" TextTrimming="CharacterEllipsis" ToolTip="{Binding Devices}"/>
                  <TextBlock Text="{Binding Info}" Foreground="{Soft}" FontSize="12" TextTrimming="CharacterEllipsis" Margin="0,2,0,0"/>
                </StackPanel>
              </DockPanel>
            </DataTemplate></ListBox.ItemTemplate>
          </ListBox>
        </Border>
      </DockPanel>

      <!-- Backups -->
      <Grid x:Name="PageBackups" Visibility="Collapsed">
        <Grid.ColumnDefinitions><ColumnDefinition Width="330"/><ColumnDefinition Width="14"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
        <Border Style="{StaticResource Card}">
          <DockPanel Margin="12">
            <TextBlock DockPanel.Dock="Top" Text="Backups" Style="{StaticResource Head}" Margin="4,2,0,4"/>
            <DockPanel DockPanel.Dock="Top" Margin="4,0,0,10">
              <Button x:Name="BtnChangeRoot" DockPanel.Dock="Right" Content="Change..." Style="{StaticResource Small}" Margin="8,0,0,0" ToolTip="Choose where backups are kept"/>
              <TextBlock x:Name="TxtRoot" Foreground="{Soft}" FontSize="12" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
            </DockPanel>
            <WrapPanel DockPanel.Dock="Bottom" Margin="0,8,0,0">
              <Button x:Name="BtnOpenOther" Content="Open another backup..." Style="{StaticResource Small}" Margin="0,0,6,6" ToolTip="A backup somewhere else, such as a USB stick"/>
              <Button x:Name="BtnOpenFolder" Content="Open folder" Style="{StaticResource Small}" Margin="0,0,6,6"/>
              <Button x:Name="BtnDeleteBackup" Content="Delete backup" Style="{StaticResource Small}" Margin="0,0,0,6"/>
            </WrapPanel>
            <Grid>
              <TextBlock x:Name="TxtNoBackups" Text="No backups here yet. Back up your drivers on the This PC tab, or open a backup from somewhere else." Foreground="{Soft}" TextWrapping="Wrap" Margin="6,8"/>
              <ListBox x:Name="LstBackups" BorderThickness="0" Background="Transparent" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
                <ListBox.ItemTemplate><DataTemplate>
                  <StackPanel>
                    <TextBlock Text="{Binding Name}" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                    <TextBlock Text="{Binding Info}" Foreground="{Soft}" FontSize="12" TextTrimming="CharacterEllipsis" Margin="0,2,0,0"/>
                  </StackPanel>
                </DataTemplate></ListBox.ItemTemplate>
              </ListBox>
            </Grid>
          </DockPanel>
        </Border>
        <DockPanel Grid.Column="2">
          <Border DockPanel.Dock="Bottom" Background="{Band}" CornerRadius="6" Padding="12,8" Margin="0,10,0,0">
            <WrapPanel>
              <TextBlock Text="Only ticked drivers are restored." FontWeight="SemiBold" Foreground="{Soft}" FontSize="12" Margin="0,2,18,2"/>
              <TextBlock FontSize="12" Margin="0,2,18,2"><Run Text="Blue" FontWeight="SemiBold" Foreground="{Accent}"/><Run Text="  missing here: installed" Foreground="{Soft}"/></TextBlock>
              <TextBlock FontSize="12" Margin="0,2,18,2"><Run Text="Amber" FontWeight="SemiBold" Foreground="{Warn}"/><Run Text="  older here: updated" Foreground="{Soft}"/></TextBlock>
              <TextBlock FontSize="12" Margin="0,2,18,2"><Run Text="Green" FontWeight="SemiBold" Foreground="{Good}"/><Run Text="  already the same: nothing to do" Foreground="{Soft}"/></TextBlock>
              <TextBlock FontSize="12" Margin="0,2,0,2"><Run Text="Grey" FontWeight="SemiBold" Foreground="{Soft}"/><Run Text="  newer here: never put back over it" Foreground="{Soft}"/></TextBlock>
            </WrapPanel>
          </Border>
          <DockPanel DockPanel.Dock="Top" Margin="0,0,0,10">
            <Button x:Name="BtnRestore" DockPanel.Dock="Right" Content="Restore ticked drivers" Style="{StaticResource Accent}" Margin="6,0,0,0"/>
            <TextBlock x:Name="TxtBackupHead" Foreground="{Soft}" TextWrapping="Wrap" VerticalAlignment="Center"/>
          </DockPanel>
          <Border Style="{StaticResource Card}" Padding="6">
            <ListBox x:Name="LstRestore" BorderThickness="0" Background="Transparent" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
              <ListBox.ItemTemplate><DataTemplate>
                <DockPanel>
                  <CheckBox DockPanel.Dock="Left" IsChecked="{Binding Use}" VerticalAlignment="Top" Margin="0,2,12,0"/>
                  <TextBlock DockPanel.Dock="Right" Text="{Binding Status}" Foreground="{Binding StatusBrush}" FontSize="12" FontWeight="SemiBold" VerticalAlignment="Top" Margin="12,3,4,0"/>
                  <StackPanel>
                    <TextBlock Text="{Binding Name}" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                    <TextBlock Text="{Binding Info}" Foreground="{Soft}" FontSize="12" TextTrimming="CharacterEllipsis" Margin="0,2,0,0"/>
                  </StackPanel>
                </DockPanel>
              </DataTemplate></ListBox.ItemTemplate>
            </ListBox>
          </Border>
        </DockPanel>
      </Grid>
    </Grid>
  </DockPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

$script:Drivers = @()
$script:Backup = $null
$script:OtherBackups = @()

function Set-Status([string]$Text, [string]$Tone = 'Soft') {
    $ui = $script:UI
    if (-not $ui) { return }
    $ui.TxtStatus.Text = $Text
    $ui.TxtStatus.Foreground = Get-Brush $Tone
}

function Invoke-Safely([scriptblock]$Action) {
    try { & $Action }
    catch {
        Write-AppLog "Error: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
        [void](Show-AppMessage "Something went wrong:`n`n$($_.Exception.Message)")
    }
}

function Show-Drivers {
    $ui = $script:UI
    $words = @($ui.TxtFind.Text.ToLowerInvariant() -split '\s+' | Where-Object { $_ })
    $shown = @($script:Drivers | Where-Object {
        $all = "$($_.Name) $($_.Devices) $($_.Provider) $($_.Class) $($_.Original) $($_.Inf)".ToLowerInvariant()
        $ok = $true
        foreach ($w in $words) { if (-not $all.Contains($w)) { $ok = $false; break } }
        $ok
    })
    $ui.LstDrivers.ItemsSource = $shown
    $inUse = @($script:Drivers | Where-Object { $_.InUse }).Count
    $ui.TxtPcSummary.Text = "$($script:Drivers.Count) drivers from other companies (not part of Windows), $inUse in use by a device." +
        $(if ($words.Count) { " $($shown.Count) match the search." } else { '' })
    Update-Buttons
}

function Update-Buttons {
    $ui = $script:UI
    if ($script:Job) { return }
    $n = @($script:Drivers | Where-Object { $_.Use }).Count
    $ui.BtnBackup.Content = if ($n) { "Back up $n ticked driver$(if ($n -ne 1) { 's' })" } else { 'Back up ticked drivers' }
    $ui.BtnBackup.IsEnabled = $n -gt 0
    $r = @($ui.LstRestore.ItemsSource | Where-Object { $_.Use }).Count
    $ui.BtnRestore.Content = if ($r) { "Restore $r ticked driver$(if ($r -ne 1) { 's' })" } else { 'Restore ticked drivers' }
    $ui.BtnRestore.IsEnabled = $r -gt 0
    $ui.BtnOpenFolder.IsEnabled = [bool]$script:Backup
    $ui.BtnDeleteBackup.IsEnabled = [bool]$script:Backup
}

# ---------------------------------------------------------------------------
#  Start
# ---------------------------------------------------------------------------
try {
    $window = New-XamlWindow $mainXaml
    $script:Window = $window
    $window.Title = "$script:AppName v$script:AppVersion"
    $area = [Windows.SystemParameters]::WorkArea
    $window.Width  = [Math]::Min($area.Width, [Math]::Max(1180, $area.Width * 0.7))
    $window.Height = [Math]::Min($area.Height, [Math]::Max(760, $area.Height * 0.8))
    $zoom = [Math]::Max(1.0, [Math]::Min(1.3, $area.Width / 1900.0))
    if ($zoom -gt 1.01) { $window.FindName('Root').LayoutTransform = New-Object Windows.Media.ScaleTransform $zoom, $zoom }
    $icon = Get-AssetImage 'Driver-Backup.ico'
    if ($icon) { $window.Icon = $icon }
    $ui = @{}
    foreach ($n in 'ImgLogo', 'TxtPc', 'TabPc', 'TabBackups', 'BtnLook', 'BtnHelp', 'BtnAbout', 'TxtStatus', 'Progress', 'PagePc', 'BtnRefresh', 'BtnAll', 'BtnNone',
                   'BtnBackup', 'TxtFind', 'TxtFindHint', 'BtnClearFind', 'TxtPcSummary', 'LstDrivers', 'PageBackups', 'BtnChangeRoot', 'TxtRoot', 'BtnOpenOther', 'BtnOpenFolder',
                   'BtnDeleteBackup', 'TxtNoBackups', 'LstBackups', 'BtnRestore', 'TxtBackupHead', 'LstRestore') { $ui[$n] = $window.FindName($n) }
    $script:UI = $ui
    $ui.ImgLogo.Source = Get-AssetImage 'Driver-Backup.png'
    $ui.TxtPc.Text = "$env:COMPUTERNAME  ·  $(try { (Get-CimInstance Win32_ComputerSystem -ErrorAction Stop | ForEach-Object { "$($_.Manufacturer) $($_.Model)".Trim() }) } catch { [Environment]::OSVersion.VersionString <# no make and model: the Windows version instead #> })"

    $script:JobTimer = New-Object Windows.Threading.DispatcherTimer
    $script:JobTimer.Interval = [TimeSpan]::FromMilliseconds(400)
    $script:JobTimer.Add_Tick({ Update-Job })

    $ui.TabPc.Add_Checked({ if ($script:UI) { $ui.PagePc.Visibility = 'Visible'; $ui.PageBackups.Visibility = 'Collapsed' } })
    $ui.TabBackups.Add_Checked({ if ($script:UI) { $ui.PagePc.Visibility = 'Collapsed'; $ui.PageBackups.Visibility = 'Visible'; Invoke-Safely { Show-Backups $(if ($script:Backup) { $script:Backup.Path }) } } })

    $setLook = { $ui.BtnLook.Content = switch ($script:Settings.Look) { 'Dark' { 'Look: Dark' } 'System' { 'Look: Auto' } default { 'Look: Light' } } }
    & $setLook
    $ui.BtnLook.ToolTip = 'Light, dark, or the same as Windows. Used the next time the app starts.'
    $ui.BtnLook.Add_Click({
        $script:Settings.Look = switch ($script:Settings.Look) { 'Light' { 'Dark' } 'Dark' { 'System' } default { 'Light' } }
        Save-AppSetting; & $setLook
        Set-Status 'Look saved. It is used the next time the app starts.'
    })
    $ui.BtnHelp.Add_Click({ Show-Help })
    $ui.BtnAbout.Add_Click({ Show-About -Owner $window })

    $ui.TxtFind.Add_TextChanged({ $ui.TxtFindHint.Visibility = if ($ui.TxtFind.Text) { 'Collapsed' } else { 'Visible' }; $ui.BtnClearFind.IsEnabled = [bool]$ui.TxtFind.Text; Show-Drivers })
    $ui.BtnClearFind.Add_Click({ $ui.TxtFind.Clear(); [void]$ui.TxtFind.Focus() })
    $ui.TxtFind.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'Escape' -and $ui.TxtFind.Text) { $e.Handled = $true; $ui.TxtFind.Clear() } })
    $ui.BtnRefresh.Add_Click({ Invoke-Safely { $window.Cursor = [Windows.Input.Cursors]::Wait; try { $script:Drivers = Get-DriverPackages; Show-Drivers; Set-Status 'Driver list read again.' } finally { $window.Cursor = $null } } })
    $ui.BtnAll.Add_Click({ foreach ($d in @($ui.LstDrivers.ItemsSource)) { $d.Use = $true }; $ui.LstDrivers.Items.Refresh(); Update-Buttons })
    $ui.BtnNone.Add_Click({ foreach ($d in @($ui.LstDrivers.ItemsSource)) { $d.Use = $false }; $ui.LstDrivers.Items.Refresh(); Update-Buttons })
    $ui.BtnBackup.Add_Click({ Invoke-Safely { Start-Backup } })
    # Ticking a box updates the counts on the buttons.
    $window.AddHandler([Windows.Controls.Primitives.ToggleButton]::ClickEvent, [Windows.RoutedEventHandler]{ param($s, $e) if ($e.OriginalSource -is [Windows.Controls.CheckBox]) { Update-Buttons } })

    $ui.LstBackups.Add_SelectionChanged({ Invoke-Safely { Show-BackupDrivers $ui.LstBackups.SelectedItem } })
    $ui.BtnChangeRoot.Add_Click({ Invoke-Safely { Set-BackupRoot } })
    $ui.BtnOpenOther.Add_Click({ Invoke-Safely { Open-OtherBackup } })
    $ui.BtnOpenFolder.Add_Click({ if ($script:Backup) { Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$($script:Backup.Path)`"" } })
    $ui.BtnDeleteBackup.Add_Click({ Invoke-Safely { Remove-Backup } })
    $ui.BtnRestore.Add_Click({ Invoke-Safely { Start-Restore } })

    $window.Add_ContentRendered({
        $window.Cursor = [Windows.Input.Cursors]::Wait
        try { $script:Drivers = Get-DriverPackages; Show-Drivers } catch { Write-AppLog "Reading drivers: $($_.Exception.Message)" } finally { $window.Cursor = $null }
        Set-Status 'Tick the drivers to keep (all are ticked) and press Back up. Restoring is on the Backups tab.'
    })
    $window.Add_Closing({ param($s, $e) if ($script:Job) { $e.Cancel = -not (Show-AppMessage 'A backup or restore is still running. Close anyway? (It carries on by itself.)' 'Close' 'Close' 'Keep open') } })
    Write-AppLog "Started v$script:AppVersion from $script:ProgramDir"
    [void]$window.ShowDialog()
} catch {
    $inner = $_.Exception.InnerException
    $where = if ($inner -and $inner.ErrorRecord) { $inner.ErrorRecord.InvocationInfo.PositionMessage + ' ' + $inner.ErrorRecord.ScriptStackTrace } else { $_.InvocationInfo.PositionMessage }
    Write-AppLog "Error: $($_.Exception.Message) $where"
    [void][Windows.MessageBox]::Show("$script:AppName couldn't start:`n`n$($_.Exception.Message)`n`nDetails are in $script:LogPath", $script:AppName, 'OK', 'Error')
    exit 1
}
