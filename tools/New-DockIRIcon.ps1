# Generates DockIR.ico (16-256 px, PNG-compressed entries) with System.Drawing.
#   powershell -ExecutionPolicy Bypass -File tools\New-DockIRIcon.ps1
Add-Type -AssemblyName System.Drawing

function New-RoundRect([float]$x, [float]$y, [float]$w, [float]$h, [float]$r) {
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = 2 * $r
    $p.AddArc($x, $y, $d, $d, 180, 90)
    $p.AddArc($x + $w - $d, $y, $d, $d, 270, 90)
    $p.AddArc($x + $w - $d, $y + $h - $d, $d, $d, 0, 90)
    $p.AddArc($x, $y + $h - $d, $d, $d, 90, 90)
    $p.CloseFigure()
    $p
}

function New-IconBitmap([int]$size) {
    $bmp = New-Object System.Drawing.Bitmap $size, $size, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $g.PixelOffsetMode = 'HighQuality'
    $s = $size / 256.0

    # background tile
    $bg = New-RoundRect (4 * $s) (4 * $s) (248 * $s) (248 * $s) (52 * $s)
    $brush = New-Object System.Drawing.Drawing2D.LinearGradientBrush (New-Object System.Drawing.PointF 0, 0), (New-Object System.Drawing.PointF 0, $size), ([System.Drawing.Color]::FromArgb(255, 37, 99, 235)), ([System.Drawing.Color]::FromArgb(255, 30, 58, 138))
    $g.FillPath($brush, $bg)

    # TV
    $white = [System.Drawing.Color]::White
    $tv = New-RoundRect (40 * $s) (78 * $s) (150 * $s) (104 * $s) (14 * $s)
    $g.FillPath((New-Object System.Drawing.SolidBrush $white), $tv)
    $screen = New-RoundRect (52 * $s) (90 * $s) (126 * $s) (80 * $s) (6 * $s)
    $g.FillPath((New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(255, 30, 58, 138))), $screen)
    $pen = New-Object System.Drawing.Pen $white, ([Math]::Max(1.5, 12 * $s))
    $pen.StartCap = 'Round'; $pen.EndCap = 'Round'
    $g.DrawLine($pen, 115 * $s, 184 * $s, 115 * $s, 204 * $s)
    $g.DrawLine($pen, 85 * $s, 206 * $s, 145 * $s, 206 * $s)

    # input arrow on the screen
    $arrow = New-Object System.Drawing.Pen $white, ([Math]::Max(1.5, 11 * $s))
    $arrow.StartCap = 'Round'; $arrow.EndCap = 'Round'; $arrow.LineJoin = 'Round'
    $g.DrawLine($arrow, 82 * $s, 130 * $s, 142 * $s, 130 * $s)
    $g.DrawLines($arrow, [System.Drawing.PointF[]]@(
        (New-Object System.Drawing.PointF (124 * $s), (112 * $s)),
        (New-Object System.Drawing.PointF (144 * $s), (130 * $s)),
        (New-Object System.Drawing.PointF (124 * $s), (148 * $s))))

    # IR waves from the top-right
    if ($size -ge 24) {
        $wave = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(255, 251, 113, 133)), ([Math]::Max(1.5, 12 * $s))
        $wave.StartCap = 'Round'; $wave.EndCap = 'Round'
        foreach ($r in 30, 58) {
            $g.DrawArc($wave, (214 - $r) * $s, (50 - $r) * $s, 2 * $r * $s, 2 * $r * $s, 100, 70)
        }
    }
    $g.FillEllipse((New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(255, 251, 113, 133))), 200 * $s, 36 * $s, 28 * $s, 28 * $s)
    $g.Dispose()
    $bmp
}

$sizes = 16, 24, 32, 48, 64, 128, 256
$pngs = foreach ($sz in $sizes) {
    $bmp = New-IconBitmap $sz
    $ms = New-Object System.IO.MemoryStream
    $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
    , $ms.ToArray()
}

$out = Join-Path (Split-Path $PSScriptRoot) 'DockIR.ico'
$fs = [System.IO.File]::Create($out)
$w = New-Object System.IO.BinaryWriter $fs
$w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $sz = $sizes[$i]
    $w.Write([byte]($(if ($sz -ge 256) { 0 } else { $sz })))
    $w.Write([byte]($(if ($sz -ge 256) { 0 } else { $sz })))
    $w.Write([byte]0); $w.Write([byte]0)
    $w.Write([uint16]1); $w.Write([uint16]32)
    $w.Write([uint32]$pngs[$i].Length); $w.Write([uint32]$offset)
    $offset += $pngs[$i].Length
}
foreach ($p in $pngs) { $w.Write([byte[]]$p) }
$w.Close()
"Wrote $out"

# preview PNG next to the icon generator (not committed)
$prev = New-IconBitmap 256
$prev.Save((Join-Path $PSScriptRoot 'icon-preview.png'), [System.Drawing.Imaging.ImageFormat]::Png)
$prev.Dispose()
