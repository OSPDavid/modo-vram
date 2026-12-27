# Modo VRAM - launcher que libera la memoria de video de Windows y las apps mientras juegas.
# Abrir con ModoVRAM.bat. No toca registro, drivers ni el juego. No necesita administrador.

$ErrorActionPreference = 'Stop'
# La consola va oculta: cualquier fallo al arrancar se muestra y queda en registro.txt
trap {
  $m = "$($_.Exception.Message) (línea $($_.InvocationInfo.ScriptLineNumber))"
  try { Add-Content -LiteralPath (Join-Path $PSScriptRoot 'registro.txt') -Value "ERROR AL ABRIR $m" -Encoding UTF8 } catch {}
  try { [void](New-Object -ComObject WScript.Shell).Popup($m, 0, 'Modo VRAM', 16) } catch {}
  exit 1
}
$MinAppMB  = 10      # apps con menos VRAM que esto se ignoran
$MinGameMB = 700     # un proceso nuevo por encima de esto se considera el juego
$ConfigFile = Join-Path $PSScriptRoot 'config.json'
$LogFile    = Join-Path $PSScriptRoot 'registro.txt'

# Nunca se muestran ni se cierran: sistema, driver y anti-cheat
$System = @(
 'system','idle','registry','memory compression','dwm','csrss','winlogon','wininit','services','lsass','smss','svchost','sihost','ctfmon',
 'fontdrvhost','audiodg','taskhostw','runtimebroker','dllhost','conhost','openconsole','windowsterminal','applicationframehost',
 'cmd','powershell','powershell_ise','pwsh','taskmgr','logonui','lockapp','explorer','securityhealthsystray','msmpeng','userOOBEBroker',
 'nvcontainer','nvdisplay.container','nvidia-smi','gameinputsvc','gamingservices','gamingservicesnet','systemsettingsbroker',
 'easyanticheat','easyanticheat_eos','beservice','vgc','vgtray','faceitclient',
 'startmenuexperiencehost','searchhost','searchapp','shellexperiencehost','shellhost','widgets','widgetservice','textinputhost'
)
# Se muestran, pero sin marcar: el juego puede necesitarlos
$Launchers = @(
 'steam','steamwebhelper','steamservice','epicgameslauncher','epicwebhelper','eadesktop','ealauncher','eabackgroundservice',
 'eacefsubprocess','upc','ubisoftconnect','uplaywebcore','galaxyclient','galaxyclient helper','battle.net','agent',
 'riotclientservices','riotclientux','riotclientuxrender','riot client','xboxpcapp','xboxpcappft','rockstarservice','launcher','socialclubhelper'
)
# Interfaz de Windows que se cierra junto con el escritorio
$ShellParts = @('StartMenuExperienceHost','SearchHost','SearchApp','ShellExperienceHost','ShellHost','Widgets','WidgetService','TextInputHost')

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Drawing
if (-not ('ModoVram.Dxgi' -as [type])) {
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;
namespace ModoVram {
  public class Item : INotifyPropertyChanged {
    public string Name { get; set; }
    public string Title { get; set; }
    public string Sub { get; set; }
    public string Value { get; set; }
    public string Initial { get; set; }
    public string Path { get; set; }
    public object Icon { get; set; }
    public double MB { get; set; }
    bool on;
    public bool On { get { return on; } set { on = value; if (PropertyChanged != null) PropertyChanged(this, new PropertyChangedEventArgs("On")); } }
    public event PropertyChangedEventHandler PropertyChanged;
  }
  public class Gpu { public string Name; public string Luid; public uint Vendor; public int Monitors; public double TotalMB; public double BudgetMB; }

  public static class Native {
    [DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr h, int attr, ref int v, int size);
    [DllImport("user32.dll")] public static extern bool DestroyIcon(IntPtr h);
  }

  // Contadores de rendimiento con nombre en inglés: funcionan con Windows en cualquier idioma
  public static class Pdh {
    [DllImport("pdh.dll", CharSet = CharSet.Unicode)] static extern uint PdhOpenQueryW(string src, IntPtr user, out IntPtr q);
    [DllImport("pdh.dll", CharSet = CharSet.Unicode)] static extern uint PdhAddEnglishCounterW(IntPtr q, string path, IntPtr user, out IntPtr c);
    [DllImport("pdh.dll")] static extern uint PdhCollectQueryData(IntPtr q);
    [DllImport("pdh.dll", CharSet = CharSet.Unicode)] static extern uint PdhGetFormattedCounterArrayW(IntPtr c, uint fmt, ref uint size, ref uint count, IntPtr buf);
    [DllImport("pdh.dll")] static extern uint PdhCloseQuery(IntPtr q);
    [StructLayout(LayoutKind.Sequential)] struct Row { public IntPtr Name; public uint Status; public long Value; }
    public static uint LastError;

    public static List<KeyValuePair<string, double>> Read(string path) {
      List<KeyValuePair<string, double>> list = new List<KeyValuePair<string, double>>();
      IntPtr q, c;
      LastError = PdhOpenQueryW(null, IntPtr.Zero, out q);
      if (LastError != 0) return list;
      try {
        LastError = PdhAddEnglishCounterW(q, path, IntPtr.Zero, out c);
        if (LastError != 0) return list;
        LastError = PdhCollectQueryData(q);
        if (LastError != 0) return list;
        for (int attempt = 0; attempt < 3; attempt++) {
          uint size = 0, count = 0;
          uint r = PdhGetFormattedCounterArrayW(c, 0x400, ref size, ref count, IntPtr.Zero);
          if (r != 0x800007D2 || size == 0) { LastError = r; return list; }
          IntPtr buf = Marshal.AllocHGlobal((int)size);
          try {
            r = PdhGetFormattedCounterArrayW(c, 0x400, ref size, ref count, buf);
            if (r == 0x800007D2) continue;
            LastError = r;
            if (r != 0) return list;
            int step = Marshal.SizeOf(typeof(Row));
            for (int i = 0; i < count; i++) {
              Row row = (Row)Marshal.PtrToStructure(new IntPtr(buf.ToInt64() + (long)i * step), typeof(Row));
              if (row.Status <= 1) list.Add(new KeyValuePair<string, double>(Marshal.PtrToStringUni(row.Name), row.Value / 1048576.0));
            }
            return list;
          } finally { Marshal.FreeHGlobal(buf); }
        }
      } finally { PdhCloseQuery(q); }
      return list;
    }
  }

  public static class Dxgi {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct Desc1 {
      [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Description;
      public uint VendorId, DeviceId, SubSysId, Revision;
      public UIntPtr DedicatedVideo, DedicatedSystem, SharedSystem;
      public uint LuidLow; public int LuidHigh; public uint Flags;
    }
    [StructLayout(LayoutKind.Sequential)] struct MemInfo { public ulong Budget, Usage, Available, Reservation; }
    [DllImport("dxgi.dll")] static extern int CreateDXGIFactory1(ref Guid riid, out IntPtr factory);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int EnumFn(IntPtr self, uint i, out IntPtr obj);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int DescFn(IntPtr self, out Desc1 d);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int MemFn(IntPtr self, uint node, int segment, out MemInfo m);
    static T Method<T>(IntPtr obj, int slot) where T : class {
      IntPtr fn = Marshal.ReadIntPtr(Marshal.ReadIntPtr(obj), slot * IntPtr.Size);
      return Marshal.GetDelegateForFunctionPointer(fn, typeof(T)) as T;
    }
    public static List<Gpu> List() {
      List<Gpu> result = new List<Gpu>();
      Guid iidFactory = new Guid("770aae78-f26f-4dba-a829-253c83d1b387");
      Guid iidAdapter3 = new Guid("645967A4-1392-4310-A798-8053CE3E93FD");
      IntPtr factory;
      if (CreateDXGIFactory1(ref iidFactory, out factory) < 0) return result;
      EnumFn enumAdapters = Method<EnumFn>(factory, 12);
      IntPtr a;
      for (uint i = 0; enumAdapters(factory, i, out a) >= 0; i++) {
        Desc1 d;
        if (Method<DescFn>(a, 10)(a, out d) >= 0 && (d.Flags & 2) == 0) {
          Gpu g = new Gpu();
          g.Name = d.Description; g.Vendor = d.VendorId;
          g.Luid = String.Format("0x{0:X8}_0x{1:X8}", d.LuidHigh, d.LuidLow);
          g.TotalMB = d.DedicatedVideo.ToUInt64() / 1048576.0;
          EnumFn enumOutputs = Method<EnumFn>(a, 7);
          IntPtr o;
          for (uint k = 0; enumOutputs(a, k, out o) >= 0; k++) { g.Monitors++; Marshal.Release(o); }
          IntPtr a3;
          if (Marshal.QueryInterface(a, ref iidAdapter3, out a3) >= 0) {
            MemInfo m;
            if (Method<MemFn>(a3, 14)(a3, 0, 0, out m) >= 0) g.BudgetMB = m.Budget / 1048576.0;
            Marshal.Release(a3);
          }
          result.Add(g);
        }
        Marshal.Release(a);
      }
      Marshal.Release(factory);
      return result;
    }
  }
}
'@
}

# ---------- Estado ----------
$S = @{
  Phase = 'idle'; Session = (Get-Process -Id $PID).SessionId; Gpu = $null; Igpu = $null
  Snap = @(); HasVram = $false; Used = 0.0; Game = $null; Launch = $null; Closing = @(); Asked = $false
  Deadline = $null; NextPoll = $null; Gone = $null; Baseline = @(); UsedBefore = 0.0; Peak = 0.0; PeakShared = 0.0
  LastRefresh = [datetime]::MinValue; Icons = @{}; Filling = $false; Busy = $false
}
$Config = @{ Keep = @(); Close = @(); Games = @(); Desktop = $true }

function Write-Log($t) { try { Add-Content -LiteralPath $LogFile -Value ("{0:yyyy-MM-dd HH:mm:ss}  {1}" -f (Get-Date), $t) -Encoding UTF8 } catch {} }
function MB($n) { '{0:N0} MB' -f [double]$n }

function Import-Config {
  if (-not (Test-Path -LiteralPath $ConfigFile)) { return }
  try {
    $c = Get-Content -LiteralPath $ConfigFile -Raw -Encoding UTF8 | ConvertFrom-Json
    $Config.Keep = @($c.Keep | Where-Object { $_ }); $Config.Close = @($c.Close | Where-Object { $_ })
    $Config.Games = @($c.Games | Where-Object { $_ }); $Config.Desktop = [bool]$c.Desktop
  } catch { Write-Log "config.json ilegible: $_" }
}
function Export-Config { try { $Config | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $ConfigFile -Encoding UTF8 } catch { Write-Log "No pude guardar config: $_" } }

# ---------- Lectura de VRAM y procesos ----------
function Update-Gpu {
  $all = @([ModoVram.Dxgi]::List())
  $S.Gpu = $all | Sort-Object @{ e = { $_.Vendor -eq 0x10DE }; Descending = $true }, @{ e = 'TotalMB'; Descending = $true } | Select-Object -First 1
  if (-not $S.Gpu) { $S.Gpu = New-Object ModoVram.Gpu; $S.Gpu.Name = 'GPU no detectada' }
  $S.Igpu = $all | Where-Object { $_.Luid -ne $S.Gpu.Luid } | Select-Object -First 1
}

function Select-GpuRows($rows) {
  $mine = @($rows | Where-Object { $_.Key -like "*$($S.Gpu.Luid)*" })
  if ($mine.Count) { return $mine }
  # Si el identificador no coincide, usar la GPU con más memoria ocupada
  $g = $rows | Where-Object { $_.Key -match 'luid_0x[0-9a-f]+_0x[0-9a-f]+' } |
       Group-Object { [regex]::Match($_.Key, 'luid_0x[0-9a-fA-F]+_0x[0-9a-fA-F]+').Value } |
       Sort-Object { ($_.Group | Measure-Object Value -Sum).Sum } -Descending | Select-Object -First 1
  if ($g) { $g.Group }
}

function Read-Vram($counter) {
  $h = @{}
  foreach ($r in @(Select-GpuRows @([ModoVram.Pdh]::Read("\GPU Process Memory(*)\$counter")))) {
    if ($r -and $r.Key -match 'pid_(\d+)') { $id = [int]$Matches[1]; $h[$id] = [double]$h[$id] + $r.Value }
  }
  $h
}

function Read-Used {
  $sum = (@(Select-GpuRows @([ModoVram.Pdh]::Read('\GPU Adapter Memory(*)\Dedicated Usage'))) | Where-Object { $_ } | Measure-Object Value -Sum).Sum
  if ($sum) { return [double]$sum }
  $smi = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
  if (Test-Path -LiteralPath $smi) {
    try { $o = & $smi --query-gpu=memory.used --format=csv,noheader,nounits | Select-Object -First 1; if ($o -match '\d+') { return [double]$Matches[0] } } catch {}
  }
  0.0
}

function Get-Procs { @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $S.Session -and $_.Id -ne $PID }) }

function Update-Snapshot {
  Update-Gpu
  $v = Read-Vram 'Dedicated Usage'
  $S.HasVram = $v.Count -gt 0
  if (-not $S.HasVram) { Write-Log ('Sin VRAM por proceso. Código PDH 0x{0:X8}' -f [ModoVram.Pdh]::LastError) }
  $S.Used = Read-Used
  $S.Snap = @(Get-Procs | Where-Object { $System -notcontains $_.ProcessName } | Group-Object ProcessName | ForEach-Object {
    $vram = 0.0; $ram = 0.0; $title = ''; $path = $null
    foreach ($p in $_.Group) {
      $vram += [double]$v[$p.Id]; $ram += $p.WorkingSet64 / 1MB
      if (-not $title -and $p.MainWindowHandle -ne 0) { $title = $p.MainWindowTitle; if (-not $title) { $title = ' ' } }
      if (-not $path) { try { $path = $p.Path } catch {} }
    }
    [pscustomobject]@{ Name = $_.Name; VRAM = $vram; RAM = $ram; Window = $title; Path = $path }
  })
  $S.LastRefresh = Get-Date
}

function Get-Icon($path) {
  if (-not $path) { return $null }
  if ($S.Icons.ContainsKey($path)) { return $S.Icons[$path] }
  $img = $null
  try {
    $src = $path
    if ($path -like '*.url') { $m = Select-String -LiteralPath $path -Pattern '^IconFile=(.+)$' | Select-Object -First 1; if ($m) { $src = $m.Matches[0].Groups[1].Value.Trim() } }
    if ($path -like '*.lnk') {
      $l = (New-Object -ComObject WScript.Shell).CreateShortcut($path)
      $ico = ($l.IconLocation -split ',')[0]; if ($ico -and (Test-Path -LiteralPath $ico)) { $src = $ico } elseif ($l.TargetPath) { $src = $l.TargetPath }
    }
    $i = [System.Drawing.Icon]::ExtractAssociatedIcon($src)
    $img = [System.Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon($i.Handle, [System.Windows.Int32Rect]::Empty, [System.Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions())
    $img.Freeze(); $i.Dispose()
  } catch {}
  $S.Icons[$path] = $img
  $img
}

function New-Item2($name, $path, $title, $sub, $value, $mb) {
  $i = New-Object ModoVram.Item
  $i.Name = $name; $i.Path = $path; $i.Title = $title; $i.Sub = $sub; $i.Value = $value; $i.MB = $mb
  $i.Icon = Get-Icon $path
  if (-not $i.Icon -and $title) { $i.Initial = $title.Substring(0, 1).ToUpper() }
  $i
}

# ---------- Interfaz ----------
[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Modo VRAM" Width="1000" Height="700" MinWidth="820" MinHeight="560" WindowStartupLocation="CenterScreen"
        Background="#15171C" Foreground="#ECEEF2" FontFamily="Segoe UI" FontSize="14" AllowDrop="True" UseLayoutRounding="True" SnapsToDevicePixels="True">
  <Window.Resources>
    <SolidColorBrush x:Key="Panel" Color="#1D2027"/>
    <SolidColorBrush x:Key="Hover" Color="#272B34"/>
    <SolidColorBrush x:Key="Line" Color="#333845"/>
    <SolidColorBrush x:Key="Dim" Color="#A3A9B8"/>
    <SolidColorBrush x:Key="Hot" Color="#FF7A3D"/>
    <Style x:Key="Focus"><Setter Property="Control.Template"><Setter.Value><ControlTemplate><Rectangle Stroke="#ECEEF2" StrokeThickness="2" RadiusX="6" RadiusY="6"/></ControlTemplate></Setter.Value></Setter></Style>
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="#ECEEF2"/><Setter Property="Background" Value="#272B34"/><Setter Property="Padding" Value="14,8"/>
      <Setter Property="Cursor" Value="Hand"/><Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="b" Background="{TemplateBinding Background}" CornerRadius="6" Padding="{TemplateBinding Padding}"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.85"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Background" Value="#272B34"/><Setter Property="Foreground" Value="#7C8292"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Tab" TargetType="RadioButton">
      <Setter Property="Foreground" Value="{StaticResource Dim}"/><Setter Property="FontSize" Value="16"/><Setter Property="Margin" Value="0,0,20,0"/>
      <Setter Property="Cursor" Value="Hand"/><Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <Border x:Name="b" Background="Transparent" BorderThickness="0,0,0,2" BorderBrush="Transparent" Padding="0,4"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="#ECEEF2"/></Trigger>
          <Trigger Property="IsChecked" Value="True"><Setter Property="Foreground" Value="#ECEEF2"/><Setter TargetName="b" Property="BorderBrush" Value="{StaticResource Hot}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="#ECEEF2"/><Setter Property="Cursor" Value="Hand"/><Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/>
      <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <Border Background="Transparent"><DockPanel>
          <Border x:Name="box" DockPanel.Dock="Left" Width="18" Height="18" CornerRadius="4" BorderThickness="1.5" BorderBrush="#7C8292" Background="Transparent" VerticalAlignment="Center" Margin="0,0,12,0">
            <Path x:Name="tick" Data="M3,7.5 L6.2,10.8 L12,4" Stroke="#15171C" StrokeThickness="2" Visibility="Hidden"/></Border>
          <ContentPresenter VerticalAlignment="Center" HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}"/>
        </DockPanel></Border>
        <ControlTemplate.Triggers><Trigger Property="IsChecked" Value="True">
          <Setter TargetName="tick" Property="Visibility" Value="Visible"/><Setter TargetName="box" Property="Background" Value="#ECEEF2"/><Setter TargetName="box" Property="BorderBrush" Value="#ECEEF2"/>
        </Trigger></ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ListBox">
      <Setter Property="Background" Value="Transparent"/><Setter Property="BorderThickness" Value="0"/><Setter Property="Foreground" Value="#ECEEF2"/>
      <Setter Property="ScrollViewer.HorizontalScrollBarVisibility" Value="Disabled"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/>
      <Setter Property="Padding" Value="0"/>
    </Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="b" Background="Transparent" CornerRadius="6" Padding="10,8" Margin="0,0,6,2" BorderThickness="2" BorderBrush="Transparent"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="{StaticResource Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="b" Property="Background" Value="{StaticResource Hover}"/><Setter TargetName="b" Property="BorderBrush" Value="{StaticResource Hot}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="8"/><Setter Property="MinWidth" Value="8"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
        <Track x:Name="PART_Track" IsDirectionReversed="True"><Track.Thumb><Thumb><Thumb.Template><ControlTemplate TargetType="Thumb"><Border Background="#4A5060" CornerRadius="4"/></ControlTemplate></Thumb.Template></Thumb></Track.Thumb></Track>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <DataTemplate x:Key="Row">
      <DockPanel>
        <Border DockPanel.Dock="Left" Width="32" Height="32" CornerRadius="6" Margin="0,0,12,0" Background="#272B34">
          <Grid><TextBlock Text="{Binding Initial}" HorizontalAlignment="Center" VerticalAlignment="Center" Foreground="{StaticResource Dim}"/><Image Source="{Binding Icon}" Margin="3"/></Grid></Border>
        <TextBlock DockPanel.Dock="Right" Text="{Binding Value}" VerticalAlignment="Center" Margin="12,0,0,0"/>
        <StackPanel VerticalAlignment="Center">
          <TextBlock Text="{Binding Title}" TextTrimming="CharacterEllipsis"/>
          <TextBlock Text="{Binding Sub}" TextTrimming="CharacterEllipsis" FontSize="12" Foreground="{StaticResource Dim}"/>
        </StackPanel>
      </DockPanel>
    </DataTemplate>
  </Window.Resources>

  <Grid Margin="28,22,28,24">
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>

    <StackPanel>
      <DockPanel>
        <TextBlock x:Name="Limit" DockPanel.Dock="Right" VerticalAlignment="Bottom" Foreground="{StaticResource Dim}" Margin="0,0,0,5"/>
        <TextBlock x:Name="Headline" FontFamily="Bahnschrift, Segoe UI" FontSize="30" TextTrimming="CharacterEllipsis"/>
      </DockPanel>
      <Border Height="22" CornerRadius="5" Background="#272B34" Margin="0,12,0,8" ClipToBounds="True">
        <Grid x:Name="Bar"><Grid.ColumnDefinitions><ColumnDefinition Width="0*"/><ColumnDefinition Width="0*"/><ColumnDefinition Width="1*"/></Grid.ColumnDefinitions>
          <Border Grid.Column="0" Background="{StaticResource Hot}" CornerRadius="5,0,0,5"/><Border Grid.Column="1" Background="#7C8292"/></Grid>
      </Border>
      <StackPanel Orientation="Horizontal">
        <StackPanel x:Name="LegendGame" Orientation="Horizontal"><Border Width="10" Height="10" CornerRadius="2" Background="{StaticResource Hot}" Margin="0,0,8,0"/><TextBlock x:Name="TxtGame" Margin="0,0,24,0"/></StackPanel>
        <Border Width="10" Height="10" CornerRadius="2" Background="#7C8292" Margin="0,0,8,0"/><TextBlock x:Name="TxtApps" Margin="0,0,24,0"/>
        <Border Width="10" Height="10" CornerRadius="2" Background="#272B34" BorderBrush="#7C8292" BorderThickness="1" Margin="0,0,8,0"/><TextBlock x:Name="TxtFree"/>
      </StackPanel>
    </StackPanel>

    <Grid x:Name="Main" Grid.Row="1" Margin="0,24,0,20">
      <Grid.ColumnDefinitions><ColumnDefinition Width="1.15*"/><ColumnDefinition Width="20"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
      <Border Background="{StaticResource Panel}" CornerRadius="10" Padding="16,12,10,12"><DockPanel>
        <DockPanel DockPanel.Dock="Top" Margin="0,0,6,10">
          <Button x:Name="BtnRefresh" DockPanel.Dock="Right" Content="Actualizar" Padding="12,6"/>
          <StackPanel Orientation="Horizontal"><RadioButton x:Name="TabOpen" Style="{StaticResource Tab}" Content="Abiertos ahora" GroupName="t" IsChecked="True"/><RadioButton x:Name="TabMine" Style="{StaticResource Tab}" Content="Mis juegos" GroupName="t"/></StackPanel>
        </DockPanel>
        <DockPanel x:Name="MineBar" DockPanel.Dock="Bottom" Margin="0,10,6,0" Visibility="Collapsed" LastChildFill="False">
          <Button x:Name="BtnAdd" Content="Agregar juego"/><Button x:Name="BtnRemove" Content="Quitar" Margin="10,0,0,0"/></DockPanel>
        <Grid><ListBox x:Name="Games" ItemTemplate="{StaticResource Row}"/>
          <TextBlock x:Name="Empty" TextWrapping="Wrap" Foreground="{StaticResource Dim}" Margin="10,8,16,0" Visibility="Collapsed"/></Grid>
      </DockPanel></Border>
      <Border Grid.Column="2" Background="{StaticResource Panel}" CornerRadius="10" Padding="16,12,10,12"><DockPanel>
        <TextBlock DockPanel.Dock="Top" Text="Cerrar para liberar VRAM" FontSize="16" Margin="0,5,0,15"/>
        <Border DockPanel.Dock="Bottom" BorderThickness="0,1,0,0" BorderBrush="{StaticResource Line}" Margin="0,8,6,0" Padding="10,12,0,2">
          <CheckBox x:Name="ChkDesktop"><StackPanel><TextBlock Text="Escritorio de Windows"/><TextBlock Text="Barra, inicio y widgets. Vuelve al salir del juego." TextWrapping="Wrap" FontSize="12" Foreground="{StaticResource Dim}"/></StackPanel></CheckBox></Border>
        <Grid><ItemsControl x:Name="Apps" Focusable="False">
          <ItemsControl.Template><ControlTemplate TargetType="ItemsControl"><ScrollViewer VerticalScrollBarVisibility="Auto" Focusable="False"><ItemsPresenter/></ScrollViewer></ControlTemplate></ItemsControl.Template>
          <ItemsControl.ItemTemplate><DataTemplate><CheckBox IsChecked="{Binding On, Mode=TwoWay}" Margin="10,7,14,7"><ContentPresenter Content="{Binding}" ContentTemplate="{StaticResource Row}"/></CheckBox></DataTemplate></ItemsControl.ItemTemplate>
        </ItemsControl>
        <TextBlock x:Name="EmptyApps" Text="No hay apps gastando VRAM." Foreground="{StaticResource Dim}" Margin="10,8,0,0" Visibility="Collapsed"/></Grid>
      </DockPanel></Border>
    </Grid>

    <DockPanel Grid.Row="2">
      <Button x:Name="BtnGo" DockPanel.Dock="Right" Background="{StaticResource Hot}" Foreground="#15171C" FontSize="17" FontWeight="SemiBold" Padding="30,13" Margin="24,0,0,0" MinWidth="230"/>
      <TextBlock x:Name="Status" VerticalAlignment="Center" TextWrapping="Wrap" Foreground="{StaticResource Dim}"/>
    </DockPanel>
  </Grid>
</Window>
'@
# Dibujar por CPU: así esta ventana no gasta VRAM
[System.Windows.Media.RenderOptions]::ProcessRenderMode = [System.Windows.Interop.RenderMode]::SoftwareOnly
$Win = [System.Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
$U = @{}
foreach ($n in 'Limit','Headline','Bar','LegendGame','TxtGame','TxtApps','TxtFree','Main','BtnRefresh','TabOpen','TabMine','MineBar','BtnAdd','BtnRemove','Games','Empty','ChkDesktop','Apps','EmptyApps','BtnGo','Status') { $U[$n] = $Win.FindName($n) }

function Show-If($el, [bool]$on) { $el.Visibility = $(if ($on) { 'Visible' } else { 'Collapsed' }) }

function Get-GameName { if ($S.Phase -ne 'idle') { $S.Game } elseif ($U.TabOpen.IsChecked -and $U.Games.SelectedItem) { $U.Games.SelectedItem.Name } }

function Show-Memory {
  $total = $S.Gpu.TotalMB; $g = 0.0; $name = Get-GameName
  if ($name) { $g = [double](($S.Snap | Where-Object { $_.Name -eq $name } | Measure-Object VRAM -Sum).Sum) }
  $g = [math]::Min($g, $S.Used); $rest = $S.Used - $g; $free = [math]::Max(0, $total - $S.Used)
  $star = [System.Windows.GridUnitType]::Star
  $i = 0; foreach ($v in $g, $rest, [math]::Max($free, 1)) { $U.Bar.ColumnDefinitions[$i].Width = New-Object System.Windows.GridLength ([double]$v), $star; $i++ }
  Show-If $U.LegendGame ($g -gt 0)
  $U.TxtGame.Text = "Juego $(MB $g)"
  $U.TxtApps.Text = $(if ($S.Used) { "Windows y apps $(MB $rest)" } else { 'Uso no disponible' })
  $U.TxtFree.Text = "Libre $(MB $free) de $(MB $total)"
  # Con un juego ya cargado, el límite que ve esta ventana no es el del juego
  Show-If $U.Limit ($S.Phase -eq 'idle' -and $g -lt $MinGameMB -and $S.Gpu.BudgetMB -gt 0)
  $U.Limit.Text = "Límite por app según Windows: $(MB $S.Gpu.BudgetMB)"
}

function Show-Apps {
  $name = Get-GameName
  $list = @($S.Snap | Where-Object { $_.Name -ne $name -and $(if ($S.HasVram) { $_.VRAM -ge $MinAppMB } else { $_.Window }) } |
            Sort-Object VRAM, RAM -Descending | ForEach-Object {
    $isL = $Launchers -contains $_.Name
    $i = New-Item2 $_.Name $_.Path $_.Name $(if ($isL) { 'Launcher: el juego puede necesitarlo' } else { $_.Window.Trim() }) $(if ($S.HasVram) { MB $_.VRAM } else { '' }) $_.VRAM
    $i.On = $(if ($isL) { $Config.Close -contains $_.Name } else { $Config.Keep -notcontains $_.Name })
    $i
  })
  $U.Apps.ItemsSource = [ModoVram.Item[]]$list
  Show-If $U.EmptyApps ($list.Count -eq 0)
}

function Save-Checks {
  foreach ($i in @($U.Apps.ItemsSource)) {
    if (-not $i) { continue }
    if ($Launchers -contains $i.Name) { $Config.Close = @(@($Config.Close | Where-Object { $_ -ne $i.Name }) + $(if ($i.On) { $i.Name }) | Where-Object { $_ }) }
    else { $Config.Keep = @(@($Config.Keep | Where-Object { $_ -ne $i.Name }) + $(if (-not $i.On) { $i.Name }) | Where-Object { $_ }) }
  }
  $Config.Desktop = [bool]$U.ChkDesktop.IsChecked
  Export-Config
}

function Show-Games {
  $S.Filling = $true
  $sel = $U.Games.SelectedItem; $key = $(if ($sel) { "$($sel.Name)|$($sel.Path)" })
  if ($U.TabOpen.IsChecked) {
    $list = @($S.Snap | Where-Object { $Launchers -notcontains $_.Name -and ($_.Window -or $_.VRAM -ge $MinAppMB -or $_.RAM -ge 700) } |
              Sort-Object VRAM, RAM -Descending | ForEach-Object {
      $t = $_.Window.Trim(); if (-not $t) { $t = $_.Name }
      New-Item2 $_.Name $_.Path $t "$($_.Name).exe" $(if ($S.HasVram) { MB $_.VRAM } else { "$(MB $_.RAM) de RAM" }) $_.VRAM
    })
    $U.Empty.Text = 'No hay programas abiertos. Abre el juego y pulsa Actualizar.'
  } else {
    $list = @($Config.Games | ForEach-Object { New-Item2 $_.Name $_.Path $_.Name $_.Path '' 0 })
    $U.Empty.Text = 'Agrega el .exe o el acceso directo de un juego, o arrástralo a esta ventana. Se abrirá con la VRAM ya liberada.'
  }
  $U.Games.ItemsSource = [ModoVram.Item[]]$list
  $U.Games.SelectedItem = $list | Where-Object { "$($_.Name)|$($_.Path)" -eq $key } | Select-Object -First 1
  Show-If $U.Empty ($list.Count -eq 0)
  Show-If $U.MineBar ([bool]$U.TabMine.IsChecked)
  $S.Filling = $false
}

function Show-Idle {
  $sel = $U.Games.SelectedItem
  $U.Main.IsEnabled = $true; $U.Main.Opacity = 1
  $U.BtnGo.Content = $(if (-not $sel) { 'Selecciona un juego' } elseif ($U.TabMine.IsChecked) { 'Liberar y jugar' } else { 'Liberar VRAM' })
  $U.BtnGo.IsEnabled = [bool]$sel
  $U.BtnGo.Foreground = $(if ($sel) { [System.Windows.Media.Brushes]::Black } else { [System.Windows.Media.Brushes]::White })
  $U.BtnRemove.IsEnabled = [bool]$sel
  $U.Headline.Text = $(if ($sel) { $sel.Title } else { 'Elige el juego' })
}

function Get-Tip {
  if ($S.Igpu -and $S.Gpu.Monitors -gt 0) { return "Tienes gráfica integrada ($($S.Igpu.Name)). Conectar el monitor a la placa base saca el escritorio de la NVIDIA y libera más VRAM." }
  if ($S.Gpu.Monitors -gt 1) { return "Tienes $($S.Gpu.Monitors) monitores en la $($S.Gpu.Name). Con Win+P puedes dejar solo el principal y liberar más VRAM." }
  $S.Gpu.Name
}

function Update-All {
  $keep = $U.Apps.ItemsSource; if ($keep) { Save-Checks }
  Update-Snapshot; Show-Games; Show-Apps; Show-Memory; Show-Idle
}

function Add-Game($path) {
  if (-not $path -or $path -notmatch '\.(exe|lnk|url|bat|cmd)$') { return }
  if (-not @($Config.Games | Where-Object { $_.Path -eq $path }).Count) {
    $Config.Games = @($Config.Games) + [pscustomobject]@{ Name = [IO.Path]::GetFileNameWithoutExtension($path); Path = $path }
    Export-Config
  }
  $U.TabMine.IsChecked = $true; Show-Games
  $U.Games.SelectedItem = @($U.Games.ItemsSource) | Where-Object { $_.Path -eq $path } | Select-Object -First 1
}

# ---------- Cerrar y restaurar ----------
function Restore-Desktop {
  if (-not @(Get-Process explorer -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $S.Session }).Count) { Start-Process explorer.exe }
}
function Close-Desktop {
  $ErrorActionPreference = 'Continue'   # en PowerShell 5.1 un aviso de taskkill cortaría el script
  # taskkill y no Stop-Process: con Stop-Process Windows vuelve a abrir explorer solo
  & taskkill.exe /f /im explorer.exe /fi "SESSION eq $($S.Session)" 2>&1 | Out-Null
  Start-Sleep -Milliseconds 700
  Get-Process -Name $ShellParts -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $S.Session } | Stop-Process -Force -ErrorAction SilentlyContinue
}
function Get-Closing { if ($S.Closing.Count) { @(Get-Procs | Where-Object { $S.Closing -contains $_.ProcessName }) } else { @() } }
function Confirm-Force($names) {
  [System.Windows.MessageBox]::Show($Win, "Siguen abiertas, quizás con algo sin guardar:`n`n$($names -join "`n")`n`n¿Forzar el cierre? Perderás lo que no hayas guardado.", 'Modo VRAM', 'YesNo', 'Warning', 'No') -eq 'Yes'
}

function Set-Active($headline, $status) {
  $U.Headline.Text = $headline; $U.Status.Text = $status
  $U.Main.IsEnabled = $false; $U.Main.Opacity = 0.4
  $U.BtnGo.IsEnabled = $true; $U.BtnGo.Content = 'Terminar y restaurar'
}

function Start-Mode {
  $sel = $U.Games.SelectedItem; if (-not $sel) { return }
  Save-Checks
  if ($U.TabMine.IsChecked) {
    if (-not (Test-Path -LiteralPath $sel.Path)) { $U.Status.Text = "No encuentro $($sel.Path). Quítalo y agrégalo de nuevo."; return }
    $S.Game = $null; $S.Launch = $sel.Path
  } else { $S.Game = $sel.Name; $S.Launch = $null }
  $S.Title = $sel.Title
  $S.Closing = @(@($U.Apps.ItemsSource) | Where-Object { $_ -and $_.On } | ForEach-Object { $_.Name })
  $S.UsedBefore = Read-Used; $S.Peak = 0.0; $S.PeakShared = 0.0; $S.Asked = $false; $S.Gone = $null
  foreach ($p in Get-Closing) { try { [void]$p.CloseMainWindow() } catch {} }
  $S.Deadline = (Get-Date).AddSeconds(8); $S.Phase = 'closing'
  Set-Active $S.Title 'Cerrando apps...'
  $Timer.Interval = [TimeSpan]::FromMilliseconds(500); $Timer.Start()
}

function Stop-Mode {
  $Timer.Stop()
  Restore-Desktop
  $msg = 'Escritorio restaurado.'
  if ($S.Peak -gt 0) {
    $msg = "Última sesión: $($S.Title) llegó a $(MB $S.Peak) de VRAM."
    Write-Log "$($S.Title) | pico VRAM $(MB $S.Peak) | pico en RAM compartida $(MB $S.PeakShared)"
  }
  $S.Phase = 'idle'; $S.Game = $null; $S.Launch = $null
  if ($Win.IsVisible) { $Win.WindowState = 'Normal'; [void]$Win.Activate() }
  Update-All
  $U.Status.Text = $msg
}

function Enter-Playing { $S.Phase = 'playing'; $S.NextPoll = Get-Date; $Timer.Interval = [TimeSpan]::FromSeconds(2); $Win.WindowState = 'Minimized' }

function Step-Mode {
  $now = Get-Date
  switch ($S.Phase) {
    'closing' {
      $open = @(Get-Closing | Where-Object { $_.MainWindowHandle -ne 0 } | ForEach-Object { $_.ProcessName } | Select-Object -Unique)
      if ($open.Count -and $now -lt $S.Deadline) { return }
      if ($open.Count -and -not (Confirm-Force $open)) { $S.Closing = @($S.Closing | Where-Object { $open -notcontains $_ }) }
      foreach ($p in Get-Closing) { try { Stop-Process -Id $p.Id -Force } catch { Write-Log "No pude cerrar $($p.ProcessName): $_" } }
      if ($Config.Desktop) { Close-Desktop }
      $S.Deadline = (Get-Date).AddSeconds(3); $S.Phase = 'settle'
    }
    'settle' {
      if ($now -lt $S.Deadline) { return }
      Update-Snapshot; Show-Memory
      $gain = $S.UsedBefore - $S.Used
      $txt = $(if ($gain -ge 1) { "$(MB $gain) liberados." } else { 'Listo.' })
      Write-Log "Antes $(MB $S.UsedBefore), después $(MB $S.Used), límite $(MB $S.Gpu.BudgetMB)"
      if ($S.Launch) {
        $S.Baseline = @(Get-Procs | ForEach-Object { $_.Id })
        Start-Process -FilePath $S.Launch -WorkingDirectory (Split-Path -Parent $S.Launch)
        $S.Phase = 'waiting'; $S.Deadline = (Get-Date).AddMinutes(10); $Timer.Interval = [TimeSpan]::FromSeconds(4)
        Set-Active $S.Title "$txt Abriendo el juego..."
      } else { Set-Active $S.Title "$txt El escritorio vuelve al cerrar el juego."; Enter-Playing }
    }
    'waiting' {
      $v = Read-Vram 'Dedicated Usage'
      $hit = Get-Procs | Where-Object { $S.Baseline -notcontains $_.Id -and $System -notcontains $_.ProcessName -and $Launchers -notcontains $_.ProcessName } |
             ForEach-Object { [pscustomobject]@{ Name = $_.ProcessName; Size = $(if ($v.Count) { [double]$v[$_.Id] } else { $_.WorkingSet64 / 1MB }) } } |
             Where-Object { $_.Size -ge $MinGameMB } | Sort-Object Size -Descending | Select-Object -First 1
      if ($hit) { $S.Game = $hit.Name; $U.Status.Text = 'El escritorio vuelve al cerrar el juego.'; Enter-Playing }
      elseif ($now -gt $S.Deadline) { $S.Phase = 'manual'; $U.Status.Text = 'No detecté el juego. Cuando termines, pulsa Terminar y restaurar.'; $Timer.Stop() }
    }
    'playing' {
      if (-not (Get-Process -Name $S.Game -ErrorAction SilentlyContinue)) {
        if (-not $S.Gone) { $S.Gone = $now }                       # algunos juegos se reinician solos
        elseif (($now - $S.Gone).TotalSeconds -ge 10) { Stop-Mode }
        return
      }
      $S.Gone = $null
      if ($now -lt $S.NextPoll) { return }
      $S.NextPoll = $now.AddSeconds(30)
      $ids = @(Get-Process -Name $S.Game -ErrorAction SilentlyContinue | ForEach-Object { $_.Id })
      $v = Read-Vram 'Dedicated Usage'; $sh = Read-Vram 'Shared Usage'; $a = 0.0; $b = 0.0
      foreach ($id in $ids) { $a += [double]$v[$id]; $b += [double]$sh[$id] }
      $S.Peak = [math]::Max($S.Peak, $a); $S.PeakShared = [math]::Max($S.PeakShared, $b)
      $S.Used = Read-Used; $S.Snap = @([pscustomobject]@{ Name = $S.Game; VRAM = $a }); Show-Memory
    }
  }
}

function Invoke-Safe([scriptblock]$b) {
  if ($S.Busy) { return }
  $S.Busy = $true
  try { & $b } catch {
    Write-Log "ERROR $($_.Exception.Message) línea $($_.InvocationInfo.ScriptLineNumber)"
    $U.Status.Text = "Error: $($_.Exception.Message)"
    if ($S.Phase -ne 'idle') { $Timer.Stop(); try { Restore-Desktop } catch {}; $S.Phase = 'idle'; Show-Idle }
  } finally { $S.Busy = $false }
}

$Timer = New-Object System.Windows.Threading.DispatcherTimer
$Timer.Add_Tick({ Invoke-Safe { Step-Mode } })
$U.BtnRefresh.Add_Click({ Invoke-Safe { Update-All } })
$U.BtnGo.Add_Click({ Invoke-Safe { if ($S.Phase -eq 'idle') { Start-Mode } else { Stop-Mode } } })
$U.TabOpen.Add_Checked({ Invoke-Safe { Show-Games; Show-Apps; Show-Memory; Show-Idle } })
$U.TabMine.Add_Checked({ Invoke-Safe { Show-Games; Show-Apps; Show-Memory; Show-Idle } })
$U.Games.Add_SelectionChanged({ if (-not $S.Filling) { Invoke-Safe { Save-Checks; Show-Apps; Show-Memory; Show-Idle } } })
$U.BtnAdd.Add_Click({ Invoke-Safe {
  $d = New-Object Microsoft.Win32.OpenFileDialog
  $d.Title = 'Elige el juego'; $d.Filter = 'Juegos y accesos directos|*.exe;*.lnk;*.url;*.bat;*.cmd'; $d.DereferenceLinks = $false
  if ($d.ShowDialog($Win)) { Add-Game $d.FileName; Show-Apps; Show-Memory; Show-Idle }
} })
$U.BtnRemove.Add_Click({ Invoke-Safe {
  $sel = $U.Games.SelectedItem
  if ($sel) { $Config.Games = @($Config.Games | Where-Object { $_.Path -ne $sel.Path }); Export-Config; Show-Games; Show-Idle }
} })
$Win.Add_Drop({ param($o, $e) Invoke-Safe {
  if ($S.Phase -eq 'idle' -and $e.Data.GetDataPresent('FileDrop')) { foreach ($f in $e.Data.GetData('FileDrop')) { Add-Game $f }; Show-Apps; Show-Memory; Show-Idle }
} })
$Win.Add_Activated({ if ($S.Phase -eq 'idle' -and ((Get-Date) - $S.LastRefresh).TotalSeconds -gt 4) { Invoke-Safe { Update-All } } })
$Win.Add_SourceInitialized({ try { $v = 1; [void][ModoVram.Native]::DwmSetWindowAttribute((New-Object System.Windows.Interop.WindowInteropHelper $Win).Handle, 20, [ref]$v, 4) } catch {} })
$Win.Add_Closing({ $Timer.Stop(); try { if ($S.Phase -eq 'idle') { Save-Checks } } catch {}; try { Restore-Desktop } catch {} })

# ---------- Inicio ----------
try {
  Import-Config
  Restore-Desktop      # por si la sesión anterior terminó a la fuerza
  $U.ChkDesktop.IsChecked = $Config.Desktop
  Update-All
  $U.Status.Text = Get-Tip
  [void]$Win.ShowDialog()
} catch {
  Write-Log "ERROR FATAL $($_.Exception.Message) línea $($_.InvocationInfo.ScriptLineNumber)"
  [void][System.Windows.MessageBox]::Show("$($_.Exception.Message)`nLínea $($_.InvocationInfo.ScriptLineNumber)", 'Modo VRAM')
}
