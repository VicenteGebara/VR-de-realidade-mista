# Oculos Monitores
# Cria e tira monitores virtuais quando o aplicativo Oculos pede.
# O pedido chega pela area de transferencia que o TightVNC ja compartilha: este programa nao abre porta nenhuma na rede.
# So entende pedidos de mais ou menos monitores. Nao le nem envia nada alem disso.
param([switch]$Teste)

$ErrorActionPreference = 'Stop'
$pasta = Split-Path -Parent $MyInvocation.MyCommand.Path
$diario = Join-Path $pasta 'diario.txt'

function Anotar([string]$t) {
    try {
        if ((Test-Path $diario) -and (Get-Item $diario).Length -gt 200000) { Remove-Item $diario }
        Add-Content -Path $diario -Value ('{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $t) -Encoding UTF8
    } catch { }
}

Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public class Tela {
    public string Nome; public bool Virtual; public bool Principal;
    public int X; public int Y; public int W; public int H;
}

public static class Telas {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct DISPLAY_DEVICE {
        public int cb;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceString;
        public int StateFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceID;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceKey;
    }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct DEVMODE {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
        public short dmSpecVersion, dmDriverVersion, dmSize, dmDriverExtra;
        public int dmFields, dmPositionX, dmPositionY, dmDisplayOrientation, dmDisplayFixedOutput;
        public short dmColor, dmDuplex, dmYResolution, dmTTOption, dmCollate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
        public short dmLogPixels;
        public int dmBitsPerPel, dmPelsWidth, dmPelsHeight, dmDisplayFlags, dmDisplayFrequency;
        public int dmICMMethod, dmICMIntent, dmMediaType, dmDitherType, dmReserved1, dmReserved2, dmPanningWidth, dmPanningHeight;
    }
    [StructLayout(LayoutKind.Sequential)] struct LUID { public uint Low; public int High; }
    [StructLayout(LayoutKind.Sequential)] struct HEADER { public int type; public int size; public LUID adapter; public uint id; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct SOURCE_NAME {
        public HEADER header; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string name;
    }
    [StructLayout(LayoutKind.Sequential)] struct SCALE_GET { public HEADER header; public int min, cur, max; }
    [StructLayout(LayoutKind.Sequential)] struct SCALE_SET { public HEADER header; public int rel; }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplayDevicesW(string d, uint i, ref DISPLAY_DEVICE o, uint f);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplaySettingsW(string d, int m, ref DEVMODE o);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int ChangeDisplaySettingsExW(string d, ref DEVMODE m, IntPtr h, uint f, IntPtr p);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, EntryPoint = "ChangeDisplaySettingsExW")] static extern int ApplyAll(string d, IntPtr m, IntPtr h, uint f, IntPtr p);
    [DllImport("user32.dll")] static extern int SetDisplayConfig(uint np, IntPtr p, uint nm, IntPtr m, uint f);
    [DllImport("user32.dll")] static extern int GetDisplayConfigBufferSizes(uint f, out uint np, out uint nm);
    [DllImport("user32.dll")] static extern int QueryDisplayConfig(uint f, ref uint np, [Out] byte[] p, ref uint nm, [Out] byte[] m, IntPtr t);
    [DllImport("user32.dll")] static extern int DisplayConfigGetDeviceInfo(ref SOURCE_NAME r);
    [DllImport("user32.dll", EntryPoint = "DisplayConfigGetDeviceInfo")] static extern int GetScale(ref SCALE_GET r);
    [DllImport("user32.dll")] static extern int DisplayConfigSetDeviceInfo(ref SCALE_SET r);
    [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr c);
    [DllImport("user32.dll")] public static extern uint GetClipboardSequenceNumber();

    const int PathSize = 72, ModeSize = 64;
    public static string Sizes() {
        return Marshal.SizeOf(typeof(DEVMODE)) + " " + Marshal.SizeOf(typeof(DISPLAY_DEVICE)) + " " + Marshal.SizeOf(typeof(SOURCE_NAME)) + " " + Marshal.SizeOf(typeof(SCALE_GET)) + " " + Marshal.SizeOf(typeof(SCALE_SET));
    }

    // Real points, whatever the scale of each monitor.
    public static void Aware() { try { SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch (Exception) { } }

    static DEVMODE Mode() { DEVMODE m = new DEVMODE(); m.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE)); return m; }

    static bool IsVirtual(DISPLAY_DEVICE d) {
        string s = (d.DeviceString + " " + d.DeviceID).ToLowerInvariant();
        return s.Contains("virtual display driver") || s.Contains("mttvdd") || s.Contains("iddsampledriver");
    }

    public static Tela[] List() {
        List<Tela> all = new List<Tela>();
        for (uint i = 0; ; i++) {
            DISPLAY_DEVICE d = new DISPLAY_DEVICE(); d.cb = Marshal.SizeOf(typeof(DISPLAY_DEVICE));
            if (!EnumDisplayDevicesW(null, i, ref d, 0)) break;
            if ((d.StateFlags & 1) == 0) continue; // not part of the desktop
            DEVMODE m = Mode(); if (!EnumDisplaySettingsW(d.DeviceName, -1, ref m)) continue;
            Tela t = new Tela(); t.Nome = d.DeviceName; t.Virtual = IsVirtual(d); t.Principal = (d.StateFlags & 4) != 0;
            t.X = m.dmPositionX; t.Y = m.dmPositionY; t.W = m.dmPelsWidth; t.H = m.dmPelsHeight; all.Add(t);
        }
        return all.ToArray();
    }

    // The desktop goes over every monitor that is there, instead of showing the same on two.
    public static int Extend() { return SetDisplayConfig(0, IntPtr.Zero, 0, IntPtr.Zero, 0x80 | 0x4); }

    public static bool Has(string name, int w, int h) {
        for (int i = 0; ; i++) { DEVMODE m = Mode(); if (!EnumDisplaySettingsW(name, i, ref m)) return false; if (m.dmPelsWidth == w && m.dmPelsHeight == h) return true; }
    }

    // Written down for each one first, and applied together afterwards.
    public static int Place(string name, int x, int y, int w, int h) {
        DEVMODE m = Mode(); if (!EnumDisplaySettingsW(name, -1, ref m)) return -100;
        m.dmFields = 0x20 | 0x80000 | 0x100000; m.dmPositionX = x; m.dmPositionY = y; m.dmPelsWidth = w; m.dmPelsHeight = h;
        return ChangeDisplaySettingsExW(name, ref m, IntPtr.Zero, 0x1 | 0x10000000, IntPtr.Zero);
    }
    public static int Apply() { return ApplyAll(null, IntPtr.Zero, IntPtr.Zero, 0, IntPtr.Zero); }

    // 100 %. With another scale TightVNC sees the monitor in a wrong size.
    public static int Unscale(string name) {
        uint np, nm; if (GetDisplayConfigBufferSizes(2, out np, out nm) != 0) return -1;
        byte[] p = new byte[np * PathSize], q = new byte[nm * ModeSize];
        if (QueryDisplayConfig(2, ref np, p, ref nm, q, IntPtr.Zero) != 0) return -2;
        for (int i = 0; i < np; i++) {
            int o = i * PathSize; LUID a = new LUID(); a.Low = BitConverter.ToUInt32(p, o); a.High = BitConverter.ToInt32(p, o + 4); uint id = BitConverter.ToUInt32(p, o + 8);
            SOURCE_NAME n = new SOURCE_NAME(); n.header.type = 1; n.header.size = Marshal.SizeOf(typeof(SOURCE_NAME)); n.header.adapter = a; n.header.id = id;
            if (DisplayConfigGetDeviceInfo(ref n) != 0 || n.name != name) continue;
            SCALE_GET g = new SCALE_GET(); g.header.type = -3; g.header.size = Marshal.SizeOf(typeof(SCALE_GET)); g.header.adapter = a; g.header.id = id;
            if (GetScale(ref g) != 0) return -3;
            if (g.cur == g.min) return 0;
            SCALE_SET s = new SCALE_SET(); s.header.type = -4; s.header.size = Marshal.SizeOf(typeof(SCALE_SET)); s.header.adapter = a; s.header.id = id; s.rel = g.min;
            return DisplayConfigSetDeviceInfo(ref s);
        }
        return -4;
    }
}
'@

# O pedido: "oculos:monitores +1 123456". Qualquer outro texto e ignorado.
function Ler-Pedido([string]$t) {
    if ($t -cmatch '^oculos:monitores ([+-]1) (\d{4,6})\s*$') { return @{ Quanto = [int]$Matches[1]; Id = $Matches[2] } }
    return $null
}

# Onde cada monitor virtual fica: a direita dos de verdade, em fila, alinhados em cima.
# O iPad mostra imagens de ate 16384 pontos de largura.
function Planejar($reais, [int]$quantos, [int]$w, [int]$h) {
    $direita = ($reais | ForEach-Object { $_.X + $_.W } | Measure-Object -Maximum).Maximum
    $esquerda = ($reais | ForEach-Object { $_.X } | Measure-Object -Minimum).Minimum
    $alto = ($reais | Where-Object { $_.Principal } | Select-Object -First 1)
    if ($null -eq $alto) { $alto = $reais[0] }
    $cabe = 16384 - ($direita - $esquerda)
    if ($quantos * $w -gt $cabe) { $w = 1920; $h = 1080 }
    if ($quantos * $w -gt $cabe) { return $null }
    $r = @(); for ($i = 0; $i -lt $quantos; $i++) { $r += , @(($direita + $i * $w), $alto.Y, $w, $h) }
    return , $r
}

# A imagem do VNC comeca no canto de cima, a esquerda, de todos os monitores juntos.
function Descrever($telas) {
    $x = ($telas | ForEach-Object { $_.X } | Measure-Object -Minimum).Minimum
    $y = ($telas | ForEach-Object { $_.Y } | Measure-Object -Minimum).Minimum
    return (($telas | Sort-Object X, Y | ForEach-Object { '{0},{1},{2},{3}' -f ($_.X - $x), ($_.Y - $y), $_.W, $_.H }) -join ';')
}

function Falar-Com-Driver([string]$comando) {
    $c = New-Object System.IO.Pipes.NamedPipeClientStream('.', 'MTTVirtualDisplayPipe', [System.IO.Pipes.PipeDirection]::InOut)
    try {
        $c.Connect(3000)
        $b = [System.Text.Encoding]::Unicode.GetBytes($comando); $c.Write($b, 0, $b.Length); $c.Flush()
        # O driver fecha a conversa quando termina. Fechar antes poderia interrompe-lo.
        $lido = New-Object byte[] 512; $fim = (Get-Date).AddSeconds(10)
        while ((Get-Date) -lt $fim) {
            $espera = $c.ReadAsync($lido, 0, $lido.Length)
            try { if (-not $espera.Wait(10000)) { break } } catch { break }
            if ($espera.Result -eq 0) { break }
        }
    } finally { $c.Dispose() }
}

function Esperar-Virtuais([int]$quantos, [int]$segundos) {
    $fim = (Get-Date).AddSeconds($segundos); $tentou = $false
    while ((Get-Date) -lt $fim) {
        $v = @([Telas]::List() | Where-Object { $_.Virtual })
        if ($v.Count -eq $quantos) { return $true }
        Start-Sleep -Milliseconds 700
        # Um monitor novo pode chegar desligado ou repetindo outro.
        if ($v.Count -lt $quantos) { [void][Telas]::Extend(); $tentou = $true }
    }
    return $false
}

function Arrumar {
    $todas = [Telas]::List(); $reais = @($todas | Where-Object { -not $_.Virtual }); $virtuais = @($todas | Where-Object { $_.Virtual } | Sort-Object X)
    if ($virtuais.Count -eq 0 -or $reais.Count -eq 0) { return }
    $p = $reais | Where-Object { $_.Principal } | Select-Object -First 1; if ($null -eq $p) { $p = $reais[0] }
    $w = $p.W; $h = $p.H
    foreach ($v in $virtuais) { if (-not [Telas]::Has($v.Nome, $w, $h)) { $w = 1920; $h = 1080 } }
    $plano = Planejar $reais $virtuais.Count $w $h
    if ($null -eq $plano) { return }
    for ($i = 0; $i -lt $virtuais.Count; $i++) {
        $q = $plano[$i]; $r = [Telas]::Place($virtuais[$i].Nome, $q[0], $q[1], $q[2], $q[3])
        if ($r -ne 0) { Anotar "posicao de $($virtuais[$i].Nome): codigo $r" }
    }
    $r = [Telas]::Apply(); if ($r -ne 0) { Anotar "aplicar: codigo $r" }
    Start-Sleep -Milliseconds 600
    foreach ($v in $virtuais) { $r = [Telas]::Unscale($v.Nome); if ($r -ne 0) { Anotar "escala de $($v.Nome): codigo $r" } }
}

function Atender($p) {
    $antes = [Telas]::List(); $tem = @($antes | Where-Object { $_.Virtual }).Count; $quer = $tem + $p.Quanto
    if ($quer -lt 0) { return "oculos:erro $($p.Id) minimo" }
    $reais = @($antes | Where-Object { -not $_.Virtual })
    if ($reais.Count -eq 0) { return "oculos:erro $($p.Id) driver" }
    if ($quer + $reais.Count -gt 8 -or $null -eq (Planejar $reais $quer 1920 1080)) { return "oculos:erro $($p.Id) maximo" }
    try { Falar-Com-Driver "SETDISPLAYCOUNT $quer" } catch { Anotar "driver: $($_.Exception.Message)"; return "oculos:erro $($p.Id) driver" }
    Start-Sleep -Milliseconds 800
    if (-not (Esperar-Virtuais $quer 12)) { return "oculos:erro $($p.Id) tempo" }
    Arrumar
    Start-Sleep -Milliseconds 700
    return "oculos:ok $($p.Id) $(Descrever ([Telas]::List()))"
}

if ($Teste) { return }

# Um so de cada vez.
$novo = $false; $unico = New-Object System.Threading.Mutex($true, 'Local\OculosMonitores', [ref]$novo)
if (-not $novo) { exit }

[Telas]::Aware()
Add-Type -AssemblyName System.Windows.Forms

function Ler-Texto { for ($i = 0; $i -lt 5; $i++) { try { return [System.Windows.Forms.Clipboard]::GetText() } catch { Start-Sleep -Milliseconds 60 } }; return '' }
function Por-Texto([string]$t) { for ($i = 0; $i -lt 10; $i++) { try { if ($t) { [System.Windows.Forms.Clipboard]::SetText($t) } else { [System.Windows.Forms.Clipboard]::Clear() }; return } catch { Start-Sleep -Milliseconds 80 } } }

Anotar 'comecou'
$ultimo = [Telas]::GetClipboardSequenceNumber(); $guardado = Ler-Texto
if (Ler-Pedido $guardado) { $guardado = '' }
while ($true) {
    Start-Sleep -Milliseconds 250
    $n = [Telas]::GetClipboardSequenceNumber()
    if ($n -eq $ultimo) { continue }
    $ultimo = $n; $t = Ler-Texto; $p = Ler-Pedido $t
    if ($null -eq $p) { if (-not $t.StartsWith('oculos:')) { $guardado = $t }; continue }
    Anotar "pedido $($p.Quanto)"
    try { $r = Atender $p } catch { Anotar "erro: $($_.Exception.Message)"; $r = "oculos:erro $($p.Id) falha" }
    Anotar $r
    Por-Texto $r; Start-Sleep -Milliseconds 2500
    # Devolve o texto que estava copiado antes.
    Por-Texto $guardado
    $ultimo = [Telas]::GetClipboardSequenceNumber()
}
