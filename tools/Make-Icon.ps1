<#
.SYNOPSIS
    Draws Shopping List's icon: a white shopping basket with a tick, on a solid rounded tile in the app's colour.

.DESCRIPTION
    Writes assets\Shopping-List.ico (16, 20, 24, 32, 40, 48, 64 and 256 pixels, each drawn at its own size
    so small ones stay sharp) and assets\Shopping-List.png (256 pixels, for the README and About box).
    The tile fills the whole square, so the taskbar icon is full size and solid. Sizes up to 64 px are
    stored as plain 32-bit bitmaps (the taskbar can show small PNG entries blank or washed out); 256 px
    is a PNG. Run it again with -Colour when the app's colour changes ($script:AccentColour in
    src\Shopping-List.ps1). Needs Windows PowerShell (STA), as WPF draws it.

.EXAMPLE
    .\tools\Make-Icon.ps1 -Colour '#4F6FD0'

.NOTES
    Copyright (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
#>

#Requires -Version 5.1
[CmdletBinding()]
param(
    [ValidatePattern('^#[0-9A-Fa-f]{6}$')][string]$Colour = '#4F6FD0',
    [string]$OutDir
)

$ErrorActionPreference = 'Stop'
if (-not $OutDir) { $OutDir = Join-Path (Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)) 'assets' }
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

$base = [Windows.Media.ColorConverter]::ConvertFromString($Colour)
$light = [Windows.Media.Color]::FromRgb([Math]::Min(255, $base.R + 26), [Math]::Min(255, $base.G + 26), [Math]::Min(255, $base.B + 26))
$tileBrush = New-Object Windows.Media.LinearGradientBrush $light, $base, 90
$tileBrush.Freeze()
$accent = New-Object Windows.Media.SolidColorBrush $base
$accent.Freeze()

function New-IconPixels([int]$Size) {
    <# Draws on a 256-unit grid, scaled to the size. Small sizes get thicker lines so they still read. #>
    $s = $Size / 256.0
    $small = $Size -le 24
    $dv = New-Object Windows.Media.DrawingVisual
    $dc = $dv.RenderOpen()
    $dc.PushTransform((New-Object Windows.Media.ScaleTransform $s, $s))
    $r = if ($small) { 36 } else { 50 }
    $dc.DrawRoundedRectangle($tileBrush, $null, (New-Object Windows.Rect 0, 0, 256, 256), $r, $r)

    $white = [Windows.Media.Brushes]::White
    # Handle: a half ring over the basket.
    $hw = if ($small) { 26 } else { 18 }
    $pen = New-Object Windows.Media.Pen $white, $hw
    $pen.StartLineCap = 'Round'; $pen.EndLineCap = 'Round'
    $arc = [Windows.Media.Geometry]::Parse('M 74,112 A 54,54 0 0 1 182,112')
    $dc.DrawGeometry($null, $pen, $arc)
    # Rim and basket body.
    $rimTop = if ($small) { 100 } else { 104 }
    $dc.DrawRoundedRectangle($white, $null, (New-Object Windows.Rect 30, $rimTop, 196, 30), 12, 12)
    $body = [Windows.Media.Geometry]::Parse('M 44,128 L 212,128 L 194,206 Q 191,220 176,220 L 80,220 Q 65,220 62,206 Z')
    $dc.DrawGeometry($white, $null, $body)
    # The tick, cut in the app's colour.
    $tw = if ($small) { 26 } else { 20 }
    $tp = New-Object Windows.Media.Pen $accent, $tw
    $tp.StartLineCap = 'Round'; $tp.EndLineCap = 'Round'; $tp.LineJoin = 'Round'
    $dc.DrawGeometry($null, $tp, [Windows.Media.Geometry]::Parse('M 94,170 L 118,193 L 164,146'))
    $dc.Pop()
    $dc.Close()
    $bmp = New-Object Windows.Media.Imaging.RenderTargetBitmap $Size, $Size, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($dv)
    return $bmp
}

function ConvertTo-IcoBitmap([Windows.Media.Imaging.BitmapSource]$Bmp) {
    <# A plain 32-bit bitmap entry (BITMAPINFOHEADER, rows bottom-up, then an empty AND mask). #>
    $size = $Bmp.PixelWidth
    $stride = $size * 4
    $px = New-Object byte[] ($stride * $size)
    $Bmp.CopyPixels($px, $stride, 0)
    $mask = [int]([math]::Ceiling($size / 32.0) * 4) * $size
    $ms = New-Object IO.MemoryStream; $w = New-Object IO.BinaryWriter $ms
    $w.Write([uint32]40); $w.Write([int32]$size); $w.Write([int32]($size * 2)); $w.Write([uint16]1); $w.Write([uint16]32)
    $w.Write([uint32]0); $w.Write([uint32]($px.Length + $mask)); $w.Write([int32]0); $w.Write([int32]0); $w.Write([uint32]0); $w.Write([uint32]0)
    for ($y = $size - 1; $y -ge 0; $y--) { $w.Write($px, $y * $stride, $stride) }
    $w.Write((New-Object byte[] $mask))
    $w.Flush()
    return , $ms.ToArray()
}

function ConvertTo-Png([Windows.Media.Imaging.BitmapSource]$Bmp) {
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($Bmp))
    $ms = New-Object IO.MemoryStream
    $enc.Save($ms)
    return , $ms.ToArray()
}

$sizes = 16, 20, 24, 32, 40, 48, 64, 256
$entries = foreach ($sz in $sizes) {
    $bmp = New-IconPixels $sz
    if ($sz -eq 256) {
        $png = ConvertTo-Png $bmp
        [IO.File]::WriteAllBytes((Join-Path $OutDir 'Shopping-List.png'), $png)
        , $png
    } else { , (ConvertTo-IcoBitmap $bmp) }
}
$out = New-Object IO.MemoryStream
$bw = New-Object IO.BinaryWriter $out
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $d = if ($sizes[$i] -ge 256) { 0 } else { $sizes[$i] }
    $bw.Write([byte]$d); $bw.Write([byte]$d); $bw.Write([byte]0); $bw.Write([byte]0)
    $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$entries[$i].Length); $bw.Write([uint32]$offset)
    $offset += $entries[$i].Length
}
foreach ($e in $entries) { $bw.Write([byte[]]$e) }
$bw.Flush()
[IO.File]::WriteAllBytes((Join-Path $OutDir 'Shopping-List.ico'), $out.ToArray())
# The phone list page (docs\phone, served by GitHub Pages) uses the same picture for its home-screen icon.
$phone = Join-Path (Split-Path $OutDir -Parent) 'docs\phone'
if (Test-Path -LiteralPath $phone) { Copy-Item -LiteralPath (Join-Path $OutDir 'Shopping-List.png') -Destination (Join-Path $phone 'icon.png') -Force }
Write-Output "Shopping-List.ico ($($sizes -join ', ') px) and Shopping-List.png in $OutDir, colour $Colour"
