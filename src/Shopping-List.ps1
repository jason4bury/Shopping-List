<#
.SYNOPSIS
    Shopping List - Make a shopping list on the PC and take it to the shop on your phone.

.DESCRIPTION
    PowerShell/WPF tool for making shopping lists and getting them onto your phone.

    One or more named lists, items grouped by aisle in shop order, a quick-add box that remembers
    which aisle each item goes in (with a starter list of everyday UK groceries), ticks, usual items,
    undo, and three ways to get a list onto a phone, none of them paid, with no accounts:
      - a QR code that opens the list, with tick boxes, on a page on the phone (the list travels
        in the link after #, so it never reaches a server),
      - a phone page served from this PC on the home Wi-Fi, which keeps a copy on the phone for the
        shop and sends the ticks back when the phone is home again,
      - copy as text, and print.

    Project layout (house style):
        <project>\Source\               the git repo (this script is in Source\src\)
        <project>\Source\assets\        icon (.ico) and logo (.png)
        <project>\Source\tools\         Make-Icon.ps1 (not part of the release)
        <project>\Builds\               "Shopping List v<version>\" release folders, their zips and
                                        "Shopping List.lnk", made by Build.cmd (no exe)
    Settings, lists and item history: %APPDATA%\Shopping List

.NOTES
    Author:    Jason Rhodes
    Copyright: (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
    QR codes:  made by a small encoder in this script, after Project Nayuki's QR Code generator
               library (MIT licence, see THIRD-PARTY-NOTICES.md).
    Version:   see $script:AppVersion below and CHANGELOG.md
    Runs in Windows PowerShell 5.1 on an STA thread (WPF needs it).
#>

#Requires -Version 5.1

$ErrorActionPreference = 'Stop'

# The version lives here and in CHANGELOG.md; Build.cmd stops if they disagree.
# Two-digit minor: 1.00, 1.01 ... 1.10. The release folder is "Shopping List v<version>".
$script:AppName     = 'Shopping List'
$script:AppVersion  = '1.05'
$script:Description = 'PowerShell/WPF tool for making shopping lists and getting them onto your phone'
$script:Copyright   = 'Copyright (c) 2026 Jason Rhodes'
$script:RepoUrl     = 'https://github.com/jason4bury/Shopping-List'
$script:IsPrivate   = $false   # private tools keep their data in <project>\Data, inside the vault
$script:AppId       = 'jason4bury.Shopping-List'   # taskbar ID; the shortcut made by New-ShoppingListShortcut.ps1 uses the same one

# The app's one colour, fixed at build time (no colour setting in the app). Change it here only;
# the light and dark shades, the phone page and the .html copy all follow it.
# tools\Make-Icon.ps1 -Colour draws the icon to match.
$script:AccentColour = '#4F6FD0'   # Cornflower
if ($env:SL_PREVIEW_ACCENT -match '^#[0-9A-Fa-f]{6}$') { $script:AccentColour = $env:SL_PREVIEW_ACCENT }   # only for making colour previews
# (The phone list page, docs\phone\index.html, has the same colour written in it.)
$script:ListPageUrl = 'https://jason4bury.github.io/Shopping-List/phone/'   # docs\phone\ in the repo, on GitHub Pages
if ($env:SL_LIST_PAGE_URL -match '^(https?|file):///?') { $script:ListPageUrl = $env:SL_LIST_PAGE_URL }    # only for tests

$script:DefaultPort = 3075
$script:DefaultSections = @('Fruit & veg', 'Bakery', 'Meat & fish', 'Dairy & eggs', 'Chilled', 'Frozen', 'Food cupboard',
    'Drinks', 'Household', 'Toiletries & health', 'Baby', 'Pets', 'Other')
$script:AnyShop = 'Any shop'   # the shop every list starts with: all the aisles, in the order set in Settings

# ---------------------------------------------------------------------------
#  Where is everything? No exe: this script runs from Source\src\ (while
#  developing) or from a release folder, Builds\Shopping List v<version>\ (or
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
function Find-Beside([string]$Name) {
    <# A folder beside the script (release folder) or one up from it (Source\src while developing). #>
    $hit = @((Join-Path $script:ProgramDir $Name), (Join-Path (Split-Path -Parent $script:ProgramDir) $Name)) |
        Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if ($hit) { return $hit }
    return (Join-Path $script:ProgramDir $Name)
}
$script:AssetsDir = Find-Beside 'assets'

function Get-DataDir {
    <# Public tools: %APPDATA%\<App Name>. Never inside Source\ (keeps personal data out of git) or a
       release folder (each version has its own). SL_DATA_DIR overrides it (for tests). #>
    if ($env:SL_DATA_DIR) { return $env:SL_DATA_DIR }
    if (-not $script:IsPrivate) { return (Join-Path $env:APPDATA $script:AppName) }
    $up = Split-Path -Parent $script:ProgramDir
    if (@('Source', 'Builds') -contains (Split-Path -Leaf $up)) { return (Join-Path (Split-Path -Parent $up) 'Data') }
    return (Join-Path $script:ProgramDir 'Data')
}
$script:DataDir      = Get-DataDir
$script:SettingsPath = Join-Path $script:DataDir 'settings.json'
$script:ListsPath    = Join-Path $script:DataDir 'lists.json'
$script:HistoryPath  = Join-Path $script:DataDir 'history.json'
$script:LogPath      = Join-Path $script:DataDir "$($script:AppName).log"
if (-not (Test-Path -LiteralPath $script:DataDir)) { New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null }

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml, System.Windows.Forms

# ---------------------------------------------------------------------------
#  Small helpers
# ---------------------------------------------------------------------------
function Write-AppLog {
    param([string]$Message)
    try { Add-Content -LiteralPath $script:LogPath -Value ('{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message) -Encoding UTF8 }
    catch { Write-Verbose "Couldn't write the log: $($_.Exception.Message)" }
}

function Get-AssetImage {
    <# A frozen image for a WPF Image or window Icon, or $null if the asset is missing. #>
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

function Write-TextSafely {
    <# Writes a file in one go: to a .tmp beside it, then swapped in, so a crash can't leave half a file. #>
    param([Parameter(Mandatory)][string]$Path, [AllowEmptyString()][string]$Text, [switch]$Bom)
    $tmp = "$Path.tmp"
    [IO.File]::WriteAllText($tmp, $Text, (New-Object Text.UTF8Encoding($Bom.IsPresent)))
    if (Test-Path -LiteralPath $Path) { [IO.File]::Replace($tmp, $Path, [NullString]::Value) }
    else { [IO.File]::Move($tmp, $Path) }
}

function Get-AppSetting {
    <# Settings from settings.json in the data folder, with the defaults for anything unset. #>
    $s = [ordered]@{
        Look         = 'System'   # Light, Dark or System (the same as Windows)
        Window       = ''         # where the window was last: left,top,width,height,maximised
        WindowSize   = ''         # '2' once a size saved before v1.02 has been grown to the new default
        CurrentList  = ''         # the list picked last
        Sections     = [string[]]$script:DefaultSections   # every aisle, in Any shop's order
        Shops        = @()        # shops with a walk-round of their own: Name, and Aisles (Aisle, Label) in order
        Port         = "$script:DefaultPort"
        ShareOnStart = 'False'    # start the phone page when the app opens
        PhoneIp      = ''         # the address picked for the phone page ('' = the best guess)
        SkipTicked   = 'True'     # leave ticked items out of the QR code, text and print
        SendPage     = 'Qr'       # the Send to phone page picked last
    }
    $shops = @()
    if (Test-Path -LiteralPath $script:SettingsPath) {
        try {
            $j = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) {
                if (-not $s.Contains($p.Name)) { continue }
                if ($p.Name -eq 'Shops') { $shops = @($p.Value) }
                elseif ($p.Name -eq 'Sections') {
                    $list = [string[]]@(@($p.Value) | Where-Object { "$_".Trim() } | ForEach-Object { "$_".Trim() } | Select-Object -Unique)
                    if ($list.Count) { $s.Sections = $list }
                } else { $s[$p.Name] = [string]$p.Value }
            }
        } catch { Write-AppLog "settings.json couldn't be read: $($_.Exception.Message)" }
    }
    if ($s.Sections -notcontains 'Other') { $s.Sections = [string[]](@($s.Sections) + 'Other') }
    $s.Shops = @(Repair-ShopList $shops $s.Sections)
    return $s
}

function Repair-ShopList {
    <# Shops as saved, tidied: each name once, only aisles that exist (each once), and Other always
       there (at the end if it was missing). A label the same as the aisle's own name is dropped. #>
    param([object[]]$Shops, [string[]]$Sections)
    $out = New-Object Collections.ArrayList
    foreach ($sh in @($Shops)) {
        if (-not $sh) { continue }
        $name = "$($sh.Name)".Trim()
        if (-not $name -or $name -eq $script:AnyShop -or ($out | Where-Object { $_.Name -eq $name })) { continue }
        $aisles = New-Object Collections.ArrayList
        $seen = @{}
        foreach ($e in @($sh.Aisles)) {
            if (-not $e) { continue }
            $a = "$($e.Aisle)".Trim()
            $real = $Sections | Where-Object { $_ -eq $a } | Select-Object -First 1
            if (-not $real -or $seen.ContainsKey($real)) { continue }
            $seen[$real] = $true
            $label = "$($e.Label)".Trim()
            if ($label -eq $real) { $label = '' }
            [void]$aisles.Add([pscustomobject]@{ Aisle = $real; Label = $label })
        }
        if (-not $seen.ContainsKey('Other')) { [void]$aisles.Add([pscustomobject]@{ Aisle = 'Other'; Label = '' }) }
        [void]$out.Add([pscustomobject]@{ Name = $name; Aisles = $aisles })
    }
    return @($out)
}

function Save-AppSetting {
    try { Write-TextSafely $script:SettingsPath (ConvertTo-Json -InputObject ([pscustomobject]$script:Settings) -Depth 6) }
    catch { Write-AppLog "settings.json couldn't be saved: $($_.Exception.Message)" }
}

# ---------------------------------------------------------------------------
#  Look: Light, Dark or System (follow Windows, the default), used from the next start.
#  The colour is $script:AccentColour at the top; there is no colour setting.
# ---------------------------------------------------------------------------
$script:Settings = Get-AppSetting
function Test-DarkLook {
    switch ($script:Settings.Look) {
        'Dark' { return $true }
        'Light' { return $false }
        default {
            try { return ([int](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0) }
            catch { return $false }  # no theme setting in the registry: use the light look
        }
    }
}
$script:Dark = Test-DarkLook
if ($env:SL_LOOK -in 'Light', 'Dark') { $script:Dark = ($env:SL_LOOK -eq 'Dark') }   # only for screenshots and tests
function Get-Mix([string]$A, [string]$B, [double]$Part) {
    <# Colour A mixed with colour B: Part 0 is all B, 1 is all A. #>
    $ca = [Windows.Media.ColorConverter]::ConvertFromString($A); $cb = [Windows.Media.ColorConverter]::ConvertFromString($B)
    $m = { param($x, $y) [byte][Math]::Round($x * $Part + $y * (1 - $Part)) }
    return '#{0:X2}{1:X2}{2:X2}' -f (& $m $ca.R $cb.R), (& $m $ca.G $cb.G), (& $m $ca.B $cb.B)
}
$tint = if ($script:Dark) {
    @{ Accent = (Get-Mix $script:AccentColour '#FFFFFF' 0.55); Select = (Get-Mix $script:AccentColour '#121418' 0.45); Hover = (Get-Mix $script:AccentColour '#121418' 0.22); Band = (Get-Mix $script:AccentColour '#121418' 0.16) }
} else {
    @{ Accent = $script:AccentColour; Select = (Get-Mix $script:AccentColour '#FFFFFF' 0.16); Hover = (Get-Mix $script:AccentColour '#FFFFFF' 0.07); Band = (Get-Mix $script:AccentColour '#FFFFFF' 0.10) }
}
$script:Palette = if ($script:Dark) {
    @{ Page = '#121418'; Card = '#1A1D23'; Line = '#2C313A'; ScrollThumb = '#2C313A'; Ink = '#E6E9EF'; Soft = '#9AA2B1'; AccentInk = '#FFFFFF'
       Field = '#101216'; Good = '#4CC38A'; Warn = '#E8A93E'; Bad = '#F07178'; Gold = '#F2B33D' }
} else {
    @{ Page = '#F4F5F8'; Card = '#FFFFFF'; Line = '#D9DCE4'; ScrollThumb = '#868C99'; Ink = '#1B1F27'; Soft = '#5A6170'; AccentInk = '#FFFFFF'
       Field = '#FFFFFF'; Good = '#1E8A57'; Warn = '#9A5B00'; Bad = '#B3261E'; Gold = '#B7791F' }
}
foreach ($k in $tint.Keys) { $script:Palette[$k] = $tint[$k] }
$script:Palette['Fill'] = $script:AccentColour   # buttons and ticks: the full colour in both looks, so white text on it stays readable
$script:BrushConv = New-Object Windows.Media.BrushConverter
function Get-Brush([string]$Key) { return $script:BrushConv.ConvertFromString($script:Palette[$Key]) }

function Set-TitleBar([Windows.Window]$Window) {
    <# A dark title bar in the dark look (Windows 10 20H1 and later; older Windows ignores it). #>
    if (-not $script:Dark) { return }
    try {
        if (-not ('SlDwm' -as [type])) { Add-Type -Namespace '' -Name 'SlDwm' -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);' }
        $h = (New-Object Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
        $on = 1; [void][SlDwm]::DwmSetWindowAttribute($h, 20, [ref]$on, 4)
    } catch { Write-Verbose 'no dark title bar' }
}

function Expand-Xaml([string]$Xaml) {
    <# Puts the look's colours into a window's XAML ({Page}, {Ink} ...) and the shared styles in place of STYLES. #>
    $Xaml = $Xaml.Replace('STYLES', $script:Styles)
    foreach ($k in $script:Palette.Keys) { $Xaml = $Xaml.Replace("{$k}", $script:Palette[$k]) }
    return $Xaml
}

function New-XamlWindow {
    param([Parameter(Mandatory)][string]$Xaml, [Windows.Window]$Owner)
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml](Expand-Xaml $Xaml))))
    if ($Owner) { $w.Owner = $Owner; $w.Icon = $Owner.Icon }
    elseif ($script:AppIcon) { $w.Icon = $script:AppIcon }
    $w.Add_SourceInitialized({ Set-TitleBar $this })
    return $w
}
$script:AppIcon = Get-AssetImage 'Shopping-List.ico'

# Shared styles: rounded buttons (normal and accent), slim scroll bars (as the Home Launcher's), text
# boxes, tick boxes, round choice buttons, drop-down lists, list rows and menus.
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
      <Setter Property="Background" Value="{Fill}"/><Setter Property="Foreground" Value="{AccentInk}"/><Setter Property="BorderBrush" Value="{Fill}"/><Setter Property="FontWeight" Value="SemiBold"/>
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
    <Style x:Key="Icon" TargetType="Button">
      <Setter Property="Foreground" Value="{Soft}"/><Setter Property="Width" Value="30"/><Setter Property="Height" Value="30"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontFamily" Value="Segoe MDL2 Assets"/><Setter Property="FontSize" Value="13"/><Setter Property="Focusable" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="Transparent" CornerRadius="6"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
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
      <Setter Property="SelectionBrush" Value="{Accent}"/>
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
            <Setter TargetName="Box" Property="Background" Value="{Fill}"/><Setter TargetName="Box" Property="BorderBrush" Value="{Fill}"/>
            <Setter TargetName="Tick" Property="Visibility" Value="Visible"/>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ItemTick" TargetType="CheckBox">
      <Setter Property="Cursor" Value="Hand"/><Setter Property="Focusable" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <Border x:Name="Box" Width="24" Height="24" CornerRadius="6" Background="{Field}" BorderBrush="{Line}" BorderThickness="1.5">
          <TextBlock x:Name="Tick" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="14" Foreground="{AccentInk}" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Box" Property="Background" Value="{Fill}"/><Setter TargetName="Box" Property="BorderBrush" Value="{Fill}"/>
            <Setter TargetName="Tick" Property="Visibility" Value="Visible"/>
          </Trigger>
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
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Height" Value="34"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox">
        <Grid>
          <ToggleButton Style="{StaticResource ComboToggle}" Focusable="False" ClickMode="Press"
                        IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"/>
          <ContentPresenter Content="{TemplateBinding SelectionBoxItem}" Margin="10,0,32,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          <Popup IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
            <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4" Margin="0,4,0,0"
                    MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
              <ScrollViewer MaxHeight="420" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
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
      <Setter Property="Padding" Value="0"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,6" CornerRadius="6" Margin="0,0,0,2"><ContentPresenter/></Border>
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
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="8"/>
    </Style>
    <Style TargetType="RadioButton">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,8,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Ring" Width="18" Height="18" CornerRadius="9" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <Ellipse x:Name="Dot" Width="8" Height="8" Fill="{AccentInk}" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Ring" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Ring" Property="Background" Value="{Fill}"/><Setter TargetName="Ring" Property="BorderBrush" Value="{Fill}"/>
            <Setter TargetName="Dot" Property="Visibility" Value="Visible"/>
          </Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Section" TargetType="TextBlock">
      <Setter Property="FontSize" Value="13"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Foreground" Value="{Accent}"/><Setter Property="Margin" Value="0,18,0,6"/>
    </Style>
    <Style x:Key="Hint" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{Soft}"/><Setter Property="FontSize" Value="12"/><Setter Property="TextWrapping" Value="Wrap"/>
    </Style>
'@

#region MESSAGES
# ---------------------------------------------------------------------------
#  Messages and questions in the app's own look (not Windows' grey MessageBox)
# ---------------------------------------------------------------------------
$script:MessageXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="Height" Width="480" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock x:Name="MsgText" TextWrapping="Wrap" LineHeight="21"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="MsgYes" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
      <Button x:Name="MsgNo" MinWidth="84" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@

function Show-AppMessage {
    <# A message, or a question (with -NoText: $true for the first button). #>
    param([Parameter(Mandatory)][string]$Text, [string]$Title = $script:AppName, [string]$YesText = 'OK', [string]$NoText,
          [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    if (-not $Owner) { $w.WindowStartupLocation = 'CenterScreen' }
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText
    if ($NoText) { $no.Content = $NoText } else { $no.Visibility = 'Collapsed'; $yes.Margin = '0'; $yes.IsCancel = $true }
    $script:MsgAnswer = $false
    $yes.Add_Click({ $script:MsgAnswer = $true; [Windows.Window]::GetWindow($this).Close() })
    $no.Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
    return $script:MsgAnswer
}

$script:AskXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="Height" Width="460" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock x:Name="AskText" TextWrapping="Wrap" Margin="0,0,0,8"/>
    <DockPanel>
      <Button x:Name="AskClear" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="8,0,0,0"/>
      <TextBox x:Name="AskBox" Height="34" MaxLength="60"/>
    </DockPanel>
    <TextBlock x:Name="AskError" Foreground="{Bad}" TextWrapping="Wrap" Margin="0,8,0,0" Visibility="Collapsed"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="AskOk" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
      <Button x:Name="AskCancel" Content="Cancel" MinWidth="84" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@

function Read-AppText {
    <# Asks for a name in the app's own look. -Check returns an error message for a bad answer, or nothing.
       Returns the trimmed text, or $null for Cancel. #>
    param([string]$Title, [string]$Prompt, [string]$Value = '', [string]$OkText = 'OK', [scriptblock]$Check, [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:AskXaml $Owner
    $w.Title = $Title
    $w.FindName('AskText').Text = $Prompt
    $box = $w.FindName('AskBox')
    $box.Text = $Value; $box.SelectAll()
    $w.FindName('AskOk').Content = $OkText
    $script:AskAnswer = $null
    $script:AskCheck = $Check
    $w.FindName('AskClear').Add_Click({ $b = [Windows.Window]::GetWindow($this).FindName('AskBox'); $b.Clear(); [void]$b.Focus() })
    $w.FindName('AskOk').Add_Click({
            $win = [Windows.Window]::GetWindow($this)
            $t = $win.FindName('AskBox').Text.Trim()
            $problem = if (-not $t) { 'Type something first.' } elseif ($script:AskCheck) { & $script:AskCheck $t } else { $null }
            if ($problem) { $e2 = $win.FindName('AskError'); $e2.Text = $problem; $e2.Visibility = 'Visible'; return }
            $script:AskAnswer = $t
            $win.Close()
        })
    $w.FindName('AskCancel').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    $w.Add_ContentRendered({ [void]$this.FindName('AskBox').Focus() })
    [void]$w.ShowDialog()
    return $script:AskAnswer
}
#endregion MESSAGES

$script:QrCredit = 'QR codes are made on this PC by a small encoder after Project Nayuki''s QR Code generator library (MIT licence, see THIRD-PARTY-NOTICES.md). Nothing is sent to a QR web site.'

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
  <StackPanel Margin="22" MaxWidth="480">
    <StackPanel Orientation="Horizontal">
      <Image x:Name="AboutLogo" Width="64" Height="64" Margin="0,0,16,0" RenderOptions.BitmapScalingMode="HighQuality"/>
      <StackPanel VerticalAlignment="Center">
        <TextBlock x:Name="AboutName" FontSize="20" FontWeight="SemiBold" TextWrapping="Wrap"/>
        <TextBlock x:Name="AboutVersion" Foreground="{Soft}"/>
      </StackPanel>
    </StackPanel>
    <TextBlock x:Name="AboutDescription" TextWrapping="Wrap" Margin="0,14,0,0"/>
    <TextBlock x:Name="AboutList" TextWrapping="Wrap" Margin="0,10,0,0" Foreground="{Soft}"/>
    <TextBlock x:Name="AboutData" TextWrapping="Wrap" Margin="0,10,0,0" Foreground="{Soft}"/>
    <TextBlock Margin="0,10,0,0"><Hyperlink x:Name="AboutRepo" Foreground="{Accent}"><Run x:Name="AboutRepoText"/></Hyperlink></TextBlock>
    <TextBlock x:Name="AboutCopyright" Margin="0,4,0,0" Foreground="{Soft}"/>
    <Button x:Name="AboutClose" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,16,0,0" IsDefault="True" IsCancel="True"/>
  </StackPanel>
</Window>
'@

function Show-About {
    param([Windows.Window]$Owner)
    $w = New-XamlWindow $script:AboutXaml $Owner
    $w.Title = "About $script:AppName"
    $w.FindName('AboutLogo').Source       = Get-AssetImage 'Shopping-List.png'
    $w.FindName('AboutName').Text         = $script:AppName
    $w.FindName('AboutVersion').Text      = "Version $script:AppVersion"
    $w.FindName('AboutDescription').Text  = $script:Description
    $w.FindName('AboutList').Text         = $script:QrCredit
    $w.FindName('AboutData').Text         = "Your lists and settings: $script:DataDir"
    $w.FindName('AboutRepoText').Text     = $script:RepoUrl
    $w.FindName('AboutRepo').NavigateUri  = [Uri]$script:RepoUrl
    $w.FindName('AboutRepo').Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
    $w.FindName('AboutCopyright').Text    = "$script:Copyright  " + [char]0x00B7 + '  MIT licence'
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
Shopping List keeps your shopping lists on the PC, sorted into aisles in the order you walk round a shop, and gets them onto your phone to use in the shop. Nothing is paid for, there are no accounts, and your lists are never sent to anyone else's computer (the phone page for the QR code comes from the app's GitHub site, but the list itself travels inside the link and stays between your PC and your phone).
## Lists
Pick a list at the top right, or make more with New (for example Weekly shop, Aldi, Christmas). Rename changes the name; Delete removes the list after asking. You always keep at least one list.
## Adding items
Type an item in the box at the top and press Enter (or click Add). Shopping List remembers the aisle of everything you add, so milk goes to Dairy & eggs by itself, and it knows hundreds of everyday items before you start. As you type, items you've had before are listed under the box: use the up and down arrows and Enter, or click one. Clear empties the box.
- How many: type 2 x milk, milk x 2, or 2 milk.
- A note: put it in brackets, such as milk (semi-skimmed).
- The aisle: the box beside it says Auto, which picks the aisle for you; the line under the box shows where it'll go. Pick an aisle there to put the item somewhere else; it's remembered for next time.
If the item is already on the list, it isn't added twice: a new amount replaces the old one, and a ticked item comes back unticked.

=== Using the list
## Ticking off
- Click the box beside an item to tick it. Ticked items are crossed out and move to the bottom of their aisle.
- Clear ticked takes them off the list; Untick all starts the list again.
- Undo (Ctrl+Z) puts back what was last taken off.
- Double-click an item, or right-click it, to change its name, amount, note or aisle. Tick One of my usual items there to make it one of your usuals.
## Usual items
- Click the star beside an item to make it one of your usuals (things you buy most weeks). Your usuals are listed on the right.
- Add my usuals puts all of them on the list that aren't on it already; the button beside each one adds just that one.
- Click its star again to stop it being a usual.
- Add from another list copies items from one of your other lists onto this one: tick the ones you want and click Add the ticked items.

=== On your phone
## Getting it onto your phone
Click Send to phone. There are three ways, and you can use whichever suits you.
## A QR code that opens your list
Scan the code with your phone's camera and tap the link that appears. The list's name and its shop are written above the code, and the page on the phone shows them too. Your list opens in the phone's web browser on a Shopping List page, sorted by aisle with big tick boxes.
- It works anywhere with signal, not just at home, and the PC doesn't need to be on.
- The list is inside the link, after the # sign: phones never send that part to the web site, so the list goes from your screen to your phone and nowhere else.
- Ticks are kept on the phone. The page remembers your last ten lists, so it opens again in the shop even with no signal, and if you add it to your home screen it opens the last list you scanned.
- Each time you change the list on the PC, scan the new code. Copy link copies the link instead, to send to your phone another way.
- A very long list is split into two or more codes (1 of 2, 2 of 2): open each one. Previous and Next move between the codes. Leave out ticked items is on to start with.
## A phone page on your home Wi-Fi
Click Start sharing, then scan the QR code with your phone's camera (the phone must be on the same Wi-Fi as the PC). Your list opens in the phone's web browser, with big tick boxes, sorted by aisle.
- The page keeps a copy on the phone, so keep it open in the browser and it still works in the shop with no signal.
- Your ticks are kept on the phone and go back to the PC when you're home again (with Shopping List open and sharing on), and anything you add on the PC shows up on the phone while it's on the Wi-Fi.
- Copy address copies the page's address, to type into the phone instead of scanning. Stop sharing turns the page off.
- While sharing is on, a strip under the top of the window says so: Show the QR code opens the code again, and Stop sharing turns it off.
The first time you start sharing, Windows may ask whether to let Windows PowerShell use the network: allow it on Private networks (your home network) only. The page is only there while sharing is on, only to phones and computers on your home network, and it holds nothing but the list. The port (3075 to start with) can be changed in Settings. If the phone can't open the page, check it's on the home Wi-Fi (not mobile data), and that the PC's network is set to Private in Windows' network settings.
If the browser on the phone forgets the page while you're out (some do after a while), use one of the other ways as well.
## Copy or print
- Copy as text puts the list on the clipboard, to paste into a message or a notes app.
- Print prints it in two columns, sorted by aisle, with a box beside each item.

=== Aisles and shops
## Aisles
The aisles start as Fruit & veg, Bakery, Meat & fish, Dairy & eggs, Chilled, Frozen, Food cupboard, Drinks, Household, Toiletries & health, Baby, Pets and Other. In Settings (with Any shop picked) you can move them into the order you usually walk round, rename them, add your own and remove ones you don't use (their items go to Other). A new aisle is added to every shop.
## A walk-round for each shop
Every shop is laid out differently, so each one can have its own order. In Settings, click Add a shop and give it a name (for example Tesco, or Aldi on the high street). It starts with all the aisles in your usual order: pick an aisle and use Move up and Move down until they're in the order you walk round that shop.
Then pick the shop in the Shop box above a list. Each list remembers its shop (Weekly shop at Tesco, say), and you can change it for one trip: the list sorts itself straight away. The QR code, the phone page, Copy as text and Print all follow the same order.
## A shop can also
- call an aisle something else: pick it and click Rename (type its own name to go back);
- put two aisles together: give them the same name, such as Fridges for Dairy & eggs and Chilled;
- leave out aisles it hasn't got: Remove takes one out of that shop only, and its items show under Other there. The aisles a shop hasn't got are listed in grey below its own: pick one and click Add an aisle to put it back;
- copy another shop's order with Copy from, or Any shop's with Start again.
Every item keeps the same aisle at every shop, so you only ever sort it once. Any shop is your usual order, with every aisle; it's what a list uses until you pick a shop, and what lists go back to if their shop is removed.

=== More
## Settings
Settings has the look (Light, Dark or the same as Windows, which is the start setting, used from the next start), your shops and their aisles, the phone page's port and whether sharing starts when Shopping List opens, and Forget them, which forgets the items you've typed (your usuals are kept). Settings stays open after Save; Close shuts it.
## Keyboard
- Enter adds what's in the box.
- Up and down choose from the suggestions; Esc closes them or empties the box.
- Ctrl+Z undoes the last remove.
- Ctrl+P prints.
- F1 opens this help.
## Where your lists are kept
Your lists, the items you've typed and your settings are kept on this PC in %APPDATA%\Shopping List\ (lists.json, history.json and settings.json). About shows the full path. A copy of lists.json from the start of each day is kept as lists.json.bak.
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
'@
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

#region HELPERS-CS
# ---------------------------------------------------------------------------
#  QR codes and the phone page's little web server, in C# (compiled when the app starts).
# ---------------------------------------------------------------------------
$script:HelperCode = @'
using System;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Threading;
using System.Windows.Threading;

namespace ShoppingListApp
{
    // A small QR code encoder (byte mode, error correction L or M, versions 1-40, automatic mask).
    // Written for Shopping List after the structure of Project Nayuki's QR Code generator library
    // (MIT licence, see THIRD-PARTY-NOTICES.md). Works offline; nothing is sent anywhere.
    public static class Qr
    {
        static readonly int[] EccL = { -1, 7, 10, 15, 20, 26, 18, 20, 24, 30, 18, 20, 24, 26, 30, 22, 24, 28, 30, 28, 28, 28, 28, 30, 30, 26, 28, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30 };
        static readonly int[] EccM = { -1, 10, 16, 26, 18, 24, 16, 18, 22, 22, 26, 30, 22, 22, 24, 24, 28, 28, 26, 26, 26, 26, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28 };
        static readonly int[] BlkL = { -1, 1, 1, 1, 1, 1, 2, 2, 2, 2, 4, 4, 4, 4, 4, 6, 6, 6, 6, 7, 8, 8, 9, 9, 10, 12, 12, 12, 13, 14, 15, 16, 17, 18, 19, 19, 20, 21, 22, 24, 25 };
        static readonly int[] BlkM = { -1, 1, 1, 1, 2, 2, 4, 4, 4, 5, 5, 5, 8, 9, 9, 10, 10, 11, 13, 14, 16, 17, 17, 18, 20, 21, 23, 25, 26, 28, 29, 31, 33, 35, 37, 38, 40, 43, 45, 47, 49 };

        public static int RawModules(int ver)
        {
            int r = (16 * ver + 128) * ver + 64;
            if (ver >= 2)
            {
                int n = ver / 7 + 2;
                r -= (25 * n - 10) * n - 55;
                if (ver >= 7) r -= 36;
            }
            return r;
        }

        static int EccPerBlock(int ver, bool m) { return m ? EccM[ver] : EccL[ver]; }
        static int Blocks(int ver, bool m) { return m ? BlkM[ver] : BlkL[ver]; }
        public static int DataCodewords(int ver, bool m) { return RawModules(ver) / 8 - EccPerBlock(ver, m) * Blocks(ver, m); }

        // How many bytes fit in one code of this version (byte mode).
        public static int Capacity(int ver, bool m)
        {
            int bits = DataCodewords(ver, m) * 8 - 4 - (ver < 10 ? 8 : 16);
            return bits / 8;
        }

        public static int VersionFor(int length, bool m, int maxVersion)
        {
            for (int v = 1; v <= Math.Min(40, maxVersion); v++) if (Capacity(v, m) >= length) return v;
            return -1;
        }

        // The code for the bytes, as [y, x] (true = dark), or null if they don't fit by maxVersion.
        public static bool[,] Encode(byte[] data, bool levelM, int maxVersion)
        {
            int ver = VersionFor(data.Length, levelM, maxVersion);
            if (ver < 1) return null;
            return EncodeVersion(data, levelM, ver, -1);
        }

        public static bool[,] EncodeVersion(byte[] data, bool levelM, int ver, int forceMask)
        {
            int size = ver * 4 + 17;
            bool[,] mod = new bool[size, size];
            bool[,] fn = new bool[size, size];

            for (int i = 0; i < size; i++) { Set(mod, fn, 6, i, i % 2 == 0); Set(mod, fn, i, 6, i % 2 == 0); }
            Finder(mod, fn, 3, 3, size); Finder(mod, fn, size - 4, 3, size); Finder(mod, fn, 3, size - 4, size);
            int[] al = AlignPos(ver);
            int na = al.Length;
            for (int i = 0; i < na; i++)
                for (int j = 0; j < na; j++)
                {
                    if ((i == 0 && j == 0) || (i == 0 && j == na - 1) || (i == na - 1 && j == 0)) continue;
                    for (int dy = -2; dy <= 2; dy++)
                        for (int dx = -2; dx <= 2; dx++)
                            Set(mod, fn, al[i] + dx, al[j] + dy, Math.Max(Math.Abs(dx), Math.Abs(dy)) != 1);
                }
            DrawFormat(mod, fn, levelM, 0, size);
            if (ver >= 7)
            {
                int rem = ver;
                for (int i = 0; i < 12; i++) rem = (rem << 1) ^ ((rem >> 11) * 0x1F25);
                int bits = (ver << 12) | rem;
                for (int i = 0; i < 18; i++)
                {
                    bool b = ((bits >> i) & 1) != 0;
                    int a = size - 11 + i % 3, c = i / 3;
                    Set(mod, fn, a, c, b); Set(mod, fn, c, a, b);
                }
            }

            byte[] cw = Codewords(data, ver, levelM);
            int k = 0;
            for (int right = size - 1; right >= 1; right -= 2)
            {
                if (right == 6) right = 5;
                for (int vert = 0; vert < size; vert++)
                    for (int j = 0; j < 2; j++)
                    {
                        int x = right - j;
                        bool upward = ((right + 1) & 2) == 0;
                        int y = upward ? size - 1 - vert : vert;
                        if (!fn[y, x] && k < cw.Length * 8)
                        {
                            mod[y, x] = ((cw[k >> 3] >> (7 - (k & 7))) & 1) != 0;
                            k++;
                        }
                    }
            }

            int mask = forceMask;
            if (mask < 0)
            {
                int best = int.MaxValue;
                for (int m = 0; m < 8; m++)
                {
                    ApplyMask(mod, fn, m, size);
                    DrawFormat(mod, fn, levelM, m, size);
                    int p = Penalty(mod, size);
                    if (p < best) { best = p; mask = m; }
                    ApplyMask(mod, fn, m, size);
                }
            }
            ApplyMask(mod, fn, mask, size);
            DrawFormat(mod, fn, levelM, mask, size);
            return mod;
        }

        static void Set(bool[,] m, bool[,] f, int x, int y, bool dark) { m[y, x] = dark; f[y, x] = true; }

        static void Finder(bool[,] m, bool[,] f, int x, int y, int size)
        {
            for (int dy = -4; dy <= 4; dy++)
                for (int dx = -4; dx <= 4; dx++)
                {
                    int d = Math.Max(Math.Abs(dx), Math.Abs(dy));
                    int xx = x + dx, yy = y + dy;
                    if (xx >= 0 && xx < size && yy >= 0 && yy < size) Set(m, f, xx, yy, d != 2 && d != 4);
                }
        }

        public static int[] AlignPos(int ver)
        {
            if (ver == 1) return new int[0];
            int n = ver / 7 + 2;
            int step = (ver == 32) ? 26 : (ver * 4 + n * 2 + 1) / (n * 2 - 2) * 2;
            int[] r = new int[n];
            r[0] = 6;
            for (int i = n - 1, pos = ver * 4 + 10; i >= 1; i--, pos -= step) r[i] = pos;
            return r;
        }

        public static int FormatBits(bool levelM, int mask)
        {
            int data = ((levelM ? 0 : 1) << 3) | mask;
            int rem = data;
            for (int i = 0; i < 10; i++) rem = (rem << 1) ^ ((rem >> 9) * 0x537);
            return ((data << 10) | rem) ^ 0x5412;
        }

        static void DrawFormat(bool[,] m, bool[,] f, bool levelM, int mask, int size)
        {
            int bits = FormatBits(levelM, mask);
            for (int i = 0; i <= 5; i++) Set(m, f, 8, i, Bit(bits, i));
            Set(m, f, 8, 7, Bit(bits, 6));
            Set(m, f, 8, 8, Bit(bits, 7));
            Set(m, f, 7, 8, Bit(bits, 8));
            for (int i = 9; i < 15; i++) Set(m, f, 14 - i, 8, Bit(bits, i));
            for (int i = 0; i < 8; i++) Set(m, f, size - 1 - i, 8, Bit(bits, i));
            for (int i = 8; i < 15; i++) Set(m, f, 8, size - 15 + i, Bit(bits, i));
            Set(m, f, 8, size - 8, true);
        }

        static bool Bit(int x, int i) { return ((x >> i) & 1) != 0; }

        public static byte[] Codewords(byte[] data, int ver, bool levelM)
        {
            int capBits = DataCodewords(ver, levelM) * 8;
            List<bool> bb = new List<bool>();
            Action<int, int> put = (val, len) => { for (int i = len - 1; i >= 0; i--) bb.Add(((val >> i) & 1) != 0); };
            put(4, 4);
            put(data.Length, ver < 10 ? 8 : 16);
            foreach (byte b in data) put(b, 8);
            put(0, Math.Min(4, capBits - bb.Count));
            put(0, (8 - bb.Count % 8) % 8);
            for (int pad = 0xEC; bb.Count < capBits; pad ^= 0xEC ^ 0x11) put(pad, 8);
            byte[] dat = new byte[bb.Count / 8];
            for (int i = 0; i < bb.Count; i++) if (bb[i]) dat[i >> 3] |= (byte)(1 << (7 - (i & 7)));

            int numBlocks = Blocks(ver, levelM), eccLen = EccPerBlock(ver, levelM);
            int raw = RawModules(ver) / 8;
            int numShort = numBlocks - raw % numBlocks;
            int shortLen = raw / numBlocks;
            byte[] div = RsDivisor(eccLen);
            List<byte[]> blocks = new List<byte[]>();
            for (int i = 0, k = 0; i < numBlocks; i++)
            {
                int datLen = shortLen - eccLen + (i < numShort ? 0 : 1);
                byte[] d = new byte[datLen];
                Array.Copy(dat, k, d, 0, datLen);
                k += datLen;
                byte[] ecc = RsRemainder(d, div);
                byte[] blk = new byte[shortLen + 1];
                int p = 0;
                foreach (byte b in d) blk[p++] = b;
                if (i < numShort) p++;   // the short blocks' gap, skipped when interleaving
                foreach (byte b in ecc) blk[p++] = b;
                blocks.Add(blk);
            }
            List<byte> result = new List<byte>();
            for (int i = 0; i < shortLen + 1; i++)
                for (int j = 0; j < blocks.Count; j++)
                    if (i != shortLen - eccLen || j >= numShort) result.Add(blocks[j][i]);
            return result.ToArray();
        }

        static byte Mul(int x, int y)
        {
            int z = 0;
            for (int i = 7; i >= 0; i--)
            {
                z = (z << 1) ^ ((z >> 7) * 0x11D);
                z ^= ((y >> i) & 1) * x;
            }
            return (byte)z;
        }

        public static byte[] RsDivisor(int degree)
        {
            byte[] r = new byte[degree];
            r[degree - 1] = 1;
            int root = 1;
            for (int i = 0; i < degree; i++)
            {
                for (int j = 0; j < r.Length; j++)
                {
                    r[j] = Mul(r[j], root);
                    if (j + 1 < r.Length) r[j] ^= r[j + 1];
                }
                root = Mul(root, 0x02);
            }
            return r;
        }

        public static byte[] RsRemainder(byte[] data, byte[] div)
        {
            byte[] r = new byte[div.Length];
            foreach (byte b in data)
            {
                int factor = b ^ r[0];
                Array.Copy(r, 1, r, 0, r.Length - 1);
                r[r.Length - 1] = 0;
                for (int i = 0; i < r.Length; i++) r[i] ^= Mul(div[i], factor);
            }
            return r;
        }

        static void ApplyMask(bool[,] m, bool[,] f, int mask, int size)
        {
            for (int y = 0; y < size; y++)
                for (int x = 0; x < size; x++)
                {
                    if (f[y, x]) continue;
                    bool inv;
                    switch (mask)
                    {
                        case 0: inv = (x + y) % 2 == 0; break;
                        case 1: inv = y % 2 == 0; break;
                        case 2: inv = x % 3 == 0; break;
                        case 3: inv = (x + y) % 3 == 0; break;
                        case 4: inv = (x / 3 + y / 2) % 2 == 0; break;
                        case 5: inv = x * y % 2 + x * y % 3 == 0; break;
                        case 6: inv = (x * y % 2 + x * y % 3) % 2 == 0; break;
                        default: inv = ((x + y) % 2 + x * y % 3) % 2 == 0; break;
                    }
                    if (inv) m[y, x] = !m[y, x];
                }
        }

        static int Penalty(bool[,] m, int size)
        {
            int p = 0;
            for (int pass = 0; pass < 2; pass++)
                for (int a = 0; a < size; a++)
                {
                    int run = 1;
                    for (int b = 1; b <= size; b++)
                    {
                        bool same = b < size && Get(m, pass, a, b) == Get(m, pass, a, b - 1);
                        if (same) run++;
                        else { if (run >= 5) p += 3 + (run - 5); run = 1; }
                    }
                    for (int b = 0; b + 11 <= size; b++)
                    {
                        bool f1 = true, f2 = true;
                        for (int q = 0; q < 11; q++)
                        {
                            bool v = Get(m, pass, a, b + q);
                            if (v != P1[q]) f1 = false;
                            if (v != P2[q]) f2 = false;
                        }
                        if (f1) p += 40;
                        if (f2) p += 40;
                    }
                }
            int dark = 0;
            for (int y = 0; y < size; y++)
                for (int x = 0; x < size; x++)
                {
                    if (m[y, x]) dark++;
                    if (x + 1 < size && y + 1 < size && m[y, x] == m[y, x + 1] && m[y, x] == m[y + 1, x] && m[y, x] == m[y + 1, x + 1]) p += 3;
                }
            int total = size * size;
            int kk = (Math.Abs(dark * 20 - total * 10) + total - 1) / total - 1;
            p += kk * 10;
            return p;
        }

        static readonly bool[] P1 = { true, false, true, true, true, false, true, false, false, false, false };
        static readonly bool[] P2 = { false, false, false, false, true, false, true, true, true, false, true };
        static bool Get(bool[,] m, int pass, int a, int b) { return pass == 0 ? m[a, b] : m[b, a]; }

        // Grey pixels (one per module, 4-module white border) for BitmapSource.Create with PixelFormats.Gray8.
        public static byte[] ToPixels(bool[,] m, int border)
        {
            int n = m.GetLength(0), w = n + 2 * border;
            byte[] px = new byte[w * w];
            for (int i = 0; i < px.Length; i++) px[i] = 255;
            for (int y = 0; y < n; y++)
                for (int x = 0; x < n; x++)
                    if (m[y, x]) px[(y + border) * w + x + border] = 0;
            return px;
        }
    }

    // A tiny web server for the phone page: home network only, no admin rights or URL reservations needed
    // (a TcpListener, not HttpListener). GET / is the page, GET /list.json the list, POST /ticks the
    // phone's ticks, which are handed to the app on its own (UI) thread.
    public class PhoneServer
    {
        TcpListener listener;
        Thread thread;
        volatile bool running;
        public volatile string Page = "";
        public volatile string ListJson = "{}";
        public Func<string, string> OnTicks;
        public Dispatcher UiDispatcher;
        int hits;
        public int Hits { get { return hits; } }
        public volatile string LastPhone = "";
        long lastSeen;
        public DateTime LastSeen { get { long t = Interlocked.Read(ref lastSeen); return t == 0 ? DateTime.MinValue : new DateTime(t); } }
        public int Port { get; private set; }
        public bool Running { get { return running; } }

        public string Start(int port) { return Listen(port, IPAddress.Any); }

        // Only this PC (for tests: no firewall question).
        public string StartLoopback(int port) { return Listen(port, IPAddress.Loopback); }

        string Listen(int port, IPAddress on)
        {
            if (running) return null;
            try
            {
                listener = new TcpListener(on, port);
                listener.Start();
            }
            catch (Exception e) { listener = null; return e.Message; }
            Port = port;
            running = true;
            thread = new Thread(Loop);
            thread.IsBackground = true;
            thread.Name = "Shopping List phone page";
            thread.Start();
            return null;
        }

        public void Stop()
        {
            running = false;
            try { if (listener != null) listener.Stop(); } catch { }  // best effort: the listener may already be closed
            listener = null;
        }

        void Loop()
        {
            while (running)
            {
                try
                {
                    TcpClient c = listener.AcceptTcpClient();
                    ThreadPool.QueueUserWorkItem(Handle, c);
                }
                catch
                {
                    if (!running) break;
                    Thread.Sleep(50);
                }
            }
        }

        public static bool IsHomeNetwork(IPAddress a)
        {
            if (a.IsIPv4MappedToIPv6) a = a.MapToIPv4();
            if (IPAddress.IsLoopback(a)) return true;
            byte[] b = a.GetAddressBytes();
            if (a.AddressFamily == AddressFamily.InterNetworkV6) return a.IsIPv6LinkLocal || a.IsIPv6SiteLocal || (b[0] & 0xFE) == 0xFC;
            return b[0] == 10 || (b[0] == 172 && b[1] >= 16 && b[1] <= 31) || (b[0] == 192 && b[1] == 168) || (b[0] == 169 && b[1] == 254);
        }

        static bool HostLooksRight(string host)
        {
            // Only an address or localhost, so a web site can't reach the page through a made-up name (DNS rebinding).
            if (string.IsNullOrEmpty(host)) return true;
            string h = host.Trim();
            if (h.StartsWith("["))
            {
                int end = h.IndexOf(']');
                if (end < 0) return false;
                h = h.Substring(1, end - 1);
            }
            else
            {
                int colon = h.LastIndexOf(':');
                if (colon > 0 && h.IndexOf(':') == colon) h = h.Substring(0, colon);
            }
            if (h.Equals("localhost", StringComparison.OrdinalIgnoreCase)) return true;
            IPAddress ip;
            return IPAddress.TryParse(h, out ip);
        }

        void Handle(object o)
        {
            using (TcpClient c = (TcpClient)o)
            {
                try
                {
                    c.ReceiveTimeout = 8000;
                    c.SendTimeout = 8000;
                    IPEndPoint ep = (IPEndPoint)c.Client.RemoteEndPoint;
                    NetworkStream s = c.GetStream();
                    if (!IsHomeNetwork(ep.Address)) { Send(s, 403, "text/plain", "Only phones on the same home network can open this list."); return; }

                    MemoryStream head = new MemoryStream();
                    int state = 0;
                    while (head.Length < 16384)
                    {
                        int b = s.ReadByte();
                        if (b < 0) return;
                        head.WriteByte((byte)b);
                        if ((state % 2 == 0 && b == '\r') || (state % 2 == 1 && b == '\n')) state++; else state = (b == '\r') ? 1 : 0;
                        if (state == 4) break;
                    }
                    if (state != 4) { Send(s, 400, "text/plain", "Bad request"); return; }
                    string[] lines = Encoding.ASCII.GetString(head.ToArray()).Split(new[] { "\r\n" }, StringSplitOptions.None);
                    string[] first = lines[0].Split(' ');
                    if (first.Length < 2) { Send(s, 400, "text/plain", "Bad request"); return; }
                    string method = first[0].ToUpperInvariant();
                    string path = first[1];
                    int q = path.IndexOf('?');
                    if (q >= 0) path = path.Substring(0, q);
                    int length = 0;
                    string host = null;
                    for (int i = 1; i < lines.Length; i++)
                    {
                        int colon = lines[i].IndexOf(':');
                        if (colon <= 0) continue;
                        string name = lines[i].Substring(0, colon).Trim().ToLowerInvariant();
                        string value = lines[i].Substring(colon + 1).Trim();
                        if (name == "content-length") int.TryParse(value, out length);
                        else if (name == "host") host = value;
                    }
                    if (!HostLooksRight(host)) { Send(s, 403, "text/plain", "Open the page by the PC's address."); return; }
                    if (length < 0 || length > 65536) { Send(s, 413, "text/plain", "Too large"); return; }
                    byte[] body = new byte[length];
                    int got = 0;
                    while (got < length)
                    {
                        int n = s.Read(body, got, length - got);
                        if (n <= 0) break;
                        got += n;
                    }

                    Interlocked.Increment(ref hits);
                    LastPhone = ep.Address.ToString();
                    Interlocked.Exchange(ref lastSeen, DateTime.Now.Ticks);

                    if (method == "GET" && (path == "/" || path == "/index.html")) Send(s, 200, "text/html", Page);
                    else if (method == "GET" && path == "/list.json") Send(s, 200, "application/json", ListJson);
                    else if (method == "POST" && path == "/ticks")
                    {
                        string answer = null;
                        Func<string, string> handler = OnTicks;
                        Dispatcher d = UiDispatcher;
                        if (handler != null && d != null)
                        {
                            try { answer = d.Invoke(DispatcherPriority.Normal, TimeSpan.FromSeconds(6), handler, Encoding.UTF8.GetString(body, 0, got)) as string; }
                            catch { answer = null; }
                        }
                        if (answer == null) Send(s, 503, "text/plain", "The PC is busy. Try again.");
                        else Send(s, 200, "application/json", answer);
                    }
                    else if (path == "/favicon.ico") Send(s, 204, "text/plain", "");
                    else Send(s, 404, "text/plain", "Not found");
                }
                catch { }  // a phone that drops the connection or times out just asks again
            }
        }

        static void Send(NetworkStream s, int code, string type, string body)
        {
            byte[] b = Encoding.UTF8.GetBytes(body ?? "");
            string reason;
            switch (code)
            {
                case 200: reason = "OK"; break;
                case 204: reason = "No Content"; break;
                case 400: reason = "Bad Request"; break;
                case 403: reason = "Forbidden"; break;
                case 404: reason = "Not Found"; break;
                case 413: reason = "Payload Too Large"; break;
                default: reason = "Service Unavailable"; break;
            }
            string h = "HTTP/1.1 " + code + " " + reason + "\r\nContent-Type: " + type + "; charset=utf-8\r\nContent-Length: " + b.Length +
                       "\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n";
            byte[] hb = Encoding.ASCII.GetBytes(h);
            s.Write(hb, 0, hb.Length);
            if (b.Length > 0) s.Write(b, 0, b.Length);
            s.Flush();
        }
    }
}
'@
Add-Type -TypeDefinition $script:HelperCode -ReferencedAssemblies WindowsBase
#endregion HELPERS-CS

#region DATA
# ---------------------------------------------------------------------------
#  Lists, items, the item history (aisle and usual for everything ever typed) and
#  the starter dictionary of everyday UK groceries.
# ---------------------------------------------------------------------------
$script:StarterItems = @'
Fruit & veg: apples, bananas, oranges, satsumas, clementines, easy peelers, lemons, limes, grapes, strawberries, raspberries, blueberries, blackberries, cherries, pears, peaches, nectarines, plums, kiwi, kiwi fruit, mango, pineapple, melon, watermelon, grapefruit, rhubarb, avocado, avocados, tomatoes, cherry tomatoes, cucumber, lettuce, iceberg lettuce, little gem, salad, salad bag, rocket, spinach, watercress, potatoes, new potatoes, baking potatoes, sweet potatoes, carrots, onions, red onions, spring onions, shallots, garlic, ginger, pepper, peppers, red pepper, green pepper, mushrooms, broccoli, tenderstem broccoli, cauliflower, cabbage, red cabbage, savoy cabbage, sprouts, brussels sprouts, leeks, celery, courgette, courgettes, aubergine, butternut squash, parsnips, swede, turnip, beetroot, corn on the cob, green beans, runner beans, mange tout, sugar snap peas, asparagus, kale, pak choi, chillies, fresh herbs, coriander, parsley, basil, mint, chives, beansprouts, radishes, fruit, veg, vegetables
Bakery: bread, white bread, brown bread, wholemeal bread, granary bread, seeded bread, sourdough, baguette, rolls, bread rolls, baps, finger rolls, hot dog rolls, burger buns, wraps, tortilla wraps, pitta, pitta bread, naan, naan bread, bagels, crumpets, english muffins, croissants, pain au chocolat, teacakes, hot cross buns, scones, doughnuts, cake, birthday cake, malt loaf, brioche, garlic bread, crusty bread, loaf, pancakes, muffins
Meat & fish: chicken, chicken breasts, chicken breast, chicken thighs, chicken drumsticks, chicken wings, whole chicken, mince, beef mince, lamb mince, pork mince, turkey mince, steak, steaks, beef, stewing beef, braising steak, roast beef, beef joint, lamb, lamb chops, leg of lamb, pork, pork chops, pork belly, pork joint, sausages, chipolatas, bacon, back bacon, streaky bacon, gammon, gammon steaks, turkey, turkey crown, duck, ribs, burgers, meatballs, liver, salmon, salmon fillets, cod, cod fillets, haddock, smoked haddock, fish, white fish, prawns, king prawns, tuna steaks, mackerel, sea bass, trout, kippers, scampi
Dairy & eggs: milk, semi skimmed milk, skimmed milk, whole milk, oat milk, almond milk, soya milk, butter, spread, margarine, cheese, cheddar, grated cheese, mozzarella, parmesan, feta, halloumi, brie, camembert, stilton, cream cheese, cottage cheese, yoghurt, yoghurts, yogurt, yogurts, greek yoghurt, natural yoghurt, cream, double cream, single cream, whipping cream, squirty cream, sour cream, creme fraiche, eggs, free range eggs, egg
Chilled: ham, sliced ham, cooked ham, chicken slices, turkey slices, salami, pepperoni, chorizo, pate, hummus, houmous, coleslaw, dips, fresh pasta, ravioli, tortellini, gnocchi, ready meal, ready meals, lasagne, pizza, quiche, sausage rolls, pork pies, pork pie, scotch eggs, sandwiches, fresh soup, tofu, quorn, puff pastry, shortcrust pastry, pastry, smoked salmon, olives, fresh custard, cheesecake, trifle, garlic butter, black pudding
Frozen: frozen peas, peas, frozen veg, frozen vegetables, sweetcorn, oven chips, chips, fish fingers, fish cakes, frozen pizza, ice cream, ice lollies, lollies, ice, ice cubes, chicken nuggets, nuggets, frozen berries, frozen fruit, yorkshire puddings, potato waffles, hash browns, frozen prawns, roast potatoes, mash, frozen chips, onion rings, frozen pastry, sorbet, frozen yoghurt
Food cupboard: pasta, spaghetti, penne, fusilli, macaroni, lasagne sheets, noodles, egg noodles, rice, basmati rice, long grain rice, risotto rice, microwave rice, couscous, cous cous, quinoa, flour, plain flour, self raising flour, bread flour, sugar, caster sugar, icing sugar, brown sugar, granulated sugar, salt, black pepper, oil, olive oil, vegetable oil, sunflower oil, cooking oil, vinegar, balsamic vinegar, malt vinegar, stock cubes, stock pots, gravy, gravy granules, tinned tomatoes, chopped tomatoes, passata, tomato puree, baked beans, beans, kidney beans, butter beans, chickpeas, lentils, soup, tinned soup, tuna, tinned tuna, sardines, corned beef, spam, tinned fruit, peaches in juice, rice pudding, custard, cereal, cereals, cornflakes, rice krispies, porridge, porridge oats, oats, muesli, granola, weetabix, shreddies, jam, strawberry jam, marmalade, honey, peanut butter, chocolate spread, nutella, marmite, lemon curd, golden syrup, maple syrup, tea, tea bags, teabags, coffee, instant coffee, ground coffee, coffee beans, coffee pods, decaf, hot chocolate, drinking chocolate, horlicks, biscuits, digestives, chocolate biscuits, crisps, crisps multipack, tortilla chips, popcorn, chocolate, chocolate bar, sweets, mints, crackers, cream crackers, oatcakes, rice cakes, breadsticks, nuts, peanuts, cashews, raisins, sultanas, dried fruit, dates, ketchup, tomato ketchup, mayonnaise, mayo, mustard, english mustard, brown sauce, hp sauce, salad cream, bbq sauce, soy sauce, worcestershire sauce, sweet chilli sauce, hot sauce, mint sauce, horseradish, cranberry sauce, apple sauce, curry sauce, pasta sauce, bolognese sauce, cooking sauce, pesto, curry paste, korma sauce, chutney, mango chutney, pickle, branston, pickled onions, gherkins, capers, spices, herbs, mixed herbs, dried herbs, cinnamon, paprika, smoked paprika, cumin, turmeric, chilli powder, chilli flakes, curry powder, garam masala, oregano, nutmeg, bay leaves, baking powder, bicarbonate of soda, yeast, cocoa, cocoa powder, custard powder, cornflour, vanilla extract, food colouring, sprinkles, chocolate chips, jelly, stuffing, stuffing mix, pot noodle, cereal bars, desiccated coconut, coconut milk, breadcrumbs, crispbread, oxo, bisto, sauce, seasoning
Drinks: water, sparkling water, bottled water, still water, squash, orange squash, juice, orange juice, apple juice, cranberry juice, pineapple juice, tomato juice, lemonade, cola, coke, diet coke, coke zero, pepsi, fanta, sprite, irn bru, ginger beer, fizzy drinks, tonic, tonic water, soda water, energy drinks, beer, lager, ale, bitter, stout, cider, wine, red wine, white wine, rose wine, prosecco, champagne, gin, vodka, whisky, whiskey, rum, brandy, sherry, port, baileys, smoothie, smoothies, milkshake, cordial, elderflower cordial, ribena, lucozade, alcohol free beer
Household: toilet roll, toilet rolls, toilet paper, loo roll, kitchen roll, kitchen towel, tissues, washing up liquid, fairy liquid, dishwasher tablets, washing powder, washing liquid, washing pods, laundry detergent, fabric conditioner, fabric softener, bleach, cleaning spray, surface spray, antibacterial spray, antibacterial wipes, cleaning wipes, cloths, dish cloths, sponges, scourers, bin bags, bin liners, food bags, freezer bags, sandwich bags, foil, tin foil, kitchen foil, cling film, baking paper, greaseproof paper, batteries, light bulbs, bulbs, matches, candles, air freshener, kitchen cleaner, bathroom cleaner, toilet cleaner, toilet duck, window cleaner, glass cleaner, rubber gloves, dusters, polish, furniture polish, limescale remover, descaler, dishwasher salt, rinse aid, stain remover, vanish, firelighters, charcoal, kitchen bin bags, mop, mop head, floor cleaner, oven cleaner, drain unblocker, washing machine cleaner, paper plates, napkins, straws, cocktail sticks
Toiletries & health: toothpaste, toothbrush, toothbrushes, mouthwash, dental floss, floss, shampoo, conditioner, shower gel, body wash, bubble bath, soap, hand soap, hand wash, deodorant, antiperspirant, razors, razor blades, shaving foam, shaving gel, aftershave, moisturiser, body lotion, sun cream, suncream, after sun, cotton buds, cotton wool, cotton pads, sanitary towels, pads, tampons, panty liners, paracetamol, ibuprofen, aspirin, plasters, cold and flu, lemsip, vitamins, vitamin d, multivitamins, antiseptic cream, savlon, sudocrem, vaseline, hair gel, hairspray, hair dye, hand cream, lip balm, make up remover, face wipes, face wash, contact lens solution, hay fever tablets, antihistamines, cough sweets, cough medicine, throat sweets, rennie, gaviscon, indigestion tablets, nasal spray, eye drops, condoms, nail varnish remover, hair bobbles, sanitiser, hand sanitiser
Baby: nappies, baby wipes, wipes, baby food, formula, baby milk, nappy bags, baby shampoo, baby lotion, baby bath, teething gel, rusks, baby rice, baby snacks, calpol, nappy cream, sudocrem baby
Pets: cat food, dog food, cat litter, dog treats, cat treats, dog biscuits, dog chews, bird seed, bird food, fish food, poo bags, dog poo bags, pet food, kitten food, puppy food, rabbit food, hay, guinea pig food, cat biscuits, dentastix
'@

function Initialize-StarterItems {
    $script:Starter = @{}
    foreach ($line in ($script:StarterItems -split "`r?`n")) {
        if ($line -notmatch '^(.+?):\s*(.+)$') { continue }
        $section = $Matches[1].Trim()
        foreach ($name in ($Matches[2] -split ',')) {
            $k = $name.Trim().ToLowerInvariant()
            if ($k -and -not $script:Starter.ContainsKey($k)) { $script:Starter[$k] = $section }
        }
    }
}
Initialize-StarterItems

function New-ShortId([string]$Prefix) { return $Prefix + [guid]::NewGuid().ToString('N').Substring(0, 10) }

function Get-NameKey([string]$Name) {
    <# The history key for a name: lower case, single spaces, no full stop at the end. #>
    return ((($Name -replace '\s+', ' ').Trim().TrimEnd('.', ',', ';')).ToLowerInvariant())
}

function Format-ItemName([string]$Name) {
    <# Tidy spaces and give it a capital first letter (leaves the rest as typed). #>
    $n = ($Name -replace '\s+', ' ').Trim().TrimEnd('.', ',', ';')
    if ($n.Length -gt 0) { $n = $n.Substring(0, 1).ToUpperInvariant() + $n.Substring(1) }
    return $n
}

function New-ListItem {
    param([string]$Name, [string]$Qty = '', [string]$Note = '', [string]$Section = 'Other')
    $script:OrderSeq++
    return [pscustomobject]@{ Id = (New-ShortId 'i'); Name = $Name; Qty = $Qty; Note = $Note; Section = $Section; Ticked = $false; Order = $script:OrderSeq; TickedAt = 0 }
}

function New-ShoppingList([string]$Name) {
    return [pscustomobject]@{ Id = (New-ShortId 'l'); Name = $Name; Shop = ''; Rev = 0; Items = (New-Object Collections.ArrayList) }
}

function Read-AppData {
    <# lists.json and history.json from the data folder. A copy of lists.json is kept once a day as .bak. #>
    $script:Lists = New-Object Collections.ArrayList
    $script:History = @{}
    $script:OrderSeq = 0
    if (Test-Path -LiteralPath $script:ListsPath) {
        try {
            $j = Get-Content -LiteralPath $script:ListsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($l in @($j.Lists)) {
                if (-not $l -or -not "$($l.Name)".Trim()) { continue }
                $list = [pscustomobject]@{ Id = $(if ($l.Id) { [string]$l.Id } else { New-ShortId 'l' }); Name = [string]$l.Name; Shop = [string]$l.Shop; Rev = [int]$l.Rev; Items = (New-Object Collections.ArrayList) }
                foreach ($i in @($l.Items)) {
                    if (-not $i -or -not "$($i.Name)".Trim()) { continue }
                    $item = [pscustomobject]@{
                        Id = $(if ($i.Id) { [string]$i.Id } else { New-ShortId 'i' }); Name = [string]$i.Name; Qty = [string]$i.Qty; Note = [string]$i.Note
                        Section = $(if ($i.Section) { [string]$i.Section } else { 'Other' }); Ticked = [bool]$i.Ticked; Order = [int]$i.Order; TickedAt = [int]$i.TickedAt
                    }
                    $script:OrderSeq = [Math]::Max($script:OrderSeq, [Math]::Max($item.Order, $item.TickedAt))
                    [void]$list.Items.Add($item)
                }
                [void]$script:Lists.Add($list)
            }
            $bak = "$script:ListsPath.bak"
            if (-not (Test-Path -LiteralPath $bak) -or (Get-Item -LiteralPath $bak).LastWriteTime.Date -lt (Get-Date).Date) { Copy-Item -LiteralPath $script:ListsPath -Destination $bak -Force }
        } catch {
            Write-AppLog "lists.json couldn't be read: $($_.Exception.Message)"
            $script:LoadProblem = "Your lists couldn't be read, so Shopping List started with an empty one. The file is still there: $script:ListsPath"
            try { Copy-Item -LiteralPath $script:ListsPath -Destination ("$script:ListsPath.unreadable-" + (Get-Date).ToString('yyyyMMdd-HHmmss')) -Force } catch { Write-AppLog 'no copy of the unreadable lists.json' }
        }
    }
    if ($script:Lists.Count -eq 0) { [void]$script:Lists.Add((New-ShoppingList 'Weekly shop')) }
    if (Test-Path -LiteralPath $script:HistoryPath) {
        try {
            $h = Get-Content -LiteralPath $script:HistoryPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($e in @($h.Items)) {
                if (-not $e -or -not "$($e.Name)".Trim()) { continue }
                $script:History[(Get-NameKey $e.Name)] = [pscustomobject]@{ Name = [string]$e.Name; Section = [string]$e.Section; Usual = [bool]$e.Usual; Count = [int]$e.Count }
            }
        } catch { Write-AppLog "history.json couldn't be read: $($_.Exception.Message)" }
    }
}

function Save-AppData {
    <# Saves lists.json and history.json, then brings the phone page up to date. #>
    param([object]$Changed)
    if ($Changed) { $Changed.Rev++ }
    try {
        $lists = @(foreach ($l in $script:Lists) {
                [ordered]@{ Id = $l.Id; Name = $l.Name; Shop = $l.Shop; Rev = $l.Rev; Items = @(foreach ($i in $l.Items) { [ordered]@{ Id = $i.Id; Name = $i.Name; Qty = $i.Qty; Note = $i.Note; Section = $i.Section; Ticked = $i.Ticked; Order = $i.Order; TickedAt = $i.TickedAt } }) }
            })
        Write-TextSafely $script:ListsPath (ConvertTo-Json -InputObject ([ordered]@{ Lists = $lists }) -Depth 6)
        $hist = @(foreach ($k in ($script:History.Keys | Sort-Object)) { $e = $script:History[$k]; [ordered]@{ Name = $e.Name; Section = $e.Section; Usual = $e.Usual; Count = $e.Count } })
        Write-TextSafely $script:HistoryPath (ConvertTo-Json -InputObject ([ordered]@{ Items = $hist }) -Depth 4)
    } catch {
        Write-AppLog "Couldn't save: $($_.Exception.Message)"
        Set-Status "Couldn't save your lists: $($_.Exception.Message)" 'Bad'
    }
    Update-PhoneShare
}

function Get-CurrentList {
    $l = $script:Lists | Where-Object { $_.Id -eq $script:CurrentId } | Select-Object -First 1
    if (-not $l) { $l = $script:Lists[0]; $script:CurrentId = $l.Id }
    return $l
}

function Get-SectionOf([string]$Section) {
    <# The aisle an item is shown under: its own if it's still in the aisle list, else Other. #>
    if ($script:Settings.Sections -contains $Section) { return $Section }
    return 'Other'
}

function Get-ShopFor([object]$List) {
    <# The shop a list is sorted for, or $null for Any shop (also when the shop has been removed). #>
    if (-not $List -or -not $List.Shop) { return $null }
    return ($script:Settings.Shops | Where-Object { $_.Name -eq $List.Shop } | Select-Object -First 1)
}

function Get-AisleMap {
    <# For each aisle: the heading it's shown under and where that comes in the walk-round, for the
       list's shop. Any shop: every aisle under its own name, in the order set in Settings. A shop: its
       own order and names; aisles with the same name there are shown together, and aisles the shop
       doesn't have are shown under its Other. #>
    param([object]$List)
    $map = @{}
    $shop = Get-ShopFor $List
    $n = 0
    if (-not $shop) {
        foreach ($s in $script:Settings.Sections) { $map[$s] = [pscustomobject]@{ Label = $s; Rank = $n }; $n++ }
        return $map
    }
    $heads = @{}
    foreach ($e in $shop.Aisles) {
        $label = if ($e.Label) { $e.Label } else { $e.Aisle }
        $k = $label.ToLowerInvariant()
        if (-not $heads.ContainsKey($k)) { $heads[$k] = [pscustomobject]@{ Label = $label; Rank = $n } }
        $map[$e.Aisle] = $heads[$k]
        $n++
    }
    if (-not $map.ContainsKey('Other')) { $map['Other'] = [pscustomobject]@{ Label = 'Other'; Rank = $n } }
    foreach ($s in $script:Settings.Sections) { if (-not $map.ContainsKey($s)) { $map[$s] = $map['Other'] } }
    return $map
}

function Get-AisleLabel([hashtable]$Map, [object]$Item) {
    <# The heading an item is shown under (see Get-AisleMap). #>
    return $Map[(Get-SectionOf $Item.Section)].Label
}

function Get-SortedItem {
    <# The list's items in the order you walk round its shop: aisle by aisle; in each aisle the ones still
       to get (in the order added), then the ticked ones (in the order ticked). #>
    param([object]$List, [hashtable]$Map)
    if (-not $Map) { $Map = Get-AisleMap $List }
    return @($List.Items | Sort-Object @{ e = { $Map[(Get-SectionOf $_.Section)].Rank } }, @{ e = { [int]$_.Ticked } }, @{ e = { if ($_.Ticked) { $_.TickedAt } else { $_.Order } } })
}

function Get-ListTitle {
    <# The list's name with its shop ("Weekly shop - Tesco", with an en dash), or just the name for Any shop. #>
    param([object]$List, [string]$Name = $List.Name)
    $shop = Get-ShopFor $List
    if ($shop) { return "$Name $([char]0x2013) $($shop.Name)" }
    return $Name
}

function Set-ListShop {
    <# Sorts a list for a shop ('' = Any shop). #>
    param([object]$List, [string]$Shop)
    $List.Shop = $Shop
    Save-AppData $List
    Update-View
    Update-ShopPicker
    if ($Shop) { Set-Status "$($List.Name) is now in the order you walk round $Shop." 'Good' }
    else { Set-Status "$($List.Name) is now in your usual aisle order (Any shop)." 'Good' }
}

function Find-Section {
    <# The aisle for a name: from the history (what you picked before), else the starter list, trying
       the singular or plural and then the last words ("semi skimmed milk" -> "milk"), else Other. #>
    param([string]$Name)
    $k = Get-NameKey $Name
    if (-not $k) { return 'Other' }
    if ($script:History.ContainsKey($k) -and $script:History[$k].Section) { return (Get-SectionOf $script:History[$k].Section) }
    $plain = ($k -replace '-', ' ') -replace '[^a-z0-9 &'']', ''
    $words = @($plain -split ' ' | Where-Object { $_ })
    for ($i = 0; $i -lt $words.Count; $i++) {
        $tail = $words[$i..($words.Count - 1)] -join ' '
        foreach ($try in @($tail, ($tail -replace 'es$', ''), ($tail -replace 's$', ''), "${tail}s", "${tail}es")) {
            if ($try -and $script:Starter.ContainsKey($try)) { return (Get-SectionOf $script:Starter[$try]) }
            if ($try -and $script:History.ContainsKey($try) -and $script:History[$try].Section) { return (Get-SectionOf $script:History[$try].Section) }
        }
    }
    return 'Other'
}

function ConvertFrom-ItemText {
    <# "2 x milk (semi-skimmed)" -> Name Milk, Qty 2, Note semi-skimmed. Also "milk x 2" and "2 milk". #>
    param([string]$Text)
    $t = ($Text -replace '\s+', ' ').Trim()
    $note = ''
    $qty = ''
    if ($t -match '^(.*?)\s*\(([^()]*)\)\s*$' -and $Matches[1]) { $t = $Matches[1].Trim(); $note = $Matches[2].Trim() }
    if ($t -match '^(\d{1,3}(?:\.\d+)?)\s*[x\*]\s+(.+)$' -or $t -match '^(\d{1,3}(?:\.\d+)?)[x\*](\D.*)$') { $qty = $Matches[1]; $t = $Matches[2] }
    elseif ($t -match '^(.+?)\s+[x\*]\s*(\d{1,3}(?:\.\d+)?)$' -or $t -match '^(.+?)\s*\b[x\*](\d{1,3})$') { $t = $Matches[1]; $qty = $Matches[2] }
    elseif ($t -match '^(\d{1,3})\s+(\D.*)$') { $qty = $Matches[1]; $t = $Matches[2] }
    elseif ($t -match ([string][char]0x00D7)) {
        $times = [string][char]0x00D7
        if ($t -match "^(\d{1,3})\s*$times\s*(.+)$") { $qty = $Matches[1]; $t = $Matches[2] }
        elseif ($t -match "^(.+?)\s*$times\s*(\d{1,3})$") { $t = $Matches[1]; $qty = $Matches[2] }
    }
    if ($qty -eq '1') { $qty = '' }
    return [pscustomobject]@{ Name = (Format-ItemName $t); Qty = $qty; Note = $note }
}

function Add-ItemHistory {
    param([string]$Name, [string]$Section, [Nullable[bool]]$Usual)
    $k = Get-NameKey $Name
    if (-not $k) { return }
    if ($script:History.ContainsKey($k)) {
        $e = $script:History[$k]
        $e.Section = $Section; $e.Count++
        if ($null -ne $Usual) { $e.Usual = [bool]$Usual }
    } else {
        $script:History[$k] = [pscustomobject]@{ Name = $Name; Section = $Section; Usual = [bool]($Usual -eq $true); Count = 1 }
    }
}

function Test-Usual([string]$Name) {
    $k = Get-NameKey $Name
    return ($script:History.ContainsKey($k) -and $script:History[$k].Usual)
}

function Add-ToList {
    <# Adds an item to a list, or, if it's there already, brings it back (unticked) with the new amount.
       Returns a line for the status bar. #>
    param([object]$List, [string]$Name, [string]$Qty = '', [string]$Note = '', [string]$Section, [switch]$NoSave)
    $Name = Format-ItemName $Name
    if (-not $Name) { return '' }
    if (-not $Section) { $Section = Find-Section $Name }
    $k = Get-NameKey $Name
    $have = $List.Items | Where-Object { (Get-NameKey $_.Name) -eq $k } | Select-Object -First 1
    if ($have) {
        $what = "$($have.Name) is already on the list"
        if ($have.Ticked) { $have.Ticked = $false; $have.TickedAt = 0; $what = "$($have.Name) is back on the list (it was ticked)" }
        if ($Qty -and $Qty -ne $have.Qty) { $have.Qty = $Qty; $what += ", now $Qty" }
        if ($Note) { $have.Note = $Note }
        if ($Section -ne $have.Section) { $have.Section = $Section }
        Add-ItemHistory $have.Name $Section $null
        if (-not $NoSave) { Save-AppData $List }
        return "$what."
    }
    [void]$List.Items.Add((New-ListItem -Name $Name -Qty $Qty -Note $Note -Section $Section))
    Add-ItemHistory $Name $Section $null
    if (-not $NoSave) { Save-AppData $List }
    return "Added $Name to $Section."
}

function Set-ItemTick {
    param([object]$List, [string]$Id, [bool]$Ticked, [switch]$NoSave)
    $i = $List.Items | Where-Object { $_.Id -eq $Id } | Select-Object -First 1
    if (-not $i -or $i.Ticked -eq $Ticked) { return $false }
    $i.Ticked = $Ticked
    if ($Ticked) { $script:OrderSeq++; $i.TickedAt = $script:OrderSeq } else { $i.TickedAt = 0 }
    if (-not $NoSave) { Save-AppData $List }
    return $true
}

function Remove-ListItem {
    <# Takes items off a list, keeping them for Undo. #>
    param([object]$List, [object[]]$Items, [string]$What)
    if (-not $Items -or $Items.Count -eq 0) { return }
    $script:Undo = @{ ListId = $List.Id; Items = @($Items); What = $What }
    foreach ($i in $Items) { $List.Items.Remove($i) }
    Save-AppData $List
}

function Undo-Remove {
    if (-not $script:Undo) { Set-Status 'There is nothing to undo.'; return }
    $list = $script:Lists | Where-Object { $_.Id -eq $script:Undo.ListId } | Select-Object -First 1
    if (-not $list) { $script:Undo = $null; Set-Status 'That list has gone, so it can''t be undone.' 'Warn'; return }
    foreach ($i in $script:Undo.Items) { if (-not ($list.Items | Where-Object { $_.Id -eq $i.Id })) { [void]$list.Items.Add($i) } }
    $what = $script:Undo.What
    $script:Undo = $null
    if ($list.Id -ne $script:CurrentId) { $script:CurrentId = $list.Id; Update-ListPicker }
    Save-AppData $list
    Update-View
    Set-Status "Undone: $what is back." 'Good'
}
#endregion DATA

#region SHARE
# ---------------------------------------------------------------------------
#  Getting the list out: text, QR codes, the phone page on the home Wi-Fi, print.
# ---------------------------------------------------------------------------
function Get-ItemLine([object]$Item) {
    $line = $Item.Name
    if ($Item.Qty) { $line = "$($Item.Qty) x $line" }
    if ($Item.Note) { $line += " ($($Item.Note))" }
    return $line
}

function Get-ListText {
    <# The list as plain text, aisle by aisle. #>
    param([object]$List, [bool]$SkipTicked = $true, [switch]$NoTitle)
    $lines = New-Object Collections.Generic.List[string]
    $map = Get-AisleMap $List
    $items = @(Get-SortedItem $List $map | Where-Object { -not ($SkipTicked -and $_.Ticked) })
    if (-not $NoTitle) {
        $lines.Add((Get-ListTitle $List))
        $lines.Add($(if ($items.Count -eq 1) { '1 item' } else { "$($items.Count) items" }))
    }
    $last = $null
    foreach ($i in $items) {
        $s = Get-AisleLabel $map $i
        if ($s -ne $last) { if ($lines.Count) { $lines.Add('') }; $lines.Add($s.ToUpperInvariant()); $last = $s }
        $mark = if ($i.Ticked) { '[x] ' } else { '- ' }
        $lines.Add($mark + (Get-ItemLine $i))
    }
    if (-not $items.Count) { $lines.Add(''); $lines.Add('(nothing to get)') }
    return ($lines -join "`r`n")
}

function ConvertTo-PageFragment([string]$Json) {
    <# The list for the link: raw DEFLATE, then base64url ("z." + text). The phone page undoes it. #>
    $raw = (New-Object Text.UTF8Encoding($false)).GetBytes($Json)
    $ms = New-Object IO.MemoryStream
    $ds = New-Object IO.Compression.DeflateStream($ms, [IO.Compression.CompressionLevel]::Optimal)
    $ds.Write($raw, 0, $raw.Length)
    $ds.Close()
    return 'z.' + [Convert]::ToBase64String($ms.ToArray()).TrimEnd('=').Replace('+', '-').Replace('/', '_')
}

function ConvertFrom-PageFragment([string]$Fragment) {
    <# The other way (for checking): "z.<base64url>" back to the JSON. #>
    $b = $Fragment.Substring(2).Replace('-', '+').Replace('_', '/')
    $b += '=' * ((4 - $b.Length % 4) % 4)
    $ms = New-Object IO.MemoryStream (, [Convert]::FromBase64String($b))
    $ds = New-Object IO.Compression.DeflateStream($ms, [IO.Compression.CompressionMode]::Decompress)
    $rd = New-Object IO.StreamReader($ds, [Text.Encoding]::UTF8)
    try { return $rd.ReadToEnd() } finally { $rd.Close() }
}

function Get-ListLink {
    <# A link to the phone list page with these items in it, after the # (which browsers never send to the
       server). The page reads: v 1, n the name, p the shop (left out for Any shop), s the aisle headings
       in order, i [heading number, name, amount, note, ticked 0/1] in order. #>
    param([string]$Name, [object[]]$Items, [hashtable]$Map, [string]$Shop = '')
    $heads = New-Object Collections.Generic.List[string]
    $at = @{}
    $rows = New-Object Collections.Generic.List[object]
    foreach ($i in $Items) {
        $h = Get-AisleLabel $Map $i
        if (-not $at.ContainsKey($h)) { $at[$h] = $heads.Count; $heads.Add($h) }
        $rows.Add(@([int]$at[$h], [string]$i.Name, [string]$i.Qty, [string]$i.Note, [int][bool]$i.Ticked))
    }
    $data = [ordered]@{ v = 1; n = $Name }
    if ($Shop) { $data.p = $Shop }   # the shop, shown with the name (older pages ignore it)
    $data.s = @($heads); $data.i = @($rows.ToArray())
    $json = ConvertTo-Json -Compress -Depth 4 -InputObject $data
    return $script:ListPageUrl + '#' + (ConvertTo-PageFragment $json)
}

function Get-ListLinks {
    <# The list as one link for one QR code, or, for a very long list, a few links ("Weekly shop (1 of 2)")
       that each fit a code a phone camera reads easily. #>
    param([object]$List, [bool]$SkipTicked = $true, [int]$MaxVersion = 25)
    $map = Get-AisleMap $List
    $items = @(Get-SortedItem $List $map | Where-Object { -not ($SkipTicked -and $_.Ticked) })
    $shop = Get-ShopFor $List
    $shopName = if ($shop) { $shop.Name } else { '' }
    $cap = [ShoppingListApp.Qr]::Capacity($MaxVersion, $false)
    $utf8 = New-Object Text.UTF8Encoding($false)
    $one = Get-ListLink $List.Name $items $map $shopName
    if ($utf8.GetByteCount($one) -le $cap -or $items.Count -le 1) { return @($one) }
    $parts = New-Object Collections.Generic.List[object]
    $cur = New-Object Collections.Generic.List[object]
    foreach ($i in $items) {
        $cur.Add($i)
        if ($cur.Count -gt 1 -and $utf8.GetByteCount((Get-ListLink "$($List.Name) (10 of 10)" $cur.ToArray() $map $shopName)) -gt $cap) {
            $cur.RemoveAt($cur.Count - 1)
            $parts.Add($cur.ToArray())
            $cur = New-Object Collections.Generic.List[object]
            $cur.Add($i)
        }
    }
    if ($cur.Count) { $parts.Add($cur.ToArray()) }
    $n = $parts.Count
    $out = for ($k = 0; $k -lt $n; $k++) { Get-ListLink "$($List.Name) ($($k + 1) of $n)" $parts[$k] $map $shopName }
    return @($out)
}

function New-QrImage {
    <# A QR code as a WPF image (one pixel per module: show it with NearestNeighbor scaling), or $null.
       Error correction M, or L with -Low (for long links: a smaller, easier code). #>
    param([string]$Text, [int]$MaxVersion = 40, [switch]$Low)
    $bytes = (New-Object Text.UTF8Encoding($false)).GetBytes($Text)
    $m = [ShoppingListApp.Qr]::Encode($bytes, (-not $Low), $MaxVersion)
    if (-not $m) { return $null }
    $border = 4
    $px = [ShoppingListApp.Qr]::ToPixels($m, $border)
    $w = $m.GetLength(0) + 2 * $border
    $bmp = [Windows.Media.Imaging.BitmapSource]::Create($w, $w, 96, 96, [Windows.Media.PixelFormats]::Gray8, $null, $px, $w)
    $bmp.Freeze()
    return $bmp
}

function Get-ShareData {
    <# The list for the phone page: what the page shows and what it keeps on the phone. #>
    param([object]$List)
    $map = Get-AisleMap $List
    $items = @(Get-SortedItem $List $map)
    $sections = @($items | ForEach-Object { Get-AisleLabel $map $_ } | Select-Object -Unique)
    return [ordered]@{
        id       = $List.Id
        name     = $List.Name
        shop     = $(if (Get-ShopFor $List) { (Get-ShopFor $List).Name } else { '' })
        rev      = $List.Rev
        stamp    = "$($List.Id)-$($List.Rev)"
        sections = @($sections)
        items    = @(foreach ($i in $items) { [ordered]@{ id = $i.Id; name = $i.Name; qty = $i.Qty; note = $i.Note; section = (Get-AisleLabel $map $i); ticked = [bool]$i.Ticked } })
    }
}

function ConvertTo-ShareJson([object]$Data) {
    $j = ConvertTo-Json -InputObject $Data -Depth 5 -Compress
    # Safe inside a <script> block as well as on its own.
    return $j.Replace('</', '<\/').Replace([string][char]0x2028, '\u2028').Replace([string][char]0x2029, '\u2029')
}

$script:PhonePage = @'
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="theme-color" content="__ACCENT__">
<meta name="robots" content="noindex">
<title>__TITLE__</title>
<style>
:root { --accent: __ACCENT__; --sect: __ACCENT__; --page: #f4f5f8; --card: #ffffff; --ink: #1b1f27; --soft: #5a6170; --line: #d9dce4; }
@media (prefers-color-scheme: dark) { :root { --sect: __ACCENT_LIGHT__; --page: #121418; --card: #1a1d23; --ink: #e6e9ef; --soft: #9aa2b1; --line: #2c313a; } }
* { box-sizing: border-box; }
body { margin: 0; font-family: -apple-system, "Segoe UI", Roboto, Helvetica, Arial, sans-serif; background: var(--page); color: var(--ink); font-size: 18px; }
header { position: sticky; top: 0; z-index: 2; background: var(--accent); color: #fff; padding: 12px 16px 10px; box-shadow: 0 2px 6px rgba(0,0,0,.18); }
header h1 { font-size: 21px; margin: 0; font-weight: 600; }
#count { font-size: 14px; opacity: .92; margin-top: 2px; }
#sync { font-size: 13px; opacity: .92; margin-top: 4px; line-height: 1.35; }
.bar { display: flex; gap: 8px; padding: 12px 12px 0; }
button { font: inherit; font-size: 15px; border: 1px solid var(--line); background: var(--card); color: var(--ink); border-radius: 8px; padding: 8px 14px; }
h2 { font-size: 13px; text-transform: uppercase; letter-spacing: .06em; color: var(--sect); margin: 18px 16px 6px; }
ul { list-style: none; margin: 0 12px; padding: 0; background: var(--card); border: 1px solid var(--line); border-radius: 10px; overflow: hidden; }
li { display: flex; align-items: center; gap: 14px; padding: 13px 14px; min-height: 56px; border-top: 1px solid var(--line); cursor: pointer; -webkit-tap-highlight-color: transparent; user-select: none; -webkit-user-select: none; }
li:first-child { border-top: 0; }
.box { flex: none; width: 30px; height: 30px; border-radius: 8px; border: 2px solid var(--line); display: flex; align-items: center; justify-content: center; }
li.done .box { background: var(--accent); border-color: var(--accent); }
li.done .box::after { content: ""; width: 8px; height: 15px; border: solid #fff; border-width: 0 3px 3px 0; transform: rotate(45deg); margin-top: -4px; }
li.done .name, li.done .qty { text-decoration: line-through; color: var(--soft); }
.qty { font-weight: 600; margin-right: 6px; }
.note { display: block; font-size: 14px; color: var(--soft); margin-top: 2px; }
.empty { padding: 36px 16px; color: var(--soft); text-align: center; }
footer { color: var(--soft); font-size: 12px; text-align: center; padding: 22px 16px 30px; }
</style>
</head>
<body>
<header><h1 id="title"></h1><div id="count"></div><div id="sync"></div></header>
<div class="bar"><button id="hide" type="button"></button></div>
<main id="list"></main>
<footer>Made with Shopping List on the PC</footer>
<script>
(function () {
  "use strict";
  var START = __DATA__;
  var KEY = "shopping-list-live";
  var st = null;
  try { st = JSON.parse(localStorage.getItem(KEY) || "null"); } catch (e) { st = null; }
  if (!st || typeof st !== "object" || !st.list) st = { list: START, pending: {}, hide: false };
  // The page has just come from the PC, so its list is the newest; ticks not yet sent are kept.
  var keep = (st.list.id === START.id && st.pending) ? st.pending : {};
  st = { list: START, pending: keep, hide: !!st.hide };
  st.pending = st.pending || {};
  var busy = false, offline = false, lastOk = Date.now();

  function $(id) { return document.getElementById(id); }
  function el(tag, cls, text) { var e = document.createElement(tag); if (cls) e.className = cls; if (text !== undefined && text !== null) e.textContent = text; return e; }
  function save() { try { localStorage.setItem(KEY, JSON.stringify(st)); } catch (e) { } }
  function isTicked(it) { return Object.prototype.hasOwnProperty.call(st.pending, it.id) ? !!st.pending[it.id] : !!it.ticked; }
  function waiting() { return Object.keys(st.pending).length; }
  function time(t) { var d = new Date(t); return ("0" + d.getHours()).slice(-2) + ":" + ("0" + d.getMinutes()).slice(-2); }

  function showSync() {
    var s = $("sync"), n = waiting();
    if (offline) s.textContent = "Not connected to the PC. Your ticks are kept on this phone" + (n ? " (" + n + " waiting)" : "") + " and go to the PC when you're back on the home Wi-Fi.";
    else if (n) s.textContent = "Sending " + n + (n === 1 ? " tick" : " ticks") + " to the PC...";
    else s.textContent = "Up to date with the PC (" + time(lastOk) + ")";
  }

  function render() {
    var L = st.list, items = L.items || [], done = 0, shown = 0, main = $("list");
    var full = L.name + (L.shop ? " \u2013 " + L.shop : "");
    document.title = full;
    $("title").textContent = full;
    items.forEach(function (it) { if (isTicked(it)) done++; });
    $("count").textContent = items.length + (items.length === 1 ? " item, " : " items, ") + done + " ticked";
    main.textContent = "";
    (L.sections || []).forEach(function (sec) {
      var mine = items.filter(function (it) { return it.section === sec; });
      var open = mine.filter(function (it) { return !isTicked(it); });
      var rows = st.hide ? open : open.concat(mine.filter(isTicked));
      if (!rows.length) return;
      main.appendChild(el("h2", null, sec));
      var ul = el("ul");
      rows.forEach(function (it) {
        var t = isTicked(it), li = el("li", t ? "done" : "");
        li.setAttribute("role", "checkbox");
        li.setAttribute("aria-checked", t ? "true" : "false");
        li.tabIndex = 0;
        li.appendChild(el("span", "box"));
        var text = el("span");
        if (it.qty) text.appendChild(el("span", "qty", it.qty + " \u00d7"));
        text.appendChild(el("span", "name", it.name));
        if (it.note) text.appendChild(el("span", "note", it.note));
        li.appendChild(text);
        li.addEventListener("click", function () { toggle(it); });
        li.addEventListener("keydown", function (e) { if (e.key === " " || e.key === "Enter") { e.preventDefault(); toggle(it); } });
        ul.appendChild(li);
        shown++;
      });
      main.appendChild(ul);
    });
    if (!shown) main.appendChild(el("p", "empty", items.length ? "Everything's ticked. All done!" : "The list is empty."));
    $("hide").textContent = st.hide ? "Show ticked" : "Hide ticked";
    showSync();
  }

  function toggle(it) {
    st.pending[it.id] = !isTicked(it);
    save();
    render();
    send();
  }

  function request(method, path, body, done) {
    var x = new XMLHttpRequest(), finished = false;
    function end(ok, d) { if (!finished) { finished = true; done(ok, d); } }
    try {
      x.open(method, path, true);
      x.timeout = 7000;
      if (body) x.setRequestHeader("Content-Type", "application/json");
      x.onload = function () { var d = null; if (x.status === 200) { try { d = JSON.parse(x.responseText); } catch (e) { d = null; } } end(!!d, d); };
      x.onerror = x.ontimeout = x.onabort = function () { end(false); };
      x.send(body);
    } catch (e) { end(false); }
  }

  function took(data) {
    if (data && data.id) {
      if (data.id !== st.list.id) st.pending = {};
      st.list = data;
    }
    offline = false;
    lastOk = Date.now();
    save();
    render();
  }

  function send() {
    if (busy) return;
    var ids = Object.keys(st.pending);
    if (!ids.length) { poll(); return; }
    var sent = {};
    ids.forEach(function (id) { sent[id] = st.pending[id]; });
    busy = true;
    var body = JSON.stringify({ listId: st.list.id, ticks: ids.map(function (id) { return { id: id, ticked: sent[id] }; }) });
    request("POST", "ticks", body, function (ok, data) {
      busy = false;
      if (!ok) { offline = true; showSync(); return; }
      ids.forEach(function (id) { if (st.pending[id] === sent[id]) delete st.pending[id]; });
      took(data);
    });
  }

  function poll() {
    if (busy) return;
    if (waiting()) { send(); return; }
    busy = true;
    request("GET", "list.json", null, function (ok, data) {
      busy = false;
      if (ok) took(data); else { offline = true; showSync(); }
    });
  }

  $("hide").addEventListener("click", function () { st.hide = !st.hide; save(); render(); });
  render();
  setInterval(function () { if (document.visibilityState !== "hidden") poll(); }, 5000);
  window.addEventListener("online", poll);
  document.addEventListener("visibilitychange", function () { if (document.visibilityState === "visible") poll(); });
  window.addEventListener("pageshow", poll);
  setTimeout(poll, 800);
})();
</script>
</body>
</html>
'@

function Get-PhonePageHtml {
    <# The phone page served from the PC: keeps a copy on the phone and sends ticks back. #>
    param([object]$List)
    $data = ConvertTo-ShareJson (Get-ShareData $List)
    $title = [Net.WebUtility]::HtmlEncode($List.Name)
    return $script:PhonePage.Replace('__ACCENT_LIGHT__', (Get-Mix $script:AccentColour '#FFFFFF' 0.55)).Replace('__ACCENT__', $script:AccentColour).
        Replace('__TITLE__', $title).Replace('__DATA__', $data)
}

function Get-LanAddress {
    <# This PC's home-network addresses (IPv4), the most likely one first. #>
    $out = New-Object Collections.Generic.List[object]
    try {
        foreach ($nic in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
            if ($nic.OperationalStatus -ne 'Up' -or "$($nic.NetworkInterfaceType)" -in 'Loopback', 'Tunnel') { continue }
            $props = $nic.GetIPProperties()
            $gw = @($props.GatewayAddresses | Where-Object { $_.Address.AddressFamily -eq 'InterNetwork' -and "$($_.Address)" -ne '0.0.0.0' }).Count -gt 0
            $virtual = ("$($nic.Name) $($nic.Description)" -match 'vEthernet|VirtualBox|VMware|Hyper-V|WSL|Docker|TAP|VPN|Tailscale|ZeroTier')
            foreach ($ua in $props.UnicastAddresses) {
                $a = $ua.Address
                if ($a.AddressFamily -ne 'InterNetwork' -or [Net.IPAddress]::IsLoopback($a) -or "$a" -like '169.254.*') { continue }
                if (-not [ShoppingListApp.PhoneServer]::IsHomeNetwork($a)) { continue }
                $out.Add([pscustomobject]@{ Address = "$a"; Label = "$a  ($($nic.Name))"; Rank = ([int](-not $gw) * 2) + [int]$virtual })
            }
        }
    } catch { Write-AppLog "Couldn't list network addresses: $($_.Exception.Message)" }
    return @($out | Sort-Object Rank, Address)
}

function Get-SharePort {
    $p = 0
    if ([int]::TryParse("$($script:Settings.Port)", [ref]$p) -and $p -ge 1024 -and $p -le 65535) { return $p }
    return $script:DefaultPort
}

function Get-ShareUrl {
    $addresses = @(Get-LanAddress)
    $pick = $addresses | Where-Object { $_.Address -eq $script:Settings.PhoneIp } | Select-Object -First 1
    if (-not $pick) { $pick = $addresses | Select-Object -First 1 }
    if (-not $pick) { return $null }
    return "http://$($pick.Address):$(if ($script:Server) { $script:Server.Port } else { Get-SharePort })/"
}

function Start-PhoneShare {
    <# Starts the phone page. Returns $null when it's running, or what went wrong. #>
    if ($script:Server -and $script:Server.Running) { return $null }
    $port = Get-SharePort
    $server = New-Object ShoppingListApp.PhoneServer
    $server.UiDispatcher = [Windows.Threading.Dispatcher]::CurrentDispatcher
    $server.OnTicks = [Func[string, string]] { param($body) return (Receive-PhoneTick $body) }
    $script:Server = $server
    Update-PhoneShare
    $problem = if ($env:SL_LISTEN_LOOPBACK -eq '1') { $server.StartLoopback($port) } else { $server.Start($port) }
    if ($problem) {
        $script:Server = $null
        Write-AppLog "Phone page couldn't start on port ${port}: $problem"
        if ($problem -match 'only one usage|in use|access') { return "Port $port is already in use by another program. Pick another port in Settings (1024 to 65535)." }
        return "The phone page couldn't start: $problem"
    }
    Write-AppLog "Phone page started on port $port"
    Update-ShareChip
    return $null
}

function Stop-PhoneShare {
    if ($script:Server) { $script:Server.Stop(); Write-AppLog 'Phone page stopped' }
    $script:Server = $null
    Update-ShareChip
}

function Update-PhoneShare {
    <# Gives the running phone page the current list. #>
    if (-not $script:Server) { return }
    try {
        $list = Get-CurrentList
        $script:Server.ListJson = ConvertTo-ShareJson (Get-ShareData $list)
        $script:Server.Page = Get-PhonePageHtml $list
    } catch { Write-AppLog "Couldn't update the phone page: $($_.Exception.Message)" }
}

function Receive-PhoneTick {
    <# Ticks sent back by the phone page (runs on the app's own thread). Returns the list as it now is. #>
    param([string]$Body)
    try {
        $j = $Body | ConvertFrom-Json
        $list = $script:Lists | Where-Object { $_.Id -eq [string]$j.listId } | Select-Object -First 1
        if ($list) {
            $n = 0
            foreach ($t in @($j.ticks)) { if ($t -and $t.id -and (Set-ItemTick $list ([string]$t.id) ([bool]$t.ticked) -NoSave)) { $n++ } }
            if ($n) {
                Save-AppData $list
                if ($list.Id -eq $script:CurrentId) { Update-View }
                Set-Status ("The phone sent {0} {1} for {2}." -f $n, $(if ($n -eq 1) { 'tick' } else { 'ticks' }), $list.Name) 'Good'
            }
        }
    } catch { Write-AppLog "Bad ticks from the phone: $($_.Exception.Message)" }
    return (ConvertTo-ShareJson (Get-ShareData (Get-CurrentList)))
}

function Set-ClipText([string]$Text) {
    for ($n = 0; $n -lt 5; $n++) {
        try { [Windows.Clipboard]::SetText($Text); return $true }
        catch { Start-Sleep -Milliseconds 60 }
    }
    Set-Status 'The clipboard is busy. Try again in a moment.' 'Warn'
    return $false
}

function New-PrintDocument {
    <# The list as a two-column page for printing, aisle by aisle, with a box beside each item. #>
    param([object]$List, [double]$Width, [double]$Height, [bool]$SkipTicked = $true)
    $doc = New-Object Windows.Documents.FlowDocument
    $doc.PageWidth = $Width; $doc.PageHeight = $Height
    $doc.PagePadding = New-Object Windows.Thickness 56
    $doc.ColumnGap = 36
    $doc.ColumnWidth = [Math]::Max(120, ($Width - 112 - 36) / 2)
    $doc.ColumnRuleWidth = 0
    $doc.FontFamily = New-Object Windows.Media.FontFamily 'Segoe UI'
    $doc.FontSize = 12.5
    $doc.Background = [Windows.Media.Brushes]::White
    $doc.Foreground = [Windows.Media.Brushes]::Black
    $map = Get-AisleMap $List
    $items = @(Get-SortedItem $List $map | Where-Object { -not ($SkipTicked -and $_.Ticked) })
    $title = New-Object Windows.Documents.Paragraph (New-Object Windows.Documents.Run (Get-ListTitle $List))
    $title.FontSize = 20; $title.FontWeight = 'SemiBold'; $title.Margin = New-Object Windows.Thickness 0, 0, 0, 2
    $doc.Blocks.Add($title)
    $sub = New-Object Windows.Documents.Paragraph (New-Object Windows.Documents.Run ("{0}  {1}  {2}" -f $(if ($items.Count -eq 1) { '1 item' } else { "$($items.Count) items" }), [char]0x00B7, (Get-Date).ToString('d MMMM yyyy')))
    $sub.Foreground = [Windows.Media.Brushes]::DimGray; $sub.Margin = New-Object Windows.Thickness 0, 0, 0, 6
    $doc.Blocks.Add($sub)
    $accent = $script:BrushConv.ConvertFromString($script:AccentColour)
    $last = $null
    foreach ($i in $items) {
        $s = Get-AisleLabel $map $i
        if ($s -ne $last) {
            $h = New-Object Windows.Documents.Paragraph (New-Object Windows.Documents.Run $s.ToUpperInvariant())
            $h.FontWeight = 'Bold'; $h.FontSize = 11; $h.Foreground = $accent; $h.Margin = New-Object Windows.Thickness 0, 12, 0, 3
            $h.KeepWithNext = $true
            $doc.Blocks.Add($h); $last = $s
        }
        $box = if ($i.Ticked) { [string][char]0x2611 } else { [string][char]0x2610 }
        $p = New-Object Windows.Documents.Paragraph
        $p.Margin = New-Object Windows.Thickness 0, 1, 0, 1
        $p.Inlines.Add((New-Object Windows.Documents.Run "$box  "))
        if ($i.Qty) { $q = New-Object Windows.Documents.Run "$($i.Qty) x "; $q.FontWeight = 'SemiBold'; $p.Inlines.Add($q) }
        $p.Inlines.Add((New-Object Windows.Documents.Run $i.Name))
        if ($i.Note) { $nr = New-Object Windows.Documents.Run "  ($($i.Note))"; $nr.Foreground = [Windows.Media.Brushes]::DimGray; $p.Inlines.Add($nr) }
        $doc.Blocks.Add($p)
    }
    if (-not $items.Count) { $doc.Blocks.Add((New-Object Windows.Documents.Paragraph (New-Object Windows.Documents.Run 'Nothing to get.'))) }
    return $doc
}

function Out-PrintedList {
    param([object]$List, [bool]$SkipTicked = $true)
    $pd = New-Object Windows.Controls.PrintDialog
    if (-not $pd.ShowDialog()) { return }
    $doc = New-PrintDocument $List $pd.PrintableAreaWidth $pd.PrintableAreaHeight $SkipTicked
    $pd.PrintDocument(([Windows.Documents.IDocumentPaginatorSource]$doc).DocumentPaginator, "$script:AppName - $($List.Name)")
    Set-Status "Sent $($List.Name) to the printer." 'Good'
}
#endregion SHARE

#region WINDOWS
# ---------------------------------------------------------------------------
#  Settings, Edit item, Add from another list, Send to phone
# ---------------------------------------------------------------------------
$script:SettingsXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="640" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,4,22,16">
    <TextBlock Text="Look" Style="{StaticResource Section}"/>
    <StackPanel Orientation="Horizontal">
      <RadioButton x:Name="StLight" Content="Light" GroupName="Look" Margin="0,2,22,0"/>
      <RadioButton x:Name="StDark" Content="Dark" GroupName="Look" Margin="0,2,22,0"/>
      <RadioButton x:Name="StSystem" Content="The same as Windows" GroupName="Look" Margin="0,2,0,0"/>
    </StackPanel>
    <TextBlock Text="The look is used the next time the app starts." Style="{StaticResource Hint}" Margin="0,6,0,0"/>

    <TextBlock Text="Shops" Style="{StaticResource Section}"/>
    <DockPanel>
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" Margin="10,0,0,0">
        <Button x:Name="StShopAdd" Content="Add a shop..." Style="{StaticResource Small}"/>
        <Button x:Name="StShopRename" Content="Rename..." Style="{StaticResource Small}"/>
        <Button x:Name="StShopRemove" Content="Remove" Style="{StaticResource Small}" Margin="0"/>
      </StackPanel>
      <ComboBox x:Name="StShop"/>
    </DockPanel>
    <TextBlock x:Name="StShopHint" Style="{StaticResource Hint}" Margin="0,6,0,0"/>

    <TextBlock x:Name="StAisleHead" Text="Aisles" Style="{StaticResource Section}"/>
    <DockPanel Height="268">
      <StackPanel DockPanel.Dock="Right" Margin="10,0,0,0" Width="150">
        <Button x:Name="StUp" Content="Move up" Style="{StaticResource Small}" Margin="0,0,0,6"/>
        <Button x:Name="StDown" Content="Move down" Style="{StaticResource Small}" Margin="0,0,0,6"/>
        <Button x:Name="StRename" Content="Rename..." Style="{StaticResource Small}" Margin="0,0,0,6"/>
        <Button x:Name="StAddSec" Content="Add an aisle..." Style="{StaticResource Small}" Margin="0,0,0,6"/>
        <Button x:Name="StRemoveSec" Content="Remove" Style="{StaticResource Small}" Margin="0,0,0,6"/>
        <Button x:Name="StCopyFrom" Content="Copy from..." Style="{StaticResource Small}" Margin="0,0,0,6" ToolTip="Copy the aisles and order of another shop"/>
        <Button x:Name="StResetSec" Content="Start again" Style="{StaticResource Small}" Margin="0"/>
      </StackPanel>
      <Border Style="{StaticResource Card}" Background="{Field}" Padding="4">
        <ListBox x:Name="StSections" BorderThickness="0" Background="Transparent" ScrollViewer.HorizontalScrollBarVisibility="Disabled"/>
      </Border>
    </DockPanel>
    <TextBlock x:Name="StAisleHint" Style="{StaticResource Hint}" Margin="0,6,0,0"/>

    <TextBlock Text="Phone page on the home Wi-Fi" Style="{StaticResource Section}"/>
    <StackPanel Orientation="Horizontal">
      <TextBlock Text="Port" VerticalAlignment="Center" Margin="0,0,10,0"/>
      <TextBox x:Name="StPort" Width="90" Height="32" MaxLength="5"/>
      <Button x:Name="StPortClear" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0"/>
      <TextBlock Text="3075 to start with; 1024 to 65535" Style="{StaticResource Hint}" VerticalAlignment="Center" Margin="10,0,0,0"/>
    </StackPanel>
    <CheckBox x:Name="StShareOnStart" Content="Start sharing on the Wi-Fi when Shopping List opens"/>

    <TextBlock Text="Items you've typed" Style="{StaticResource Section}"/>
    <DockPanel>
      <Button x:Name="StForget" DockPanel.Dock="Left" Content="Forget them" Style="{StaticResource Small}"/>
      <TextBlock Text="Clears the suggestions and the aisles you picked. Your usual items are kept." Style="{StaticResource Hint}" VerticalAlignment="Center"/>
    </DockPanel>

    <DockPanel Margin="0,20,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="StSave" Content="Save" Style="{StaticResource Accent}" MinWidth="90" IsDefault="True"/>
        <Button x:Name="StClose" Content="Cancel" MinWidth="90" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock x:Name="StMessage" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,12,0"/>
    </DockPanel>
  </StackPanel>
</Window>
'@

function Show-Settings {
    <# Settings: stays open after Save (house rule); Cancel becomes Close once saved.
       -Shop opens it at that shop's aisles. #>
    param([string]$Shop = '')
    $w = New-XamlWindow $script:SettingsXaml $script:Window
    $w.Title = 'Settings'
    $f = @{}
    foreach ($n in 'StLight', 'StDark', 'StSystem', 'StShop', 'StShopAdd', 'StShopRename', 'StShopRemove', 'StShopHint', 'StAisleHead', 'StAisleHint',
                   'StSections', 'StUp', 'StDown', 'StRename', 'StAddSec', 'StRemoveSec', 'StCopyFrom', 'StResetSec', 'StPort', 'StPortClear',
                   'StShareOnStart', 'StForget', 'StSave', 'StClose', 'StMessage') { $f[$n] = $w.FindName($n) }
    $script:SetUI = $f
    switch ($script:Settings.Look) { 'Dark' { $f.StDark.IsChecked = $true } 'Light' { $f.StLight.IsChecked = $true } default { $f.StSystem.IsChecked = $true } }

    # Working copies, saved by Save. Every aisle (Any shop's order) is an object with its name now and
    # its name when Settings opened; a shop's aisles point at those objects, so renaming an aisle in
    # Any shop renames it at every shop.
    $script:SetSections = New-Object Collections.ArrayList
    foreach ($s in $script:Settings.Sections) { [void]$script:SetSections.Add([pscustomobject]@{ Name = $s; Was = $s }) }
    $script:SetShops = New-Object Collections.ArrayList
    foreach ($sh in $script:Settings.Shops) {
        $en = New-Object Collections.ArrayList
        foreach ($e in $sh.Aisles) {
            $ref = $script:SetSections | Where-Object { $_.Name -eq $e.Aisle } | Select-Object -First 1
            if ($ref) { [void]$en.Add([pscustomobject]@{ Ref = $ref; Label = $e.Label }) }
        }
        [void]$script:SetShops.Add([pscustomobject]@{ Name = $sh.Name; Was = $sh.Name; Aisles = $en })
    }
    $script:SetShop = $script:SetShops | Where-Object { $Shop -and $_.Name -eq $Shop } | Select-Object -First 1

    $script:SetFind = {
        # Where an object is in a list (by reference), or -1.
        param($List, $Item)
        for ($i = 0; $i -lt $List.Count; $i++) { if ([object]::ReferenceEquals($List[$i], $Item)) { return $i } }
        return -1
    }
    $script:SetHas = {
        # The shop's entry for an aisle, or $null.
        param($ShopObj, $Aisle)
        foreach ($e in $ShopObj.Aisles) { if ([object]::ReferenceEquals($e.Ref, $Aisle)) { return $e } }
        return $null
    }
    $script:SetPutInShop = {
        # Adds an aisle to a shop, just above its Other.
        param($ShopObj, $Aisle)
        $at = $ShopObj.Aisles.Count
        for ($i = 0; $i -lt $ShopObj.Aisles.Count; $i++) { if ($ShopObj.Aisles[$i].Ref.Name -eq 'Other') { $at = $i; break } }
        $ShopObj.Aisles.Insert($at, [pscustomobject]@{ Ref = $Aisle; Label = '' })
        return $at
    }
    $script:SetCopyAll = {
        # Any shop's aisles and order, for a new shop or Start again.
        $en = New-Object Collections.ArrayList
        foreach ($s in $script:SetSections) { [void]$en.Add([pscustomobject]@{ Ref = $s; Label = '' }) }
        return , $en
    }
    $script:SetShopsRefresh = {
        $ui = $script:SetUI
        $script:SetShopLoading = $true
        $ui.StShop.Items.Clear()
        [void]$ui.StShop.Items.Add("$script:AnyShop (all the aisles)")
        foreach ($sh in $script:SetShops) { [void]$ui.StShop.Items.Add($sh.Name) }
        $ui.StShop.SelectedIndex = if ($script:SetShop) { (& $script:SetFind $script:SetShops $script:SetShop) + 1 } else { 0 }
        $ui.StShopRename.IsEnabled = [bool]$script:SetShop
        $ui.StShopRemove.IsEnabled = [bool]$script:SetShop
        $ui.StCopyFrom.IsEnabled = [bool]$script:SetShop
        $script:SetShopLoading = $false
    }
    $script:SetSectionsRefresh = {
        param([int]$Select = -1)
        $ui = $script:SetUI
        $sh = $script:SetShop
        $ui.StSections.Items.Clear()
        $rows = New-Object Collections.ArrayList
        if (-not $sh) {
            foreach ($s in $script:SetSections) { [void]$rows.Add([pscustomobject]@{ In = $true; Obj = $s }); [void]$ui.StSections.Items.Add($s.Name) }
            $ui.StAisleHead.Text = 'Aisles, in the order you usually walk round'
            $ui.StShopHint.Text = 'Any shop has every aisle. Add a shop to give it a walk-round of its own, then pick that shop above a list on the main window.'
            $ui.StAisleHint.Text = 'Items in an aisle you remove go to Other. Other stays last and can''t be removed. A new aisle is added to every shop.'
            $ui.StResetSec.ToolTip = 'Put back the aisles Shopping List started with'
        } else {
            foreach ($e in $sh.Aisles) {
                [void]$rows.Add([pscustomobject]@{ In = $true; Obj = $e })
                [void]$ui.StSections.Items.Add($(if ($e.Label) { "$($e.Label)   ($($e.Ref.Name))" } else { $e.Ref.Name }))
            }
            foreach ($s in $script:SetSections) {
                if (& $script:SetHas $sh $s) { continue }
                [void]$rows.Add([pscustomobject]@{ In = $false; Obj = $s })
                $li = New-Object Windows.Controls.ListBoxItem
                $li.Content = "$($s.Name)   (not at this shop: shown under Other)"; $li.Foreground = Get-Brush 'Soft'
                [void]$ui.StSections.Items.Add($li)
            }
            $ui.StAisleHead.Text = "Aisles at $($sh.Name), in the order you walk round"
            $users = @($script:Lists | Where-Object { $_.Shop -eq $sh.Was -and $sh.Was } | ForEach-Object { $_.Name } | Sort-Object)
            $ui.StShopHint.Text = if ($users.Count) { "Lists in this order: $($users -join ', ')." } else { 'No list uses this shop yet: pick it above a list on the main window.' }
            $ui.StAisleHint.Text = 'Rename gives an aisle the name this shop uses; give two aisles the same name to show them together. Remove takes an aisle out of this shop: its items show under Other.'
            $ui.StResetSec.ToolTip = "Copy Any shop's aisles and order"
        }
        $script:SetRows = $rows
        if ($Select -ge 0 -and $Select -lt $ui.StSections.Items.Count) { $ui.StSections.SelectedIndex = $Select; $ui.StSections.ScrollIntoView($ui.StSections.SelectedItem) }
    }
    & $script:SetShopsRefresh
    & $script:SetSectionsRefresh
    $f.StPort.Text = "$(Get-SharePort)"
    $f.StShareOnStart.IsChecked = ($script:Settings.ShareOnStart -eq 'True')

    $note = { param([string]$Text, [string]$Tone = 'Soft') $script:SetUI.StMessage.Foreground = Get-Brush $Tone; $script:SetUI.StMessage.Text = $Text }
    $script:SetNote = $note
    foreach ($b in $f.StLight, $f.StDark, $f.StSystem, $f.StShareOnStart) { $b.Add_Click({ & $script:SetNote '' }) }
    $f.StPort.Add_TextChanged({ & $script:SetNote '' })
    $f.StPortClear.Add_Click({ $script:SetUI.StPort.Clear(); [void]$script:SetUI.StPort.Focus() })

    # Shops
    $f.StShop.Add_SelectionChanged({
            if ($script:SetShopLoading) { return }
            $i = $script:SetUI.StShop.SelectedIndex
            $script:SetShop = if ($i -le 0) { $null } else { $script:SetShops[$i - 1] }
            $script:SetUI.StShopRename.IsEnabled = [bool]$script:SetShop
            $script:SetUI.StShopRemove.IsEnabled = [bool]$script:SetShop
            $script:SetUI.StCopyFrom.IsEnabled = [bool]$script:SetShop
            & $script:SetSectionsRefresh
        })
    $script:ShopCheck = {
        param($t)
        if ($t.Length -gt 40) { return 'Keep it under 40 letters.' }
        if ($t -eq $script:AnyShop) { return "$script:AnyShop is the name for all the aisles: pick another." }
        if ($script:SetShops | Where-Object { $_.Name -eq $t -and -not [object]::ReferenceEquals($_, $script:SetEditing) }) { return 'There is already a shop called that.' }
        return $null
    }
    $f.StShopAdd.Add_Click({
            $script:SetEditing = $null
            $new = Read-AppText -Title 'Add a shop' -Prompt 'Name of the shop (for example Tesco, or Aldi on the high street). It starts with all the aisles in your usual order: move them into the order you walk round it.' -OkText 'Add' -Check $script:ShopCheck -Owner ([Windows.Window]::GetWindow($this))
            if (-not $new) { return }
            $sh = [pscustomobject]@{ Name = $new; Was = ''; Aisles = (& $script:SetCopyAll) }
            [void]$script:SetShops.Add($sh)
            $script:SetShop = $sh
            & $script:SetShopsRefresh; & $script:SetSectionsRefresh 0
            & $script:SetNote "Put the aisles in $new's order, then Save."
        })
    $f.StShopRename.Add_Click({
            $sh = $script:SetShop
            if (-not $sh) { return }
            $script:SetEditing = $sh
            $new = Read-AppText -Title 'Rename shop' -Prompt "New name for $($sh.Name)" -Value $sh.Name -OkText 'Rename' -Check $script:ShopCheck -Owner ([Windows.Window]::GetWindow($this))
            $script:SetEditing = $null
            if ($new -and $new -ne $sh.Name) { $sh.Name = $new; & $script:SetShopsRefresh; & $script:SetSectionsRefresh; & $script:SetNote 'Save to keep the new name. Its lists keep it.' }
        })
    $f.StShopRemove.Add_Click({
            $sh = $script:SetShop
            if (-not $sh) { return }
            $script:SetShops.RemoveAt((& $script:SetFind $script:SetShops $sh))
            $script:SetShop = $null
            & $script:SetShopsRefresh; & $script:SetSectionsRefresh
            & $script:SetNote "Save to remove $($sh.Name). Lists that used it go back to $script:AnyShop."
        })
    $f.StCopyFrom.Add_Click({
            $sh = $script:SetShop
            if (-not $sh) { return }
            $menu = New-Object Windows.Controls.ContextMenu
            foreach ($src in @(@($null) + @($script:SetShops | Where-Object { -not [object]::ReferenceEquals($_, $sh) }))) {
                $mi = New-Object Windows.Controls.MenuItem
                $mi.Header = if ($src) { $src.Name } else { $script:AnyShop }
                $mi.Tag = $src
                $mi.Add_Click({
                        $from = $this.Tag
                        $to = $script:SetShop
                        if ($from) {
                            $en = New-Object Collections.ArrayList
                            foreach ($e in $from.Aisles) { [void]$en.Add([pscustomobject]@{ Ref = $e.Ref; Label = $e.Label }) }
                            $to.Aisles = $en
                        } else { $to.Aisles = (& $script:SetCopyAll) }
                        & $script:SetSectionsRefresh 0
                        & $script:SetNote "Copied the aisles from $($this.Header). Save to keep them."
                    })
                [void]$menu.Items.Add($mi)
            }
            $menu.PlacementTarget = $this; $menu.Placement = 'Bottom'; $menu.IsOpen = $true
        })

    # Aisles: in Any shop these are the aisles themselves; at a shop, that shop's order and names.
    $f.StUp.Add_Click({
            $i = $script:SetUI.StSections.SelectedIndex
            $sh = $script:SetShop
            if ($sh) {
                if ($i -le 0 -or $i -ge $sh.Aisles.Count) { return }
                $x = $sh.Aisles[$i]; $sh.Aisles.RemoveAt($i); $sh.Aisles.Insert($i - 1, $x)
            } else {
                if ($i -le 0 -or $script:SetSections[$i].Name -eq 'Other') { return }
                $x = $script:SetSections[$i]; $script:SetSections.RemoveAt($i); $script:SetSections.Insert($i - 1, $x)
            }
            & $script:SetSectionsRefresh ($i - 1); & $script:SetNote 'Save to keep the new order.'
        })
    $f.StDown.Add_Click({
            $i = $script:SetUI.StSections.SelectedIndex
            $sh = $script:SetShop
            if ($sh) {
                if ($i -lt 0 -or $i -ge $sh.Aisles.Count - 1) { return }
                $x = $sh.Aisles[$i]; $sh.Aisles.RemoveAt($i); $sh.Aisles.Insert($i + 1, $x)
            } else {
                if ($i -lt 0 -or $i -ge $script:SetSections.Count - 2 -or $script:SetSections[$i].Name -eq 'Other') { return }
                $x = $script:SetSections[$i]; $script:SetSections.RemoveAt($i); $script:SetSections.Insert($i + 1, $x)
            }
            & $script:SetSectionsRefresh ($i + 1); & $script:SetNote 'Save to keep the new order.'
        })
    $script:SectionCheck = {
        param($t)
        if ($t.Length -gt 40) { return 'Keep it under 40 letters.' }
        if ($script:SetSections | Where-Object { $_.Name -eq $t -and -not [object]::ReferenceEquals($_, $script:SetEditing) }) { return 'There is already an aisle called that.' }
        return $null
    }
    $script:LabelCheck = { param($t) if ($t.Length -gt 40) { return 'Keep it under 40 letters.' }; return $null }
    $f.StRename.Add_Click({
            $i = $script:SetUI.StSections.SelectedIndex
            if ($i -lt 0) { & $script:SetNote 'Pick an aisle first.'; return }
            $row = $script:SetRows[$i]
            $sh = $script:SetShop
            $name = if ($sh -and $row.In) { $row.Obj.Ref.Name } else { $row.Obj.Name }
            if ($name -eq 'Other') { & $script:SetNote 'Other keeps its name: it holds anything that has no aisle.'; return }
            if ($sh) {
                if (-not $row.In) { & $script:SetNote "Add it to $($sh.Name) first."; return }
                $e = $row.Obj
                $was = if ($e.Label) { $e.Label } else { $e.Ref.Name }
                $new = Read-AppText -Title "Aisle name at $($sh.Name)" -Prompt "What $($sh.Name) calls $($e.Ref.Name). Type $($e.Ref.Name) to go back to its own name; give two aisles the same name to show them together." -Value $was -OkText 'Rename' -Check $script:LabelCheck -Owner ([Windows.Window]::GetWindow($this))
                if (-not $new) { return }
                $e.Label = if ($new -eq $e.Ref.Name) { '' } else { $new }
                $with = @($sh.Aisles | Where-Object { -not [object]::ReferenceEquals($_, $e) -and $(if ($_.Label) { $_.Label } else { $_.Ref.Name }) -eq $new } | ForEach-Object { $_.Ref.Name })
                & $script:SetSectionsRefresh $i
                if ($with.Count) { & $script:SetNote "Shown together with $($with -join ', ') under $new. Save to keep it." } else { & $script:SetNote 'Save to keep the new name.' }
                return
            }
            $x = $row.Obj
            $script:SetEditing = $x
            $new = Read-AppText -Title 'Rename an aisle' -Prompt "New name for $($x.Name) (at every shop that doesn't give it a name of its own)" -Value $x.Name -OkText 'Rename' -Check $script:SectionCheck -Owner ([Windows.Window]::GetWindow($this))
            $script:SetEditing = $null
            if ($new) { $x.Name = $new; & $script:SetSectionsRefresh $i; & $script:SetNote 'Save to keep the new name.' }
        })
    $f.StAddSec.Add_Click({
            $sh = $script:SetShop
            $i = $script:SetUI.StSections.SelectedIndex
            if ($sh -and $i -ge 0 -and -not $script:SetRows[$i].In) {
                $at = & $script:SetPutInShop $sh $script:SetRows[$i].Obj
                & $script:SetSectionsRefresh $at; & $script:SetNote "Back at $($sh.Name), above Other. Save to keep it."
                return
            }
            $script:SetEditing = $null
            $prompt = if ($sh) { "Name of the aisle to add to $($sh.Name). A new aisle is added to every shop. (To put back one this shop hasn't got, pick it in the grey part of the list.)" } else { 'Name of the new aisle (it goes above Other, and is added to every shop; move it where you like)' }
            $new = Read-AppText -Title 'Add an aisle' -Prompt $prompt -OkText 'Add' -Check $script:LabelCheck -Owner ([Windows.Window]::GetWindow($this))
            if (-not $new) { return }
            $have = $script:SetSections | Where-Object { $_.Name -eq $new } | Select-Object -First 1
            if ($have) {
                if (-not $sh) { & $script:SetNote 'There is already an aisle called that.' 'Warn'; return }
                if (& $script:SetHas $sh $have) { & $script:SetNote "$($have.Name) is already at $($sh.Name)." 'Warn'; return }
                $at = & $script:SetPutInShop $sh $have
                & $script:SetSectionsRefresh $at; & $script:SetNote 'Save to keep it.'
                return
            }
            $obj = [pscustomobject]@{ Name = $new; Was = '' }
            $script:SetSections.Insert([Math]::Max(0, $script:SetSections.Count - 1), $obj)
            $at = -1
            foreach ($other in $script:SetShops) { $pos = & $script:SetPutInShop $other $obj; if ([object]::ReferenceEquals($other, $sh)) { $at = $pos } }
            if (-not $sh) { $at = $script:SetSections.Count - 2 }
            & $script:SetSectionsRefresh $at; & $script:SetNote 'Save to keep the new aisle.'
        })
    $f.StRemoveSec.Add_Click({
            $i = $script:SetUI.StSections.SelectedIndex
            if ($i -lt 0) { & $script:SetNote 'Pick an aisle first.'; return }
            $row = $script:SetRows[$i]
            $sh = $script:SetShop
            if ($sh) {
                if (-not $row.In) { & $script:SetNote "It isn't at $($sh.Name) already."; return }
                if ($row.Obj.Ref.Name -eq 'Other') { & $script:SetNote 'Other can''t be removed: it holds what the shop has no aisle for.'; return }
                $sh.Aisles.RemoveAt($i)
                & $script:SetSectionsRefresh ([Math]::Min($i, $sh.Aisles.Count - 1)); & $script:SetNote "Save to keep it. At $($sh.Name) its items show under Other."
                return
            }
            if ($row.Obj.Name -eq 'Other') { & $script:SetNote 'Other can''t be removed.'; return }
            $script:SetSections.RemoveAt($i)
            foreach ($other in $script:SetShops) { $e = & $script:SetHas $other $row.Obj; if ($e) { $other.Aisles.RemoveAt((& $script:SetFind $other.Aisles $e)) } }
            & $script:SetSectionsRefresh ([Math]::Min($i, $script:SetSections.Count - 1)); & $script:SetNote 'Save to remove it, at every shop. Its items will go to Other.'
        })
    $f.StResetSec.Add_Click({
            $sh = $script:SetShop
            if ($sh) {
                $sh.Aisles = (& $script:SetCopyAll)
                & $script:SetSectionsRefresh 0; & $script:SetNote "Save to give $($sh.Name) Any shop's aisles and order."
                return
            }
            $old = @($script:SetSections)
            $script:SetSections.Clear()
            foreach ($s in $script:DefaultSections) {
                $keep = $old | Where-Object { $_.Name -eq $s } | Select-Object -First 1
                if (-not $keep) { $keep = [pscustomobject]@{ Name = $s; Was = $(if ($script:Settings.Sections -contains $s) { $s } else { '' }) } }
                [void]$script:SetSections.Add($keep)
            }
            foreach ($other in $script:SetShops) {
                foreach ($e in @($other.Aisles)) { if ((& $script:SetFind $script:SetSections $e.Ref) -lt 0) { $other.Aisles.RemoveAt((& $script:SetFind $other.Aisles $e)) } }
                foreach ($s in $script:SetSections) { if (-not (& $script:SetHas $other $s)) { [void](& $script:SetPutInShop $other $s) } }
            }
            & $script:SetSectionsRefresh 0; & $script:SetNote 'Save to go back to the aisles Shopping List started with.'
        })
    $f.StForget.Add_Click({
            $ask = Show-AppMessage -Text 'Forget every item you''ve typed, and the aisles you picked for them? Your usual items are kept. The starter list of everyday items still works.' -Title 'Forget typed items' -YesText 'Forget them' -NoText 'Keep them' -Owner ([Windows.Window]::GetWindow($this))
            if (-not $ask) { return }
            foreach ($k in @($script:History.Keys)) { if (-not $script:History[$k].Usual) { $script:History.Remove($k) } }
            Save-AppData
            & $script:SetNote 'Forgotten. Your usual items are kept.' 'Good'
        })
    $f.StClose.Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    $f.StSave.Add_Click({
            $ui = $script:SetUI
            $port = 0
            if (-not [int]::TryParse($ui.StPort.Text.Trim(), [ref]$port) -or $port -lt 1024 -or $port -gt 65535) { & $script:SetNote 'The port must be a number from 1024 to 65535.' 'Bad'; return }
            $oldPort = Get-SharePort
            Invoke-Safely {
                # Aisles: renamed ones carry their items with them; removed ones' items go to Other.
                $names = [string[]]@($script:SetSections | ForEach-Object { $_.Name })
                $map = @{}
                foreach ($s in $script:SetSections) { if ($s.Was -and $s.Was -ne $s.Name) { $map[$s.Was] = $s.Name } }
                foreach ($old in $script:Settings.Sections) { if (-not $map.ContainsKey($old) -and $names -notcontains $old) { $map[$old] = 'Other' } }
                if ($map.Count) {
                    foreach ($l in $script:Lists) { foreach ($i in $l.Items) { if ($map.ContainsKey($i.Section)) { $i.Section = $map[$i.Section] } } }
                    foreach ($e in $script:History.Values) { if ($map.ContainsKey($e.Section)) { $e.Section = $map[$e.Section] } }
                }
                $script:Settings.Sections = $names
                # Shops: a renamed shop keeps its lists; lists of a removed shop go back to Any shop.
                foreach ($l in $script:Lists) {
                    if (-not $l.Shop) { continue }
                    $now = $script:SetShops | Where-Object { $_.Was -eq $l.Shop } | Select-Object -First 1
                    $l.Shop = if ($now) { $now.Name } else { '' }
                    $l.Rev++
                }
                $script:Settings.Shops = @(Repair-ShopList @(foreach ($sh in $script:SetShops) {
                            [pscustomobject]@{ Name = $sh.Name; Aisles = @(foreach ($e in $sh.Aisles) { [pscustomobject]@{ Aisle = $e.Ref.Name; Label = $e.Label } }) }
                        }) $names)
                $script:Settings.Look = if ($ui.StDark.IsChecked) { 'Dark' } elseif ($ui.StLight.IsChecked) { 'Light' } else { 'System' }
                $script:Settings.Port = "$port"
                $script:Settings.ShareOnStart = [string][bool]$ui.StShareOnStart.IsChecked
                Save-AppSetting
                foreach ($s in $script:SetSections) { $s.Was = $s.Name }
                foreach ($sh in $script:SetShops) { $sh.Was = $sh.Name }
                Save-AppData
                Update-SectionPicker
                Update-ShopPicker
                Update-View
                & $script:SetSectionsRefresh $ui.StSections.SelectedIndex
            }
            $msg = 'Saved.'
            if ($script:Settings.Look -ne $script:StartLook) { $msg += ' The new look is used the next time the app starts.' }
            if ($script:Server -and $port -ne $oldPort) { $msg += ' The new port is used the next time you start sharing.' }
            & $script:SetNote $msg 'Good'
            $ui.StClose.Content = 'Close'
        })
    [void]$w.ShowDialog()
    $script:SetUI = $null
}

$script:EditXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="480" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,6,22,16">
    <TextBlock Text="Item" Style="{StaticResource Section}" Margin="0,12,0,4"/>
    <DockPanel><Button x:Name="EdNameClear" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="8,0,0,0"/><TextBox x:Name="EdName" Height="34" MaxLength="80"/></DockPanel>
    <TextBlock Text="How many" Style="{StaticResource Section}" Margin="0,12,0,4"/>
    <DockPanel><Button x:Name="EdQtyClear" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="8,0,0,0"/><TextBox x:Name="EdQty" Height="34" MaxLength="20" ToolTip="For example 2, 500g or 4 pints"/></DockPanel>
    <TextBlock Text="Note" Style="{StaticResource Section}" Margin="0,12,0,4"/>
    <DockPanel><Button x:Name="EdNoteClear" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="8,0,0,0"/><TextBox x:Name="EdNote" Height="34" MaxLength="80" ToolTip="For example semi-skimmed, or the brand"/></DockPanel>
    <TextBlock Text="Aisle" Style="{StaticResource Section}" Margin="0,12,0,4"/>
    <ComboBox x:Name="EdSection"/>
    <CheckBox x:Name="EdUsual" Content="One of my usual items" Margin="0,14,0,0"/>
    <TextBlock x:Name="EdError" Foreground="{Bad}" TextWrapping="Wrap" Margin="0,10,0,0" Visibility="Collapsed"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="EdOk" Content="Save" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
      <Button x:Name="EdCancel" Content="Cancel" MinWidth="84" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@

function Edit-ListItem {
    param([string]$Id)
    $list = Get-CurrentList
    $item = $list.Items | Where-Object { $_.Id -eq $Id } | Select-Object -First 1
    if (-not $item) { return }
    $w = New-XamlWindow $script:EditXaml $script:Window
    $w.Title = "Change $($item.Name)"
    $f = @{}
    foreach ($n in 'EdName', 'EdNameClear', 'EdQty', 'EdQtyClear', 'EdNote', 'EdNoteClear', 'EdSection', 'EdUsual', 'EdError', 'EdOk', 'EdCancel') { $f[$n] = $w.FindName($n) }
    $script:EdUI = $f
    $f.EdName.Text = $item.Name; $f.EdQty.Text = $item.Qty; $f.EdNote.Text = $item.Note
    foreach ($s in $script:Settings.Sections) { [void]$f.EdSection.Items.Add($s) }
    $f.EdSection.SelectedItem = Get-SectionOf $item.Section
    $f.EdUsual.IsChecked = Test-Usual $item.Name
    $f.EdNameClear.Add_Click({ $script:EdUI.EdName.Clear(); [void]$script:EdUI.EdName.Focus() })
    $f.EdQtyClear.Add_Click({ $script:EdUI.EdQty.Clear(); [void]$script:EdUI.EdQty.Focus() })
    $f.EdNoteClear.Add_Click({ $script:EdUI.EdNote.Clear(); [void]$script:EdUI.EdNote.Focus() })
    $script:EdItem = $item
    $script:EdList = $list
    $script:EdSaved = $false
    $f.EdOk.Add_Click({
            $ui = $script:EdUI
            $name = Format-ItemName $ui.EdName.Text
            if (-not $name) { $ui.EdError.Text = 'Type a name for the item.'; $ui.EdError.Visibility = 'Visible'; return }
            $k = Get-NameKey $name
            if ($script:EdList.Items | Where-Object { $_ -ne $script:EdItem -and (Get-NameKey $_.Name) -eq $k }) { $ui.EdError.Text = "$name is already on this list."; $ui.EdError.Visibility = 'Visible'; return }
            $qty = $ui.EdQty.Text.Trim(); if ($qty -eq '1') { $qty = '' }
            $script:EdItem.Name = $name; $script:EdItem.Qty = $qty; $script:EdItem.Note = $ui.EdNote.Text.Trim()
            $script:EdItem.Section = [string]$ui.EdSection.SelectedItem
            Add-ItemHistory $name $script:EdItem.Section ([bool]$ui.EdUsual.IsChecked)
            $script:EdSaved = $true
            [Windows.Window]::GetWindow($this).Close()
        })
    $f.EdCancel.Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    $w.Add_ContentRendered({ [void]$script:EdUI.EdName.Focus(); $script:EdUI.EdName.SelectAll() })
    [void]$w.ShowDialog()
    if ($script:EdSaved) { Save-AppData $list; Update-View; Set-Status "Saved $($item.Name)." 'Good' }
}

$script:FromXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="520" Height="560" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="22,14,22,16">
    <StackPanel DockPanel.Dock="Top">
      <TextBlock Text="Copy items from" Margin="0,0,0,6"/>
      <ComboBox x:Name="FrList"/>
      <StackPanel Orientation="Horizontal" Margin="0,10,0,4">
        <Button x:Name="FrAll" Content="Tick all" Style="{StaticResource Small}"/>
        <Button x:Name="FrNone" Content="Untick all" Style="{StaticResource Small}"/>
      </StackPanel>
    </StackPanel>
    <DockPanel DockPanel.Dock="Bottom" Margin="0,14,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="FrOk" Content="Add the ticked items" Style="{StaticResource Accent}" IsDefault="True"/>
        <Button x:Name="FrCancel" Content="Cancel" MinWidth="84" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock x:Name="FrNote" Style="{StaticResource Hint}" VerticalAlignment="Center"/>
    </DockPanel>
    <Border Style="{StaticResource Card}" Background="{Field}" Padding="12,4,6,10">
      <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="FrItems"/></ScrollViewer>
    </Border>
  </DockPanel>
</Window>
'@

function Add-FromOtherList {
    $here = Get-CurrentList
    $others = @($script:Lists | Where-Object { $_.Id -ne $here.Id })
    if (-not $others.Count) { [void](Show-AppMessage "There's no other list to copy from yet. Make one with New at the top."); return }
    $w = New-XamlWindow $script:FromXaml $script:Window
    $w.Title = "Add to $($here.Name) from another list"
    $f = @{}
    foreach ($n in 'FrList', 'FrAll', 'FrNone', 'FrOk', 'FrCancel', 'FrNote', 'FrItems') { $f[$n] = $w.FindName($n) }
    $script:FrUI = $f
    $script:FrHere = $here
    foreach ($l in $others) { $ci = New-Object Windows.Controls.ComboBoxItem; $ci.Content = "$($l.Name) ($($l.Items.Count))"; $ci.Tag = $l; [void]$f.FrList.Items.Add($ci) }
    $script:FrFill = {
        $ui = $script:FrUI
        $ui.FrItems.Children.Clear()
        $src = $ui.FrList.SelectedItem.Tag
        $haveKeys = @($script:FrHere.Items | Where-Object { -not $_.Ticked } | ForEach-Object { Get-NameKey $_.Name })
        $n = 0
        foreach ($i in (Get-SortedItem $src)) {
            $cb = New-Object Windows.Controls.CheckBox
            $on = $haveKeys -contains (Get-NameKey $i.Name)
            $cb.Content = (Get-ItemLine $i) + $(if ($on) { '  (already on this list)' } else { "  $([char]0x00B7)  $(Get-SectionOf $i.Section)" })
            $cb.Tag = $i
            $cb.IsChecked = -not $on
            $cb.IsEnabled = -not $on
            [void]$ui.FrItems.Children.Add($cb); $n++
        }
        $ui.FrNote.Text = if ($n) { '' } else { 'That list is empty.' }
    }
    $f.FrList.Add_SelectionChanged({ & $script:FrFill })
    $f.FrList.SelectedIndex = 0
    $f.FrAll.Add_Click({ foreach ($c in $script:FrUI.FrItems.Children) { if ($c.IsEnabled) { $c.IsChecked = $true } } })
    $f.FrNone.Add_Click({ foreach ($c in $script:FrUI.FrItems.Children) { $c.IsChecked = $false } })
    $script:FrAdded = 0
    $f.FrOk.Add_Click({
            foreach ($c in $script:FrUI.FrItems.Children) {
                if ($c.IsChecked -and $c.IsEnabled) { $i = $c.Tag; [void](Add-ToList $script:FrHere $i.Name $i.Qty $i.Note $i.Section -NoSave); $script:FrAdded++ }
            }
            [Windows.Window]::GetWindow($this).Close()
        })
    $f.FrCancel.Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
    if ($script:FrAdded) {
        Save-AppData $here; Update-View
        Set-Status ("Added {0} {1} from {2}." -f $script:FrAdded, $(if ($script:FrAdded -eq 1) { 'item' } else { 'items' }), $f.FrList.SelectedItem.Tag.Name) 'Good'
    }
}

$script:SendXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="900" Height="720" MinWidth="760" MinHeight="560" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Page}" Foreground="{Ink}">
  <Window.Resources>
STYLES
    <Style x:Key="QrFrame" TargetType="Border">
      <Setter Property="Background" Value="White"/><Setter Property="CornerRadius" Value="10"/><Setter Property="Padding" Value="10"/>
      <Setter Property="BorderBrush" Value="{Line}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="HorizontalAlignment" Value="Left"/>
    </Style>
  </Window.Resources>
  <DockPanel>
    <Border DockPanel.Dock="Bottom" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="18,10">
      <DockPanel>
        <Button x:Name="SdClose" DockPanel.Dock="Right" Content="Close" MinWidth="84" Margin="0" IsCancel="True"/>
        <CheckBox x:Name="SdSkip" Content="Leave out ticked items (QR code, text and print)" Margin="0" VerticalAlignment="Center"/>
      </DockPanel>
    </Border>
    <Grid Margin="16,14,16,14">
      <Grid.ColumnDefinitions><ColumnDefinition Width="230"/><ColumnDefinition Width="14"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
      <Border Style="{StaticResource Card}" Padding="6">
        <ListBox x:Name="SdPages" BorderThickness="0" Background="Transparent" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
          <ListBox.ItemTemplate><DataTemplate>
            <StackPanel Orientation="Horizontal" Margin="0,4">
              <TextBlock Text="{Binding Glyph}" FontFamily="Segoe MDL2 Assets" FontSize="18" Foreground="{Accent}" Width="28" VerticalAlignment="Top" Margin="0,2,6,0"/>
              <StackPanel Width="160">
                <TextBlock Text="{Binding Name}" FontWeight="SemiBold" TextWrapping="Wrap"/>
                <TextBlock Text="{Binding Sub}" Foreground="{Soft}" FontSize="12" TextWrapping="Wrap"/>
              </StackPanel>
            </StackPanel>
          </DataTemplate></ListBox.ItemTemplate>
        </ListBox>
      </Border>
      <Border Grid.Column="2" Style="{StaticResource Card}" Padding="20,16">
        <Grid>
          <!-- 1. QR code that opens the list page on the phone -->
          <DockPanel x:Name="PgQr">
            <TextBlock DockPanel.Dock="Top" Text="QR code that opens your list" FontSize="18" FontWeight="SemiBold"/>
            <TextBlock DockPanel.Dock="Top" Style="{StaticResource Hint}" FontSize="13" Margin="0,4,0,10"
                       Text="Scan with your phone camera and tap the link. Works anywhere with signal; ticks are kept on the phone."/>
            <DockPanel DockPanel.Dock="Top" Margin="0,0,0,12">
              <Button x:Name="QrCopy" DockPanel.Dock="Right" Content="Copy link" Style="{StaticResource Small}" Margin="8,0,0,0" ToolTip="Copy the link, to send it to your phone another way"/>
              <TextBox x:Name="QrLink" IsReadOnly="True" Height="32" VerticalContentAlignment="Center" FontSize="12.5" Foreground="{Soft}"/>
            </DockPanel>
            <TextBlock x:Name="QrHow" DockPanel.Dock="Bottom" Style="{StaticResource Hint}" FontSize="12.5" Margin="0,10,0,0"
                       Text="The list is inside the link, after the # sign, which phones never send to the web site: it goes from this screen to your phone and nowhere else. The page keeps the list on the phone, so it opens again in the shop with no signal."/>
            <StackPanel DockPanel.Dock="Bottom" Orientation="Horizontal" Margin="0,12,0,0">
              <Button x:Name="QrPrev" Content="Previous" Style="{StaticResource Small}"/>
              <TextBlock x:Name="QrPage" VerticalAlignment="Center" FontWeight="SemiBold" Margin="6,0,12,0"/>
              <Button x:Name="QrNext" Content="Next" Style="{StaticResource Small}"/>
            </StackPanel>
            <TextBlock x:Name="QrWarn" DockPanel.Dock="Bottom" Foreground="{Warn}" TextWrapping="Wrap" Margin="0,10,0,0"/>
            <Viewbox Stretch="Uniform" StretchDirection="Both" HorizontalAlignment="Left" VerticalAlignment="Top" MaxWidth="420" MaxHeight="420">
              <Border Style="{StaticResource QrFrame}">
                <StackPanel Width="380">
                  <TextBlock x:Name="QrLabel" Foreground="Black" FontSize="22" FontWeight="SemiBold" TextAlignment="Center" TextWrapping="Wrap" Margin="6,6,6,0"/>
                  <Image x:Name="QrImage" Width="380" Height="380" RenderOptions.BitmapScalingMode="NearestNeighbor" SnapsToDevicePixels="True"/>
                </StackPanel>
              </Border>
            </Viewbox>
          </DockPanel>

          <!-- 2. Phone page on the home Wi-Fi -->
          <DockPanel x:Name="PgWifi" Visibility="Collapsed">
            <TextBlock DockPanel.Dock="Top" Text="Phone page on your home Wi-Fi" FontSize="18" FontWeight="SemiBold"/>
            <TextBlock DockPanel.Dock="Top" Style="{StaticResource Hint}" FontSize="13" Margin="0,4,0,12"
                       Text="The list opens in your phone's web browser, with big tick boxes. The page keeps a copy on the phone for the shop, and sends your ticks back to the PC when you're home again."/>
            <StackPanel DockPanel.Dock="Top" Orientation="Horizontal">
              <Button x:Name="WfToggle" Style="{StaticResource Accent}" MinWidth="150"/>
              <TextBlock x:Name="WfState" VerticalAlignment="Center" TextWrapping="Wrap" MaxWidth="360"/>
            </StackPanel>
            <DockPanel DockPanel.Dock="Top" Margin="0,12,0,0">
              <TextBlock Text="Address" VerticalAlignment="Center" Margin="0,0,10,0"/>
              <Button x:Name="WfCopy" DockPanel.Dock="Right" Content="Copy address" Style="{StaticResource Small}" Margin="8,0,0,0"/>
              <ComboBox x:Name="WfAddress" ToolTip="If the PC has more than one network, pick the one your phone's Wi-Fi is on"/>
            </DockPanel>
            <TextBlock DockPanel.Dock="Bottom" Style="{StaticResource Hint}" FontSize="12.5" Margin="0,12,0,0"
                       Text="The phone must be on the same Wi-Fi as this PC. The first time, Windows may ask whether to let Windows PowerShell use the network: allow it on Private networks only. Only phones and computers on your home network can open the page, and only while sharing is on. Keep the page open in the phone's browser when you go out."/>
            <Grid>
              <Viewbox x:Name="WfQrBox" Stretch="Uniform" HorizontalAlignment="Left" VerticalAlignment="Top" MaxWidth="300" MaxHeight="300" Margin="0,14,0,0">
                <Border Style="{StaticResource QrFrame}">
                  <Image x:Name="WfQr" Width="260" Height="260" RenderOptions.BitmapScalingMode="NearestNeighbor" SnapsToDevicePixels="True"/>
                </Border>
              </Viewbox>
              <TextBlock x:Name="WfIdle" Foreground="{Soft}" TextWrapping="Wrap" Margin="0,18,0,0"
                         Text="Click Start sharing, then scan the code that appears here with your phone's camera."/>
            </Grid>
          </DockPanel>

          <!-- 3. Copy or print -->
          <DockPanel x:Name="PgCopy" Visibility="Collapsed">
            <TextBlock DockPanel.Dock="Top" Text="Copy or print" FontSize="18" FontWeight="SemiBold"/>
            <TextBlock DockPanel.Dock="Top" Style="{StaticResource Hint}" FontSize="13" Margin="0,4,0,12"
                       Text="Copy the list as text to paste into a message or a notes app, or print it in two columns."/>
            <StackPanel DockPanel.Dock="Top" Orientation="Horizontal" Margin="0,0,0,12">
              <Button x:Name="CpCopy" Content="Copy as text" Style="{StaticResource Accent}"/>
              <Button x:Name="CpPrint" Content="Print..."/>
              <TextBlock x:Name="CpState" VerticalAlignment="Center"/>
            </StackPanel>
            <TextBox x:Name="CpText" IsReadOnly="True" TextWrapping="Wrap" VerticalContentAlignment="Top" Padding="10,8" FontFamily="Consolas" FontSize="13"
                     VerticalScrollBarVisibility="Auto" AcceptsReturn="True"/>
          </DockPanel>
        </Grid>
      </Border>
    </Grid>
  </DockPanel>
</Window>
'@

function Show-SendToPhone {
    param([string]$Page)
    $list = Get-CurrentList
    $w = New-XamlWindow $script:SendXaml $script:Window
    $w.Title = "Send $($list.Name) to your phone"
    $f = @{}
    foreach ($n in 'SdPages', 'SdSkip', 'SdClose', 'PgQr', 'PgWifi', 'PgCopy', 'QrImage', 'QrPrev', 'QrNext', 'QrPage', 'QrWarn', 'QrLink', 'QrCopy', 'QrHow', 'QrLabel',
                   'WfToggle', 'WfState', 'WfAddress', 'WfCopy', 'WfQr', 'WfQrBox', 'WfIdle', 'CpCopy', 'CpPrint', 'CpState', 'CpText') { $f[$n] = $w.FindName($n) }
    $script:SdUI = $f
    $script:SdWindow = $w
    $w.Height = [Math]::Min($w.Height, [Windows.SystemParameters]::WorkArea.Height - 20)   # small screens
    $pages = @(
        [pscustomobject]@{ Key = 'Qr'; Glyph = [string][char]0xED14; Name = 'QR code'; Sub = 'Opens the list on the phone, with tick boxes. No Wi-Fi needed.' }
        [pscustomobject]@{ Key = 'Wifi'; Glyph = [string][char]0xE701; Name = 'Phone page on Wi-Fi'; Sub = 'Tick items on the phone; ticks come back to the PC.' }
        [pscustomobject]@{ Key = 'Copy'; Glyph = [string][char]0xE749; Name = 'Copy or print'; Sub = 'Text to paste, or paper.' }
    )
    $f.SdPages.ItemsSource = $pages
    $f.SdSkip.IsChecked = ($script:Settings.SkipTicked -eq 'True')
    $script:QrChunks = @()
    $script:QrAt = 0

    $script:SdShowQr = {
        $ui = $script:SdUI
        $n = $script:QrChunks.Count
        if (-not $n) { return }
        $ui.QrImage.Source = New-QrImage $script:QrChunks[$script:QrAt] 25 -Low
        $ui.QrLink.Text = $script:QrChunks[$script:QrAt]
        $ui.QrLabel.Text = (Get-ListTitle (Get-CurrentList)) + $(if ($n -gt 1) { "  ($($script:QrAt + 1) of $n)" } else { '' })
        $ui.QrPage.Text = "$($script:QrAt + 1) of $n"
        foreach ($c in $ui.QrPrev, $ui.QrNext, $ui.QrPage) { $c.Visibility = if ($n -gt 1) { 'Visible' } else { 'Collapsed' } }
        $ui.QrPrev.IsEnabled = ($script:QrAt -gt 0); $ui.QrNext.IsEnabled = ($script:QrAt -lt $n - 1)
    }
    $script:SdRefresh = {
        $ui = $script:SdUI
        $l = Get-CurrentList
        $skip = [bool]$ui.SdSkip.IsChecked
        $script:QrChunks = @(Get-ListLinks $l $skip)
        if ($script:QrAt -ge $script:QrChunks.Count) { $script:QrAt = 0 }
        $ui.QrWarn.Text = if ($script:QrChunks.Count -gt 1) { "The list is too long for one code, so it's split into $($script:QrChunks.Count). Scan them in turn and open each link: they're called 1 of $($script:QrChunks.Count), 2 of $($script:QrChunks.Count) and so on, and the page on the phone lets you switch between them." } else { '' }
        & $script:SdShowQr
        $ui.CpText.Text = Get-ListText $l $skip
        & $script:SdWifi
    }
    $script:SdWifi = {
        $ui = $script:SdUI
        $on = [bool]($script:Server -and $script:Server.Running)
        $ui.WfToggle.Content = if ($on) { 'Stop sharing' } else { 'Start sharing' }
        $url = if ($on) { Get-ShareUrl } else { $null }
        if ($on -and $url) {
            $ui.WfQr.Source = New-QrImage $url
            $ui.WfQrBox.Visibility = 'Visible'; $ui.WfIdle.Visibility = 'Collapsed'
            $seen = $script:Server.LastSeen
            $ui.WfState.Text = if ($seen -gt [datetime]::MinValue) { "Sharing at $url  " + [char]0x00B7 + "  last visit $($seen.ToString('HH:mm')) from $($script:Server.LastPhone)" } else { "Sharing at $url  " + [char]0x00B7 + '  waiting for the phone' }
            $ui.WfState.Foreground = Get-Brush 'Good'
        } elseif ($on) {
            $ui.WfQrBox.Visibility = 'Collapsed'; $ui.WfIdle.Visibility = 'Visible'
            $ui.WfIdle.Text = 'Sharing is on, but this PC doesn''t seem to be on a home network. Check its Wi-Fi or network cable.'
            $ui.WfState.Text = ''
        } else {
            $ui.WfQrBox.Visibility = 'Collapsed'; $ui.WfIdle.Visibility = 'Visible'
            $ui.WfIdle.Text = 'Click Start sharing, then scan the code that appears here with your phone''s camera.'
            $ui.WfState.Text = 'Not sharing.'; $ui.WfState.Foreground = Get-Brush 'Soft'
        }
    }
    $script:SdAddresses = {
        $ui = $script:SdUI
        $script:SdLoading = $true
        $ui.WfAddress.Items.Clear()
        $all = @(Get-LanAddress)
        foreach ($a in $all) { $ci = New-Object Windows.Controls.ComboBoxItem; $ci.Content = $a.Label; $ci.Tag = $a.Address; [void]$ui.WfAddress.Items.Add($ci) }
        $pick = 0
        for ($i = 0; $i -lt $all.Count; $i++) { if ($all[$i].Address -eq $script:Settings.PhoneIp) { $pick = $i } }
        if ($all.Count) { $ui.WfAddress.SelectedIndex = $pick }
        $script:SdLoading = $false
    }
    & $script:SdAddresses

    $f.SdPages.Add_SelectionChanged({
            $ui = $script:SdUI
            $k = $ui.SdPages.SelectedItem.Key
            $ui.PgQr.Visibility = if ($k -eq 'Qr') { 'Visible' } else { 'Collapsed' }
            $ui.PgWifi.Visibility = if ($k -eq 'Wifi') { 'Visible' } else { 'Collapsed' }
            $ui.PgCopy.Visibility = if ($k -eq 'Copy') { 'Visible' } else { 'Collapsed' }
            $script:Settings.SendPage = $k
        })
    $f.SdSkip.Add_Click({ $script:Settings.SkipTicked = [string][bool]$script:SdUI.SdSkip.IsChecked; Save-AppSetting; Invoke-Safely { & $script:SdRefresh } })
    $f.QrCopy.Add_Click({ if ($script:QrChunks.Count -and (Set-ClipText $script:QrChunks[$script:QrAt])) { $script:SdUI.QrCopy.Content = 'Copied' } })
    $f.QrPrev.Add_Click({ if ($script:QrAt -gt 0) { $script:QrAt--; & $script:SdShowQr } })
    $f.QrNext.Add_Click({ if ($script:QrAt -lt $script:QrChunks.Count - 1) { $script:QrAt++; & $script:SdShowQr } })
    $f.WfToggle.Add_Click({
            if ($script:Server -and $script:Server.Running) { Stop-PhoneShare }
            else {
                $problem = Start-PhoneShare
                if ($problem) { [void](Show-AppMessage $problem -Owner $script:SdWindow) }
            }
            & $script:SdWifi
        })
    $f.WfAddress.Add_SelectionChanged({
            if ($script:SdLoading -or -not $script:SdUI.WfAddress.SelectedItem) { return }
            $script:Settings.PhoneIp = [string]$script:SdUI.WfAddress.SelectedItem.Tag
            Save-AppSetting
            & $script:SdWifi
            Update-ShareChip
        })
    $f.WfCopy.Add_Click({
            $url = if ($script:Server) { Get-ShareUrl } else { $null }
            if (-not $url) { $script:SdUI.WfState.Text = 'Start sharing first.'; return }
            if (Set-ClipText $url) { $script:SdUI.WfState.Text = "Copied $url" }
        })
    $f.CpCopy.Add_Click({ if (Set-ClipText $script:SdUI.CpText.Text) { $script:SdUI.CpState.Text = 'Copied.'; $script:SdUI.CpState.Foreground = Get-Brush 'Good' } })
    $f.CpPrint.Add_Click({ Invoke-Safely { Out-PrintedList (Get-CurrentList) ([bool]$script:SdUI.SdSkip.IsChecked) } })
    $f.SdClose.Add_Click({ [Windows.Window]::GetWindow($this).Close() })

    # While the window is open: the last visit from the phone, and the list if the phone ticked something.
    $script:SdTimer = New-Object Windows.Threading.DispatcherTimer
    $script:SdTimer.Interval = [TimeSpan]::FromSeconds(2)
    $script:SdTimer.Add_Tick({ Invoke-Safely { & $script:SdWifi } })
    $w.Add_Closed({ $script:SdTimer.Stop(); $script:SdUI = $null; $script:SdWindow = $null; Save-AppSetting })

    $want = if ($Page) { $Page } else { $script:Settings.SendPage }
    $at = [Math]::Max(0, [Array]::IndexOf(@($pages.Key), $want))
    $f.SdPages.SelectedIndex = $at
    Invoke-Safely { & $script:SdRefresh }
    $script:SdTimer.Start()
    [void]$w.ShowDialog()
}
#endregion WINDOWS

#region SCREEN
# ---------------------------------------------------------------------------
#  Main window
# ---------------------------------------------------------------------------
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1260" Height="880" MinWidth="960" MinHeight="620" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" FontSize="14" Background="{Page}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel x:Name="Root">
    <Border DockPanel.Dock="Top" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,0,0,1" Padding="18,12">
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <TextBlock Text="List" VerticalAlignment="Center" Foreground="{Soft}" Margin="0,0,8,0"/>
          <ComboBox x:Name="CmbList" Width="210" Margin="0,0,8,0" ToolTip="Pick a list"/>
          <Button x:Name="BtnNewList" Content="New" Style="{StaticResource Small}" ToolTip="Make another list"/>
          <Button x:Name="BtnRenameList" Content="Rename" Style="{StaticResource Small}" ToolTip="Rename this list"/>
          <Button x:Name="BtnDeleteList" Content="Delete" Style="{StaticResource Small}" Margin="0,0,14,0" ToolTip="Delete this list"/>
          <Button x:Name="BtnSend" Style="{StaticResource Accent}" Margin="0" ToolTip="QR code, phone page on the Wi-Fi, copy or print">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE8EA;" FontFamily="Segoe MDL2 Assets" VerticalAlignment="Center" Margin="0,1,8,0"/><TextBlock Text="Send to phone"/></StackPanel>
          </Button>
        </StackPanel>
        <StackPanel Orientation="Horizontal">
          <Image x:Name="ImgLogo" Width="36" Height="36" Margin="0,0,12,0" RenderOptions.BitmapScalingMode="HighQuality"/>
          <StackPanel VerticalAlignment="Center">
            <TextBlock x:Name="TxtListName" FontSize="20" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
            <TextBlock x:Name="TxtSummary" Foreground="{Soft}" FontSize="12"/>
          </StackPanel>
        </StackPanel>
      </DockPanel>
    </Border>
    <Border x:Name="ShareChip" DockPanel.Dock="Top" Background="{Band}" BorderBrush="{Line}" BorderThickness="0,0,0,1" Padding="18,7" Visibility="Collapsed">
      <DockPanel>
        <Button x:Name="BtnStopShare" DockPanel.Dock="Right" Content="Stop sharing" Style="{StaticResource Small}" Margin="0"/>
        <Button x:Name="BtnShowShare" DockPanel.Dock="Right" Content="Show the QR code" Style="{StaticResource Small}"/>
        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
          <Ellipse Width="9" Height="9" Fill="{Good}" Margin="0,0,9,0"/>
          <TextBlock x:Name="TxtShare" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
        </StackPanel>
      </DockPanel>
    </Border>
    <Border DockPanel.Dock="Bottom" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="18,10">
      <DockPanel VerticalAlignment="Center">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnSettings" Content="Settings" Style="{StaticResource Small}"/>
          <Button x:Name="BtnHelp" Content="Help" Style="{StaticResource Small}"/>
          <Button x:Name="BtnAbout" Content="About" Style="{StaticResource Small}" Margin="0"/>
        </StackPanel>
        <TextBlock x:Name="TxtStatus" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Foreground="{Soft}" Margin="0,0,16,0"/>
      </DockPanel>
    </Border>
    <Grid Margin="16,14,16,14">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="14"/><ColumnDefinition Width="300"/></Grid.ColumnDefinitions>

      <DockPanel>
        <!-- Quick add -->
        <Border DockPanel.Dock="Top" Style="{StaticResource Card}" Padding="12,10">
          <StackPanel>
            <DockPanel>
              <Button x:Name="BtnAdd" DockPanel.Dock="Right" Content="Add" Style="{StaticResource Accent}" MinWidth="76" Margin="8,0,0,0"/>
              <ComboBox x:Name="CmbSection" DockPanel.Dock="Right" Width="180" Margin="8,0,0,0" ToolTip="The aisle: Auto picks it for you"/>
              <Button x:Name="BtnClearAdd" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="8,0,0,0" IsEnabled="False" ToolTip="Empty the box"/>
              <Grid>
                <TextBox x:Name="TxtAdd" Height="36" FontSize="15" MaxLength="100" ToolTip="Type an item and press Enter. 2 x milk sets how many; (semi-skimmed) adds a note."/>
                <StackPanel x:Name="TxtAddHint" Orientation="Horizontal" Margin="11,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False">
                  <TextBlock Text="&#xE710;" FontFamily="Segoe MDL2 Assets" FontSize="12" Foreground="{Soft}" VerticalAlignment="Center" Margin="0,1,8,0"/>
                  <TextBlock Text="Add an item: milk, 2 x bread, apples (Pink Lady)" Foreground="{Soft}" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
                </StackPanel>
                <Popup x:Name="PopSuggest" Placement="Bottom" AllowsTransparency="True" StaysOpen="False" Focusable="False">
                  <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4" Margin="0,4,0,0">
                    <ListBox x:Name="LstSuggest" BorderThickness="0" Background="Transparent" Focusable="False" MaxHeight="320" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
                      <ListBox.ItemTemplate><DataTemplate>
                        <DockPanel>
                          <TextBlock DockPanel.Dock="Right" Text="{Binding Section}" Foreground="{Soft}" FontSize="12" VerticalAlignment="Center" Margin="16,0,0,0"/>
                          <TextBlock DockPanel.Dock="Left" Text="{Binding Star}" FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="{Gold}" Width="18" VerticalAlignment="Center"/>
                          <TextBlock Text="{Binding Name}" VerticalAlignment="Center"/>
                        </DockPanel>
                      </DataTemplate></ListBox.ItemTemplate>
                    </ListBox>
                  </Border>
                </Popup>
              </Grid>
            </DockPanel>
            <TextBlock x:Name="TxtAddInfo" Style="{StaticResource Hint}" Margin="2,7,0,0" Text="Press Enter to add. Shopping List remembers the aisle of everything you add."/>
          </StackPanel>
        </Border>
        <!-- Tools for the list -->
        <DockPanel DockPanel.Dock="Top" Margin="0,10,0,10">
          <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
            <Button x:Name="BtnCopyText" Content="Copy as text" Style="{StaticResource Small}" ToolTip="Copy the list as text"/>
            <Button x:Name="BtnPrint" Content="Print" Style="{StaticResource Small}" Margin="0" ToolTip="Print the list in two columns (Ctrl+P)"/>
          </StackPanel>
          <StackPanel Orientation="Horizontal">
            <Button x:Name="BtnClearTicked" Content="Clear ticked" Style="{StaticResource Small}" ToolTip="Take the ticked items off the list"/>
            <Button x:Name="BtnUntick" Content="Untick all" Style="{StaticResource Small}" ToolTip="Untick everything, to use the list again"/>
            <Button x:Name="BtnUndo" Style="{StaticResource Small}" IsEnabled="False">
              <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE7A7;" FontFamily="Segoe MDL2 Assets" FontSize="12" VerticalAlignment="Center" Margin="0,1,6,0"/><TextBlock Text="Undo"/></StackPanel>
            </Button>
          </StackPanel>
        </DockPanel>
        <!-- The list -->
        <Border Style="{StaticResource Card}" Padding="14,2,4,12">
          <DockPanel>
          <StackPanel DockPanel.Dock="Top" Orientation="Horizontal" Margin="2,12,10,0">
            <TextBlock Text="Shop" VerticalAlignment="Center" Foreground="{Soft}" Margin="0,0,10,0"/>
            <ComboBox x:Name="CmbShop" Width="340" ToolTip="Sort this list in the order you walk round this shop"/>
          </StackPanel>
          <Grid>
            <ScrollViewer x:Name="ListScroll" VerticalScrollBarVisibility="Auto" Padding="0,0,10,0">
              <StackPanel x:Name="ListHost"/>
            </ScrollViewer>
            <StackPanel x:Name="ListEmpty" VerticalAlignment="Center" HorizontalAlignment="Center" Visibility="Collapsed" MaxWidth="380">
              <TextBlock Text="&#xE7BF;" FontFamily="Segoe MDL2 Assets" FontSize="40" Foreground="{Accent}" HorizontalAlignment="Center"/>
              <TextBlock Text="The list is empty" FontSize="17" FontWeight="SemiBold" HorizontalAlignment="Center" Margin="0,12,0,4"/>
              <TextBlock Text="Type an item in the box above and press Enter, or add your usual items from the right." Foreground="{Soft}" TextWrapping="Wrap" TextAlignment="Center"/>
            </StackPanel>
          </Grid>
          </DockPanel>
        </Border>
      </DockPanel>

      <!-- Usual items -->
      <Border Grid.Column="2" Style="{StaticResource Card}" Padding="14,12,4,12">
        <DockPanel>
          <StackPanel DockPanel.Dock="Top" Margin="0,0,10,0">
            <TextBlock x:Name="TxtUsualHead" Text="Usual items" FontSize="16" FontWeight="SemiBold"/>
            <TextBlock Style="{StaticResource Hint}" Margin="0,2,0,10" Text="Star an item on the list to add it here."/>
            <Button x:Name="BtnAddUsuals" Style="{StaticResource Accent}" Margin="0,0,0,8" HorizontalAlignment="Stretch">
              <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE735;" FontFamily="Segoe MDL2 Assets" FontSize="12" VerticalAlignment="Center" Margin="0,1,8,0"/><TextBlock Text="Add my usuals"/></StackPanel>
            </Button>
            <Button x:Name="BtnFromList" Content="Add from another list..." HorizontalAlignment="Stretch" Margin="0,0,0,10"/>
          </StackPanel>
          <ScrollViewer VerticalScrollBarVisibility="Auto" Padding="0,0,8,0">
            <StackPanel x:Name="UsualHost"/>
          </ScrollViewer>
        </DockPanel>
      </Border>
    </Grid>
  </DockPanel>
</Window>
'@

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

function Update-ListPicker {
    $ui = $script:UI
    $script:ListLoading = $true
    $ui.CmbList.Items.Clear()
    $sel = 0; $n = 0
    foreach ($l in ($script:Lists | Sort-Object Name)) {
        $ci = New-Object Windows.Controls.ComboBoxItem
        $ci.Content = $l.Name; $ci.Tag = $l.Id
        [void]$ui.CmbList.Items.Add($ci)
        if ($l.Id -eq $script:CurrentId) { $sel = $n }
        $n++
    }
    $ui.CmbList.SelectedIndex = $sel
    $ui.BtnDeleteList.IsEnabled = ($script:Lists.Count -gt 1)
    $script:ListLoading = $false
    Update-ShopPicker
}

function Update-ShopPicker {
    <# The Shop picker above the list: Any shop, your shops, and a way into Settings to add or change them. #>
    $ui = $script:UI
    $list = Get-CurrentList
    $shop = Get-ShopFor $list
    $script:ShopLoading = $true
    $ui.CmbShop.Items.Clear()
    $sel = 0; $n = 0
    foreach ($name in @(@($script:AnyShop) + @($script:Settings.Shops | ForEach-Object { $_.Name }))) {
        $ci = New-Object Windows.Controls.ComboBoxItem
        $ci.Content = $name
        $ci.Tag = if ($n -eq 0) { '' } else { $name }
        if ($shop -and $name -eq $shop.Name) { $sel = $n }
        [void]$ui.CmbShop.Items.Add($ci)
        $n++
    }
    $more = New-Object Windows.Controls.ComboBoxItem
    $more.Content = 'Add or change shops...'; $more.Tag = '*'; $more.Foreground = Get-Brush 'Soft'
    [void]$ui.CmbShop.Items.Add($more)
    $ui.CmbShop.SelectedIndex = $sel
    $script:ShopLoading = $false
}

function Update-SectionPicker {
    $ui = $script:UI
    $was = [string]$ui.CmbSection.SelectedItem
    $ui.CmbSection.Items.Clear()
    [void]$ui.CmbSection.Items.Add('Auto')
    foreach ($s in $script:Settings.Sections) { [void]$ui.CmbSection.Items.Add($s) }
    $ui.CmbSection.SelectedItem = if ($was -and $ui.CmbSection.Items.Contains($was)) { $was } else { 'Auto' }
}

function New-IconButton([string]$Glyph, [string]$Tip, [string]$Tag) {
    $b = New-Object Windows.Controls.Button
    $b.Style = $script:Window.FindResource('Icon')
    $b.Content = $Glyph; $b.ToolTip = $Tip; $b.Tag = $Tag
    return $b
}

function New-ItemRow {
    <# One item on the list: tick box, name (amount and note), usual star, remove. #>
    param([object]$Item)
    $row = New-Object Windows.Controls.Border
    $row.Padding = New-Object Windows.Thickness 6, 5, 4, 5
    $row.CornerRadius = New-Object Windows.CornerRadius 6
    $row.Background = [Windows.Media.Brushes]::Transparent
    $row.Tag = $Item.Id
    $g = New-Object Windows.Controls.Grid
    foreach ($wd in 'Auto', '*', 'Auto', 'Auto') { $c = New-Object Windows.Controls.ColumnDefinition; $c.Width = $wd; $g.ColumnDefinitions.Add($c) }

    $cb = New-Object Windows.Controls.CheckBox
    $cb.Style = $script:Window.FindResource('ItemTick')
    $cb.IsChecked = $Item.Ticked; $cb.Tag = $Item.Id
    $cb.VerticalAlignment = 'Center'; $cb.Margin = New-Object Windows.Thickness 0, 0, 12, 0
    $cb.ToolTip = if ($Item.Ticked) { 'Untick' } else { 'Tick it off' }
    $cb.Add_Click({ $id = $this.Tag; $on = [bool]$this.IsChecked; Invoke-Safely { if (Set-ItemTick (Get-CurrentList) $id $on) { Update-View } } })
    [Windows.Controls.Grid]::SetColumn($cb, 0); [void]$g.Children.Add($cb)

    $tb = New-Object Windows.Controls.TextBlock
    $tb.VerticalAlignment = 'Center'; $tb.TextTrimming = 'CharacterEllipsis'; $tb.FontSize = 15
    if ($Item.Qty) { $q = New-Object Windows.Documents.Run "$($Item.Qty) $([char]0x00D7) "; $q.FontWeight = 'SemiBold'; $q.Foreground = Get-Brush $(if ($Item.Ticked) { 'Soft' } else { 'Accent' }); $tb.Inlines.Add($q) }
    $tb.Inlines.Add((New-Object Windows.Documents.Run $Item.Name))
    if ($Item.Note) { $nr = New-Object Windows.Documents.Run "   $($Item.Note)"; $nr.Foreground = Get-Brush 'Soft'; $nr.FontSize = 13; $tb.Inlines.Add($nr) }
    if ($Item.Ticked) { $tb.TextDecorations = [Windows.TextDecorations]::Strikethrough; $tb.Foreground = Get-Brush 'Soft' }
    $tb.ToolTip = 'Double-click to change it. Right-click for more.'
    [Windows.Controls.Grid]::SetColumn($tb, 1); [void]$g.Children.Add($tb)

    $usual = Test-Usual $Item.Name
    $star = New-IconButton $(if ($usual) { [string][char]0xE735 } else { [string][char]0xE734 }) $(if ($usual) { 'One of your usual items: click to stop that' } else { 'Make it one of your usual items' }) $Item.Id
    if ($usual) { $star.Foreground = Get-Brush 'Gold' }
    $star.Add_Click({ $id = $this.Tag; Invoke-Safely { Switch-Usual $id } })
    [Windows.Controls.Grid]::SetColumn($star, 2); [void]$g.Children.Add($star)

    $del = New-IconButton ([string][char]0xE711) 'Take it off the list' $Item.Id
    $del.Add_Click({
            $id = $this.Tag
            Invoke-Safely {
                $l = Get-CurrentList
                $it = $l.Items | Where-Object { $_.Id -eq $id } | Select-Object -First 1
                if ($it) { Remove-ListItem $l @($it) $it.Name; Update-View; Set-Status "Took $($it.Name) off the list. Undo puts it back." }
            }
        })
    [Windows.Controls.Grid]::SetColumn($del, 3); [void]$g.Children.Add($del)

    $row.Child = $g
    $row.Add_MouseEnter({ $this.Background = Get-Brush 'Hover' })
    $row.Add_MouseLeave({ $this.Background = [Windows.Media.Brushes]::Transparent })
    $row.Add_MouseLeftButtonDown({ param($s, $e) if ($e.ClickCount -eq 2) { $e.Handled = $true; $id = $s.Tag; Invoke-Safely { Edit-ListItem $id } } })
    $row.Add_MouseRightButtonUp({ param($s, $e) $e.Handled = $true; Invoke-Safely { Show-ItemMenu $s } })
    return $row
}

function Show-ItemMenu([Windows.Controls.Border]$Row) {
    $id = [string]$Row.Tag
    $item = (Get-CurrentList).Items | Where-Object { $_.Id -eq $id } | Select-Object -First 1
    if (-not $item) { return }
    $menu = New-Object Windows.Controls.ContextMenu
    $rd = New-Object Windows.ResourceDictionary; $rd.MergedDictionaries.Add($script:Window.Resources); $menu.Resources = $rd
    $entries = @(
        @('Change...', 'Edit'),
        @($(if ($item.Ticked) { 'Untick' } else { 'Tick it off' }), 'Tick'),
        @($(if (Test-Usual $item.Name) { 'Not one of my usuals' } else { 'Make it a usual' }), 'Usual'),
        @('Take it off the list', 'Remove')
    )
    foreach ($e in $entries) {
        $mi = New-Object Windows.Controls.MenuItem
        $mi.Header = $e[0]; $mi.Tag = @{ Id = $id; Do = $e[1] }
        $mi.Add_Click({
                $a = $this.Tag
                Invoke-Safely {
                    $l = Get-CurrentList
                    $it = $l.Items | Where-Object { $_.Id -eq $a.Id } | Select-Object -First 1
                    if (-not $it) { return }
                    switch ($a.Do) {
                        'Edit' { Edit-ListItem $a.Id }
                        'Tick' { [void](Set-ItemTick $l $a.Id (-not $it.Ticked)); Update-View }
                        'Usual' { Switch-Usual $a.Id }
                        'Remove' { Remove-ListItem $l @($it) $it.Name; Update-View; Set-Status "Took $($it.Name) off the list. Undo puts it back." }
                    }
                }
            })
        [void]$menu.Items.Add($mi)
    }
    $menu.PlacementTarget = $Row; $menu.Placement = 'MousePoint'
    $menu.IsOpen = $true
}

function Switch-Usual([string]$Id) {
    $l = Get-CurrentList
    $it = $l.Items | Where-Object { $_.Id -eq $Id } | Select-Object -First 1
    if (-not $it) { return }
    $now = -not (Test-Usual $it.Name)
    $k = Get-NameKey $it.Name
    if ($script:History.ContainsKey($k)) { $script:History[$k].Usual = $now; $script:History[$k].Section = $it.Section }
    else { $script:History[$k] = [pscustomobject]@{ Name = $it.Name; Section = $it.Section; Usual = $now; Count = 1 } }
    Save-AppData
    Update-View
    Set-Status $(if ($now) { "$($it.Name) is one of your usual items now." } else { "$($it.Name) isn't one of your usual items any more." })
}

function Update-View {
    <# Redraws the list, the counts, the usual items and the buttons. #>
    $ui = $script:UI
    if (-not $ui) { return }
    $list = Get-CurrentList
    $map = Get-AisleMap $list
    $items = @(Get-SortedItem $list $map)
    $ticked = @($items | Where-Object { $_.Ticked }).Count
    $ui.TxtListName.Text = $list.Name
    $ui.TxtSummary.Text = ('{0} {1}, {2} ticked' -f $items.Count, $(if ($items.Count -eq 1) { 'item' } else { 'items' }), $ticked)
    $offset = $ui.ListScroll.VerticalOffset
    $ui.ListHost.Children.Clear()
    $last = $null
    $card = $null
    foreach ($i in $items) {
        $s = Get-AisleLabel $map $i
        if ($s -ne $last) {
            $mine = @($items | Where-Object { (Get-AisleLabel $map $_) -eq $s })
            $left = @($mine | Where-Object { -not $_.Ticked }).Count
            $head = New-Object Windows.Controls.DockPanel
            $head.Margin = New-Object Windows.Thickness 2, 14, 6, 4
            $cnt = New-Object Windows.Controls.TextBlock
            $cnt.Text = if ($left -eq $mine.Count) { "$left" } else { "$left of $($mine.Count) to get" }
            $cnt.Foreground = Get-Brush 'Soft'; $cnt.FontSize = 12; $cnt.VerticalAlignment = 'Bottom'
            [Windows.Controls.DockPanel]::SetDock($cnt, 'Right'); [void]$head.Children.Add($cnt)
            $t = New-Object Windows.Controls.TextBlock
            $t.Text = $s.ToUpperInvariant(); $t.FontWeight = 'SemiBold'; $t.FontSize = 12.5; $t.Foreground = Get-Brush 'Accent'
            [void]$head.Children.Add($t)
            [void]$ui.ListHost.Children.Add($head)
            $card = New-Object Windows.Controls.Border
            $card.BorderBrush = Get-Brush 'Line'; $card.BorderThickness = New-Object Windows.Thickness 0, 1, 0, 0
            $card.Padding = New-Object Windows.Thickness 0, 3, 0, 0
            $stack = New-Object Windows.Controls.StackPanel
            $card.Child = $stack
            [void]$ui.ListHost.Children.Add($card)
            $last = $s
        }
        [void]$card.Child.Children.Add((New-ItemRow $i))
    }
    $ui.ListEmpty.Visibility = if ($items.Count) { 'Collapsed' } else { 'Visible' }
    $ui.ListScroll.ScrollToVerticalOffset($offset)
    $ui.BtnClearTicked.IsEnabled = ($ticked -gt 0)
    $ui.BtnUntick.IsEnabled = ($ticked -gt 0)
    $ui.BtnUndo.IsEnabled = [bool]$script:Undo
    $ui.BtnUndo.ToolTip = if ($script:Undo) { "Put back: $($script:Undo.What) (Ctrl+Z)" } else { 'Nothing to undo' }
    Update-Usuals $list
}

function Update-Usuals([object]$List) {
    $ui = $script:UI
    $ui.UsualHost.Children.Clear()
    $order = @{}; $n = 0
    foreach ($s in $script:Settings.Sections) { $order[$s] = $n++ }
    $usuals = @($script:History.Values | Where-Object { $_.Usual } | Sort-Object @{ e = { $order[(Get-SectionOf $_.Section)] } }, Name)
    $have = @{}
    foreach ($i in $List.Items) { if (-not $i.Ticked) { $have[(Get-NameKey $i.Name)] = $true } }
    $missing = 0
    foreach ($u in $usuals) {
        $on = $have.ContainsKey((Get-NameKey $u.Name))
        if (-not $on) { $missing++ }
        $row = New-Object Windows.Controls.DockPanel
        $row.Margin = New-Object Windows.Thickness 0, 1, 0, 1
        $star = New-IconButton ([string][char]0xE735) 'Stop this being a usual item' (Get-NameKey $u.Name)
        $star.Foreground = Get-Brush 'Gold'
        $star.Add_Click({ $k = $this.Tag; Invoke-Safely { if ($script:History.ContainsKey($k)) { $script:History[$k].Usual = $false; Save-AppData; Update-View; Set-Status "$($script:History[$k].Name) isn't one of your usual items any more." } } })
        [Windows.Controls.DockPanel]::SetDock($star, 'Left'); [void]$row.Children.Add($star)
        $add = New-Object Windows.Controls.Button
        $add.Style = $script:Window.FindResource('Small')
        $add.Margin = New-Object Windows.Thickness 6, 0, 0, 0
        $add.Content = if ($on) { 'On list' } else { 'Add' }
        $add.IsEnabled = -not $on
        $add.Tag = Get-NameKey $u.Name
        $add.Add_Click({
                $k = $this.Tag
                Invoke-Safely {
                    $e = $script:History[$k]
                    if ($e) { $msg = Add-ToList (Get-CurrentList) $e.Name '' '' (Get-SectionOf $e.Section); Update-View; Set-Status $msg 'Good' }
                }
            })
        [Windows.Controls.DockPanel]::SetDock($add, 'Right'); [void]$row.Children.Add($add)
        $txt = New-Object Windows.Controls.StackPanel
        $txt.VerticalAlignment = 'Center'
        $nm = New-Object Windows.Controls.TextBlock; $nm.Text = $u.Name; $nm.TextTrimming = 'CharacterEllipsis'
        if ($on) { $nm.Foreground = Get-Brush 'Soft' }
        $sc = New-Object Windows.Controls.TextBlock; $sc.Text = Get-SectionOf $u.Section; $sc.Foreground = Get-Brush 'Soft'; $sc.FontSize = 11.5
        [void]$txt.Children.Add($nm); [void]$txt.Children.Add($sc)
        [void]$row.Children.Add($txt)
        [void]$ui.UsualHost.Children.Add($row)
    }
    if (-not $usuals.Count) {
        $none = New-Object Windows.Controls.TextBlock
        $none.Text = 'No usual items yet. Click the star beside anything on the list that you buy most weeks.'
        $none.TextWrapping = 'Wrap'; $none.Foreground = Get-Brush 'Soft'; $none.Margin = New-Object Windows.Thickness 0, 4, 10, 0
        [void]$ui.UsualHost.Children.Add($none)
    }
    $ui.TxtUsualHead.Text = if ($usuals.Count) { "Usual items ($($usuals.Count))" } else { 'Usual items' }
    $ui.BtnAddUsuals.IsEnabled = ($missing -gt 0)
    $ui.BtnAddUsuals.ToolTip = if ($missing) { "Add the $missing usual $(if ($missing -eq 1) { 'item' } else { 'items' }) that aren't on the list" } else { 'All your usual items are on the list' }
}

function Update-ShareChip {
    $ui = $script:UI
    if (-not $ui) { return }
    if ($script:Server -and $script:Server.Running) {
        $url = Get-ShareUrl
        $ui.TxtShare.Text = if ($url) { "Sharing $((Get-CurrentList).Name) on the Wi-Fi at $url" } else { 'Sharing on the Wi-Fi (no home network found)' }
        $ui.ShareChip.Visibility = 'Visible'
    } else { $ui.ShareChip.Visibility = 'Collapsed' }
}

function Get-Suggestion([string]$Typed) {
    <# Items you've had before (and everyday items) that start with, or contain, what's typed. #>
    $k = Get-NameKey $Typed
    if ($k.Length -lt 1) { return @() }
    $found = New-Object Collections.Generic.List[object]
    $seen = @{}
    $hist = @($script:History.Values | Sort-Object @{ e = { -[int]$_.Usual } }, @{ e = { -$_.Count } }, Name)
    foreach ($pass in 1, 2) {
        foreach ($e in $hist) {
            $ek = Get-NameKey $e.Name
            if ($seen.ContainsKey($ek)) { continue }
            $hit = if ($pass -eq 1) { $ek.StartsWith($k) } else { $ek.Contains($k) -or $ek.Contains(" $k") }
            if ($hit) { $seen[$ek] = $true; $found.Add([pscustomobject]@{ Name = $e.Name; Section = (Get-SectionOf $e.Section); Star = $(if ($e.Usual) { [string][char]0xE735 } else { '' }) }) }
        }
        if ($found.Count -ge 8) { break }
        foreach ($sk in ($script:Starter.Keys | Sort-Object)) {
            if ($seen.ContainsKey($sk)) { continue }
            $hit = if ($pass -eq 1) { $sk.StartsWith($k) } else { $sk.Contains(" $k") }
            if ($hit) { $seen[$sk] = $true; $found.Add([pscustomobject]@{ Name = (Format-ItemName $sk); Section = (Get-SectionOf $script:Starter[$sk]); Star = '' }) }
            if ($found.Count -ge 8) { break }
        }
        if ($found.Count -ge 8) { break }
    }
    return @($found | Select-Object -First 8)
}

function Update-Suggest {
    $ui = $script:UI
    $parsed = ConvertFrom-ItemText $ui.TxtAdd.Text
    $list = @()
    if ($parsed.Name) { $list = @(Get-Suggestion $parsed.Name) }
    # Not worth showing when the only suggestion is exactly what's typed.
    if ($list.Count -eq 1 -and (Get-NameKey $list[0].Name) -eq (Get-NameKey $parsed.Name)) { $list = @() }
    $ui.LstSuggest.ItemsSource = $list
    $ui.LstSuggest.SelectedIndex = -1
    $ui.PopSuggest.IsOpen = ($list.Count -gt 0 -and $ui.TxtAdd.IsKeyboardFocused)
    if ($parsed.Name) {
        $sec = if ([string]$ui.CmbSection.SelectedItem -ne 'Auto') { [string]$ui.CmbSection.SelectedItem } else { Find-Section $parsed.Name }
        $bits = @("Goes in $sec")
        if ($parsed.Qty) { $bits += "how many: $($parsed.Qty)" }
        if ($parsed.Note) { $bits += "note: $($parsed.Note)" }
        $ui.TxtAddInfo.Text = ($bits -join '  ' + [char]0x00B7 + '  ') + '.   Press Enter to add.'
    } else {
        $ui.TxtAddInfo.Text = 'Press Enter to add. Shopping List remembers the aisle of everything you add.'
    }
}

function Add-FromBox {
    <# Adds what's in the quick-add box (or the picked suggestion). #>
    param([string]$UseName)
    $ui = $script:UI
    $parsed = ConvertFrom-ItemText $ui.TxtAdd.Text
    $name = if ($UseName) { $UseName } else { $parsed.Name }
    if (-not $name) { Set-Status 'Type an item first.'; return }
    $sec = [string]$ui.CmbSection.SelectedItem
    if ($sec -eq 'Auto' -or -not $sec) { $sec = Find-Section $name }
    $msg = Add-ToList (Get-CurrentList) $name $parsed.Qty $parsed.Note $sec
    $ui.PopSuggest.IsOpen = $false
    $ui.TxtAdd.Clear()
    $ui.CmbSection.SelectedItem = 'Auto'
    Update-View
    Set-Status $msg 'Good'
    [void]$ui.TxtAdd.Focus()
}

function Select-List([string]$Id) {
    $script:CurrentId = $Id
    $script:Settings.CurrentList = $Id
    Save-AppSetting
    Update-ListPicker
    Update-View
    Update-PhoneShare
    Update-ShareChip
}
#endregion SCREEN

# ---------------------------------------------------------------------------
#  Start
# ---------------------------------------------------------------------------
$script:StartLook = $script:Settings.Look
$script:Undo = $null
try {
    Read-AppData
    $script:CurrentId = $script:Settings.CurrentList
    [void](Get-CurrentList)
    $window = New-XamlWindow $mainXaml
    $script:Window = $window
    $window.Title = "$script:AppName v$script:AppVersion"   # name and version, so the title bar always shows which build is running
    $area = [Windows.SystemParameters]::WorkArea
    $window.Width  = [Math]::Min($area.Width, 1260)
    $window.Height = [Math]::Min($area.Height, 880)
    $saved = @("$($script:Settings.Window)" -split ',' | Where-Object { $_ -ne '' })
    if ($saved.Count -ge 4) {
        $l = [double]$saved[0]; $tp = [double]$saved[1]; $wd = [double]$saved[2]; $ht = [double]$saved[3]
        $vs = [Windows.SystemParameters]::VirtualScreenWidth; $vh = [Windows.SystemParameters]::VirtualScreenHeight
        $vl = [Windows.SystemParameters]::VirtualScreenLeft; $vt = [Windows.SystemParameters]::VirtualScreenTop
        if ($wd -ge 760 -and $ht -ge 500 -and $l -ge $vl - 50 -and $tp -ge $vt - 50 -and $l + 200 -le $vl + $vs -and $tp + 100 -le $vt + $vh) {
            if ($script:Settings.WindowSize -ne '2') {
                # One-off for v1.02: a size saved by an older version grows to the new default (never shrinks),
                # keeping its place but moved back if it would now run off the screen.
                $wd = [Math]::Max($wd, [Math]::Min($area.Width, 1260)); $ht = [Math]::Max($ht, [Math]::Min($area.Height, 880))
                if ($l + $wd -gt $area.Right) { $l = [Math]::Max($area.Left, $area.Right - $wd) }
                if ($tp + $ht -gt $area.Bottom) { $tp = [Math]::Max($area.Top, $area.Bottom - $ht) }
            }
            $window.WindowStartupLocation = 'Manual'; $window.Left = $l; $window.Top = $tp; $window.Width = $wd; $window.Height = $ht
            if ($saved.Count -ge 5 -and $saved[4] -eq '1') { $window.WindowState = 'Maximized' }
        }
    }
    $script:Settings.WindowSize = '2'
    if ($script:AppIcon) { $window.Icon = $script:AppIcon }
    $ui = @{}
    foreach ($n in 'ImgLogo', 'TxtListName', 'TxtSummary', 'CmbList', 'BtnNewList', 'BtnRenameList', 'BtnDeleteList', 'BtnSend', 'ShareChip', 'TxtShare', 'BtnStopShare', 'BtnShowShare',
                   'BtnSettings', 'BtnHelp', 'BtnAbout', 'TxtStatus', 'TxtAdd', 'TxtAddHint', 'BtnClearAdd', 'CmbSection', 'BtnAdd', 'TxtAddInfo', 'PopSuggest', 'LstSuggest',
                   'BtnCopyText', 'BtnPrint', 'BtnClearTicked', 'BtnUntick', 'BtnUndo', 'CmbShop', 'ListScroll', 'ListHost', 'ListEmpty', 'TxtUsualHead', 'BtnAddUsuals', 'BtnFromList', 'UsualHost') { $ui[$n] = $window.FindName($n) }
    $script:UI = $ui
    $ui.ImgLogo.Source = Get-AssetImage 'Shopping-List.png'
    $ui.PopSuggest.PlacementTarget = $ui.TxtAdd
    $ui.PopSuggest.Add_Opened({ $script:UI.PopSuggest.Child.MinWidth = $script:UI.TxtAdd.ActualWidth })
    Update-SectionPicker
    Update-ListPicker

    # The quick-add box
    $ui.TxtAdd.Add_TextChanged({
            $u = $script:UI
            $u.BtnClearAdd.IsEnabled = [bool]$u.TxtAdd.Text
            $u.TxtAddHint.Visibility = if ($u.TxtAdd.Text) { 'Collapsed' } else { 'Visible' }
            Invoke-Safely { Update-Suggest }
        })
    $ui.TxtAdd.Add_PreviewKeyDown({
            param($s, $e)
            $u = $script:UI
            $count = @($u.LstSuggest.ItemsSource).Count
            switch ($e.Key) {
                'Down' { if ($u.PopSuggest.IsOpen -and $count) { $e.Handled = $true; $u.LstSuggest.SelectedIndex = [Math]::Min($count - 1, $u.LstSuggest.SelectedIndex + 1); $u.LstSuggest.ScrollIntoView($u.LstSuggest.SelectedItem) } }
                'Up' { if ($u.PopSuggest.IsOpen -and $count) { $e.Handled = $true; $u.LstSuggest.SelectedIndex = [Math]::Max(-1, $u.LstSuggest.SelectedIndex - 1) } }
                'Escape' { $e.Handled = $true; if ($u.PopSuggest.IsOpen) { $u.PopSuggest.IsOpen = $false } else { $u.TxtAdd.Clear() } }
                'Return' {
                    $e.Handled = $true
                    $pick = if ($u.PopSuggest.IsOpen -and $u.LstSuggest.SelectedIndex -ge 0) { $u.LstSuggest.SelectedItem.Name } else { $null }
                    Invoke-Safely { Add-FromBox $pick }
                }
            }
        })
    $ui.LstSuggest.Add_PreviewMouseLeftButtonUp({
            $u = $script:UI
            if ($u.LstSuggest.SelectedItem) { $n = $u.LstSuggest.SelectedItem.Name; Invoke-Safely { Add-FromBox $n } }
        })
    $ui.BtnClearAdd.Add_Click({ $script:UI.TxtAdd.Clear(); [void]$script:UI.TxtAdd.Focus() })
    $ui.BtnAdd.Add_Click({ Invoke-Safely { Add-FromBox } })
    $ui.CmbSection.Add_SelectionChanged({ if ($script:UI.TxtAdd.Text) { Invoke-Safely { Update-Suggest } } })

    # Lists
    $ui.CmbList.Add_SelectionChanged({
            if ($script:ListLoading -or -not $script:UI.CmbList.SelectedItem) { return }
            $id = [string]$script:UI.CmbList.SelectedItem.Tag
            if ($id -ne $script:CurrentId) { Invoke-Safely { Select-List $id; Set-Status "Showing $((Get-CurrentList).Name)." } }
        })
    $ui.CmbShop.Add_SelectionChanged({
            if ($script:ShopLoading -or -not $script:UI.CmbShop.SelectedItem) { return }
            $tag = [string]$script:UI.CmbShop.SelectedItem.Tag
            $l = Get-CurrentList
            if ($tag -eq '*') {
                Update-ShopPicker
                $script:SettingsShop = $l.Shop
                [void]$script:Window.Dispatcher.BeginInvoke([Action] { Invoke-Safely { Show-Settings $script:SettingsShop } })
                return
            }
            if ($tag -ne $l.Shop) { Invoke-Safely { Set-ListShop $l $tag } }
        })
    $script:ListNameCheck = {
        param($t)
        if ($t.Length -gt 40) { return 'Keep it under 40 letters.' }
        if ($script:Lists | Where-Object { $_.Name -eq $t -and $_.Id -ne $script:RenamingId }) { return 'You already have a list called that.' }
        return $null
    }
    $ui.BtnNewList.Add_Click({
            $script:RenamingId = $null
            $name = Read-AppText -Title 'New list' -Prompt 'Name for the new list (for example Aldi, or Christmas)' -OkText 'Make it' -Check $script:ListNameCheck
            if ($name) {
                Invoke-Safely {
                    $l = New-ShoppingList $name
                    [void]$script:Lists.Add($l)
                    Save-AppData $l
                    Select-List $l.Id
                    Set-Status "Made a new list: $name." 'Good'
                    [void]$script:UI.TxtAdd.Focus()
                }
            }
        })
    $ui.BtnRenameList.Add_Click({
            $l = Get-CurrentList
            $script:RenamingId = $l.Id
            $name = Read-AppText -Title 'Rename list' -Prompt "New name for $($l.Name)" -Value $l.Name -OkText 'Rename' -Check $script:ListNameCheck
            $script:RenamingId = $null
            if ($name -and $name -ne $l.Name) { Invoke-Safely { $old = $l.Name; $l.Name = $name; Save-AppData $l; Update-ListPicker; Update-View; Update-ShareChip; Set-Status "Renamed $old to $name." 'Good' } }
        })
    $ui.BtnDeleteList.Add_Click({
            $l = Get-CurrentList
            if ($script:Lists.Count -le 1) { [void](Show-AppMessage 'You need at least one list, so this one can''t be deleted. Clear ticked or take items off instead.'); return }
            $n = $l.Items.Count
            $ok = Show-AppMessage -Text ("Delete the list $($l.Name)" + $(if ($n) { " and the $n $(if ($n -eq 1) { 'item' } else { 'items' }) on it" } else { '' }) + '? This can''t be undone. Your usual items are kept.') -Title 'Delete list' -YesText 'Delete' -NoText 'Keep it'
            if ($ok) {
                Invoke-Safely {
                    $script:Lists.Remove($l)
                    if ($script:Undo -and $script:Undo.ListId -eq $l.Id) { $script:Undo = $null }
                    $next = ($script:Lists | Sort-Object Name | Select-Object -First 1)
                    Save-AppData
                    Select-List $next.Id
                    Set-Status "Deleted the list $($l.Name)."
                }
            }
        })

    # Tools for the list
    $ui.BtnClearTicked.Add_Click({
            Invoke-Safely {
                $l = Get-CurrentList
                $t = @($l.Items | Where-Object { $_.Ticked })
                if (-not $t.Count) { Set-Status 'Nothing is ticked.'; return }
                $what = if ($t.Count -eq 1) { $t[0].Name } else { "$($t.Count) ticked items" }
                Remove-ListItem $l $t $what
                Update-View
                Set-Status "Took $what off the list. Undo puts $(if ($t.Count -eq 1) { 'it' } else { 'them' }) back." 'Good'
            }
        })
    $ui.BtnUntick.Add_Click({
            Invoke-Safely {
                $l = Get-CurrentList
                $n = 0
                foreach ($i in $l.Items) { if ($i.Ticked) { $i.Ticked = $false; $i.TickedAt = 0; $n++ } }
                if ($n) { Save-AppData $l; Update-View; Set-Status "Unticked $n $(if ($n -eq 1) { 'item' } else { 'items' })." }
            }
        })
    $ui.BtnUndo.Add_Click({ Invoke-Safely { Undo-Remove } })
    $ui.BtnCopyText.Add_Click({
            Invoke-Safely {
                $l = Get-CurrentList
                if (Set-ClipText (Get-ListText $l ($script:Settings.SkipTicked -eq 'True'))) { Set-Status "Copied $($l.Name) as text. Paste it with Ctrl+V." 'Good' }
            }
        })
    $ui.BtnPrint.Add_Click({ Invoke-Safely { Out-PrintedList (Get-CurrentList) ($script:Settings.SkipTicked -eq 'True') } })

    # Usual items
    $ui.BtnAddUsuals.Add_Click({
            Invoke-Safely {
                $l = Get-CurrentList
                $have = @{}
                foreach ($i in $l.Items) { if (-not $i.Ticked) { $have[(Get-NameKey $i.Name)] = $true } }
                $n = 0
                foreach ($u in @($script:History.Values | Where-Object { $_.Usual })) {
                    if ($have.ContainsKey((Get-NameKey $u.Name))) { continue }
                    [void](Add-ToList $l $u.Name '' '' (Get-SectionOf $u.Section) -NoSave); $n++
                }
                if ($n) { Save-AppData $l }
                Update-View
                Set-Status $(if ($n) { "Added $n usual $(if ($n -eq 1) { 'item' } else { 'items' })." } else { 'All your usual items are already on the list.' }) 'Good'
            }
        })
    $ui.BtnFromList.Add_Click({ Invoke-Safely { Add-FromOtherList } })

    # Send to phone, sharing
    $ui.BtnSend.Add_Click({ Invoke-Safely { Show-SendToPhone } })
    $ui.BtnShowShare.Add_Click({ Invoke-Safely { Show-SendToPhone 'Wifi' } })
    $ui.BtnStopShare.Add_Click({ Stop-PhoneShare; Set-Status 'Stopped sharing on the Wi-Fi.' })

    $ui.BtnSettings.Add_Click({ Invoke-Safely { Show-Settings } })
    $ui.BtnHelp.Add_Click({ Show-Help })
    $ui.BtnAbout.Add_Click({ Show-About -Owner $script:Window })
    $window.Add_PreviewKeyDown({
            param($s, $e)
            $ctrl = [Windows.Input.Keyboard]::Modifiers -band [Windows.Input.ModifierKeys]::Control
            $inBox = [Windows.Input.Keyboard]::FocusedElement -is [Windows.Controls.TextBox]
            if ($e.Key -eq 'F1') { $e.Handled = $true; Show-Help }
            elseif ($ctrl -and $e.Key -eq 'Z' -and -not ($inBox -and $script:UI.TxtAdd.Text)) { $e.Handled = $true; Invoke-Safely { Undo-Remove } }
            elseif ($ctrl -and $e.Key -eq 'P') { $e.Handled = $true; Invoke-Safely { Out-PrintedList (Get-CurrentList) ($script:Settings.SkipTicked -eq 'True') } }
        })

    $window.Add_ContentRendered({
            Invoke-Safely {
                Update-View
                if ($script:LoadProblem) { Set-Status $script:LoadProblem 'Bad' }
                else { Set-Status 'Type an item and press Enter. Send to phone gets the list onto your phone.' }
                if ($script:Settings.ShareOnStart -eq 'True') {
                    $problem = Start-PhoneShare
                    if ($problem) { Set-Status $problem 'Warn' }
                }
                [void]$script:UI.TxtAdd.Focus()
                if ($env:SL_TEST_HOOK) { . $env:SL_TEST_HOOK }
            }
        })
    $window.Add_Closing({
            $b = $script:Window.RestoreBounds
            if ($b.Width -gt 0 -and $b.Height -gt 0) {
                $script:Settings.Window = '{0},{1},{2},{3},{4}' -f [int]$b.Left, [int]$b.Top, [int]$b.Width, [int]$b.Height, $(if ($script:Window.WindowState -eq 'Maximized') { 1 } else { 0 })
            }
            $script:Settings.CurrentList = $script:CurrentId
            Save-AppSetting
            Stop-PhoneShare
        })
    Write-AppLog "Started v$script:AppVersion from $script:ProgramDir"
    [void]$window.ShowDialog()
} catch {
    $inner = $_.Exception.InnerException
    $where = if ($inner -and $inner.ErrorRecord) { $inner.ErrorRecord.InvocationInfo.PositionMessage + ' ' + $inner.ErrorRecord.ScriptStackTrace } else { $_.InvocationInfo.PositionMessage }
    Write-AppLog "Error: $($_.Exception.Message) $where"
    [void](Show-AppMessage "$script:AppName couldn't start:`n`n$($_.Exception.Message)`n`nDetails are in $script:LogPath" -Owner $null)
    exit 1
}
