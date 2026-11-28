Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase

$ErrorActionPreference = "SilentlyContinue"

$hudDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$pluginDir = Split-Path -Parent $hudDir
$chibiPath = Join-Path $pluginDir "assets\mascot_chibi.png"
$slimePath = Join-Path $pluginDir "assets\mascot.png"
$collectorScript = Join-Path $pluginDir "lib\collector.mjs"
$localesPath = Join-Path $pluginDir "lib\locales.json"
$launchVbsPath = Join-Path $hudDir "launch_hud.vbs"
$statsPath = Join-Path $hudDir "stats_live.json"
$pidPath = Join-Path $hudDir "hud.pid"
$settingsPath = Join-Path $pluginDir "hud_settings.json"
$startupLnk = Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs\Startup\TokenHUD.lnk"

# Single instance guard
if (Test-Path $pidPath) {
    $oldPid = (Get-Content $pidPath -Raw).Trim()
    if ($oldPid -match '^\d+$' -and [int]$oldPid -ne $PID) {
        Stop-Process -Id ([int]$oldPid) -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 150
    }
}
Set-Content -Path $pidPath -Value $PID -Encoding Ascii

# Start background Node collector
$nodePsi = New-Object System.Diagnostics.ProcessStartInfo
$nodePsi.FileName = "node"
$nodePsi.Arguments = "`"$collectorScript`" --watch `"$statsPath`" 2500"
$nodePsi.UseShellExecute = $false
$nodePsi.CreateNoWindow = $true
$nodePsi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Hidden
$nodeProc = [System.Diagnostics.Process]::Start($nodePsi)

$script:locales = Get-Content $localesPath -Raw -Encoding UTF8 | ConvertFrom-Json

function Detect-OsLocale {
    $candidates = @(
        [System.Globalization.CultureInfo]::CurrentCulture.Name.ToLower(),
        [System.Globalization.CultureInfo]::CurrentUICulture.Name.ToLower()
    )
    foreach ($name in $candidates) {
        if ($name.StartsWith("zh")) {
            if ($name.Contains("tw") -or $name.Contains("hk") -or $name.Contains("mo") -or $name.Contains("hant")) { return "zh-TW" }
            return "zh-CN"
        }
        if ($name.StartsWith("ja")) { return "ja" }
        if ($name.StartsWith("ko")) { return "ko" }
    }
    return "en"
}

function Resolve-Locale([string]$langSetting) {
    if ($langSetting -and $langSetting -ne "auto" -and $null -ne $script:locales.$langSetting) { return $langSetting }
    return Detect-OsLocale
}

function L([string]$key) {
    $pack = $script:locales.$($script:activeLocale)
    if ($null -eq $pack) { $pack = $script:locales."zh-CN" }
    $val = $pack.$key
    if ($null -eq $val) { return $key }
    return [string]$val
}

function LCat([string]$catId, [string]$fallback) {
    $pack = $script:locales.$($script:activeLocale)
    if ($null -ne $pack -and $null -ne $pack.cats -and $null -ne $pack.cats.$catId) { return [string]$pack.cats.$catId }
    return $fallback
}

function Format-Tokens([double]$n) {
    if ($n -ge 1000000) { return ("{0:N2}M" -f ($n / 1000000.0)) }
    if ($n -ge 1000) { return ("{0:N1}K" -f ($n / 1000.0)) }
    return ([int]$n).ToString()
}

function Format-ModelName([string]$raw) {
    if ([string]::IsNullOrWhiteSpace($raw) -or $raw -eq "-" -or $raw -eq "unknown") { return "Gemini" }
    $m = $raw.ToLower()
    # Strip trailing tier suffixes like -medium, -high, -low, -tiered
    $clean = $m -replace '-(tiered|high|medium|low|fast|preview|latest)$', ''
    $clean = $clean -replace '-(tiered|high|medium|low)$', ''
    if ($clean -match '^gemini-(\d+(?:\.\d+)?)-([a-z]+)') {
        $ver = $Matches[1]
        $fam = $Matches[2].Substring(0,1).ToUpper() + $Matches[2].Substring(1)
        return "Gemini $ver $fam"
    }
    if ($clean -match '^claude-([a-z]+)-(\d+)-(\d+)') {
        $fam = $Matches[1].Substring(0,1).ToUpper() + $Matches[1].Substring(1)
        return "Claude $fam $($Matches[2]).$($Matches[3])"
    }
    if ($clean -match '^claude-([a-z]+)-(\d+)') {
        $fam = $Matches[1].Substring(0,1).ToUpper() + $Matches[1].Substring(1)
        return "Claude $fam $($Matches[2])"
    }
    if ($clean -match '^gpt-([a-z0-9.\-]+)') {
        return "GPT-$($Matches[1].ToUpper())"
    }
    $parts = $clean -split '-'
    return (($parts | Select-Object -First 3 | ForEach-Object { if ($_.Length -gt 0) { $_.Substring(0,1).ToUpper() + $_.Substring(1) } }) -join ' ')
}

function Format-ModelShort([string]$raw) {
    $full = Format-ModelName $raw
    if ($full.Length -le 10) { return $full }
    if ($full -match '^Gemini\s+(\S+)\s+(\S+)') { return "Gem $($Matches[1]) $($Matches[2].Substring(0,[Math]::Min(4,$Matches[2].Length)))" }
    if ($full -match '^Claude\s+(\S+)\s+(\S+)') { return "Cld $($Matches[2])" }
    return $full.Substring(0, 10)
}

function Set-AutoStart([bool]$enable) {
    if ($enable) {
        $ws = New-Object -ComObject WScript.Shell
        $sc = $ws.CreateShortcut($startupLnk)
        $sc.TargetPath = "wscript.exe"
        $sc.Arguments = "`"$launchVbsPath`""
        $sc.WorkingDirectory = $hudDir
        $sc.Description = "Antigravity Token HUD"
        $sc.Save()
    } else {
        if (Test-Path $startupLnk) { Remove-Item $startupLnk -Force -ErrorAction SilentlyContinue }
    }
}

function Get-Brush([string]$hex) {
    return (New-Object System.Windows.Media.BrushConverter).ConvertFromString($hex)
}

function Load-HudSettings {
    $def = [PSCustomObject]@{
        language = "auto"
        showMascot = $true
        mascotStyle = "chibi"
        layoutMode = "card"
        cardWidth = 268.0
        uiScale = 1.0
        budgets = [PSCustomObject]@{ gemini5h = 15000000; gemini7d = 80000000; claude5h = 5000000; claude7d = 30000000; warnPercent = 80 }
        subscription = [PSCustomObject]@{ tier = ""; renewDate = "" }
        opacity = 0.94
        compact = $true
        topmost = $true
    }
    if (Test-Path $settingsPath) {
        try {
            $raw = Get-Content $settingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($null -ne $raw.language) { $def.language = [string]$raw.language }
            if ($null -ne $raw.showMascot) { $def.showMascot = [bool]$raw.showMascot }
            if ($null -ne $raw.mascotStyle) { $def.mascotStyle = [string]$raw.mascotStyle }
            if ($null -ne $raw.layoutMode) { $def.layoutMode = [string]$raw.layoutMode }
            if ($null -ne $raw.cardWidth -and [double]$raw.cardWidth -ge 210) { $def.cardWidth = [double]$raw.cardWidth }
            if ($null -ne $raw.uiScale -and [double]$raw.uiScale -ge 0.75) { $def.uiScale = [double]$raw.uiScale }
            if ($raw.budgets) {
                if ($null -ne $raw.budgets.gemini5h) { $def.budgets.gemini5h = [double]$raw.budgets.gemini5h }
                if ($null -ne $raw.budgets.gemini7d) { $def.budgets.gemini7d = [double]$raw.budgets.gemini7d }
                if ($null -ne $raw.budgets.claude5h) { $def.budgets.claude5h = [double]$raw.budgets.claude5h }
                if ($null -ne $raw.budgets.claude7d) { $def.budgets.claude7d = [double]$raw.budgets.claude7d }
                if ($null -ne $raw.budgets.warnPercent) { $def.budgets.warnPercent = [int]$raw.budgets.warnPercent }
            }
            if ($raw.subscription) {
                if ($null -ne $raw.subscription.tier) { $def.subscription.tier = [string]$raw.subscription.tier }
                if ($null -ne $raw.subscription.renewDate) { $def.subscription.renewDate = [string]$raw.subscription.renewDate }
            }
            if ($null -ne $raw.opacity) { $def.opacity = [double]$raw.opacity }
            if ($null -ne $raw.compact) { $def.compact = [bool]$raw.compact }
            if ($null -ne $raw.topmost) { $def.topmost = [bool]$raw.topmost }
        } catch {}
    }
    return $def
}

function Save-HudSettings($obj) {
    $json = $obj | ConvertTo-Json -Depth 6
    [System.IO.File]::WriteAllText($settingsPath, $json, [System.Text.UTF8Encoding]::new($false))
}

$script:settings = Load-HudSettings
$script:activeLocale = Resolve-Locale $script:settings.language
$script:layoutMode = $script:settings.layoutMode
$script:cardWidth = $script:settings.cardWidth
$script:uiScale = $script:settings.uiScale

[xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Google Antigravity Token HUD by DQ"
        WindowStyle="None"
        AllowsTransparency="True"
        Background="Transparent"
        Topmost="True"
        ShowInTaskbar="False"
        ResizeMode="NoResize"
        SizeToContent="WidthAndHeight"
        UseLayoutRounding="True"
        SnapsToDevicePixels="True">
    <Window.Resources>
        <DropShadowEffect x:Key="CardShadow" Color="#000000" BlurRadius="16" ShadowDepth="3" Opacity="0.68"/>
        <DropShadowEffect x:Key="MascotGlow" Color="#9B6BFF" BlurRadius="12" ShadowDepth="1" Opacity="0.78"/>
        <Style TargetType="Button">
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="BtnBd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="7">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="BtnBd" Property="Opacity" Value="0.82"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="BtnBd" Property="Opacity" Value="0.65"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>

    <Grid x:Name="OuterScaleHost">
        <Grid.LayoutTransform>
            <ScaleTransform x:Name="UiScaleTransform" ScaleX="1.0" ScaleY="1.0"/>
        </Grid.LayoutTransform>

        <!-- ==================== 1. STANDARD CARD MODE ==================== -->
        <Grid x:Name="CardView" Margin="6,14,10,10" Width="268">
            <Border x:Name="CardBorder"
                    Margin="0,10,0,0"
                    CornerRadius="14"
                    Background="#EE111117"
                    BorderBrush="#559B6BFF"
                    BorderThickness="1.2"
                    Effect="{StaticResource CardShadow}"
                    Padding="10,8,10,10">
                <Grid>
                    <StackPanel>
                        <!-- Header Row -->
                        <Grid x:Name="HeaderGrid" Margin="44,0,0,5">
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="Auto"/>
                            </Grid.ColumnDefinitions>
                            <StackPanel Orientation="Vertical" VerticalAlignment="Center">
                                <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                    <Ellipse x:Name="LiveDot" Width="7.5" Height="7.5" Fill="#46A758" Margin="0,0,5,0"/>
                                    <TextBlock x:Name="AppTitleText" Text="Google Antigravity Token HUD by DQ" Foreground="#F3F3F8" FontFamily="Segoe UI" FontWeight="Bold" FontSize="9.8" TextTrimming="CharacterEllipsis" MaxWidth="135"/>
                                </StackPanel>
                                <StackPanel Orientation="Horizontal" VerticalAlignment="Center" Margin="0,1,0,0">
                                    <TextBlock x:Name="NetStatusText" Text="" Foreground="#8BE09B" FontFamily="Microsoft YaHei UI" FontSize="9" Margin="0,0,5,0"/>
                                    <TextBlock x:Name="BurnRateText" Text="0/分 · 缓存 0%" Foreground="#8E8EA6" FontFamily="Microsoft YaHei UI" FontSize="9"/>
                                </StackPanel>
                            </StackPanel>
                            <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Top">
                                <Button x:Name="RefreshBtn" Content="↻" Width="19" Height="19" Margin="0,0,2,0"
                                        Background="#262634" Foreground="#A8E6B4" BorderThickness="0" FontSize="11.5" Cursor="Hand"/>
                                <Button x:Name="ModeBtn" Content="▤" Width="19" Height="19" Margin="0,0,2,0"
                                        Background="#262634" Foreground="#D4D4E4" BorderThickness="0" FontSize="10.5" Cursor="Hand"/>
                                <Button x:Name="SettingsBtn" Content="⚙" Width="19" Height="19" Margin="0,0,2,0"
                                        Background="#2D2542" Foreground="#E2D6FF" BorderThickness="0" FontSize="11" Cursor="Hand"/>
                                <Button x:Name="ToggleBtn" Content="▾" Width="19" Height="19" Margin="0,0,2,0"
                                        Background="#262634" Foreground="#D4D4E4" BorderThickness="0" FontSize="10.5" Cursor="Hand"/>
                                <Button x:Name="CloseBtn" Content="×" Width="19" Height="19"
                                        Background="#262634" Foreground="#A0A0B4" BorderThickness="0" FontSize="11.5" Cursor="Hand"/>
                            </StackPanel>
                        </Grid>

                        <!-- Subscription Badge -->
                        <Border x:Name="SubBadgeBorder" Background="#241C36" BorderBrush="#669B6BFF" BorderThickness="1" CornerRadius="8" Padding="7,3.5" Margin="0,0,0,6" Cursor="Hand">
                            <Grid>
                                <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                                <TextBlock x:Name="SubTierText" Text="★ 未设置挡位" Foreground="#E4D6FF" FontFamily="Microsoft YaHei UI" FontWeight="SemiBold" FontSize="10.5"/>
                                <TextBlock x:Name="SubDaysText" Grid.Column="1" Text="点击设置" Foreground="#BDA6FF" FontFamily="Microsoft YaHei UI" FontWeight="SemiBold" FontSize="10.5"/>
                            </Grid>
                        </Border>

                        <!-- 1h / 5h / 24h Trio -->
                        <Grid Margin="0,0,0,6">
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="*"/><ColumnDefinition Width="4"/>
                                <ColumnDefinition Width="*"/><ColumnDefinition Width="4"/>
                                <ColumnDefinition Width="*"/>
                            </Grid.ColumnDefinitions>
                            <Border Grid.Column="0" Background="#191923" BorderBrush="#2A2A3B" BorderThickness="1" CornerRadius="8" Padding="6,4">
                                <StackPanel>
                                    <TextBlock x:Name="HourLabelText" Text="本小时" Foreground="#8E8EA6" FontFamily="Microsoft YaHei UI" FontSize="9.5"/>
                                    <TextBlock x:Name="Val1hText" Text="0" Foreground="#FFFFFF" FontFamily="Segoe UI" FontWeight="Bold" FontSize="12.5"/>
                                </StackPanel>
                            </Border>
                            <Border Grid.Column="2" Background="#191923" BorderBrush="#2A2A3B" BorderThickness="1" CornerRadius="8" Padding="6,4">
                                <StackPanel>
                                    <TextBlock x:Name="Label5hText" Text="近 5 小时" Foreground="#8E8EA6" FontFamily="Microsoft YaHei UI" FontSize="9.5"/>
                                    <TextBlock x:Name="Val5hText" Text="0" Foreground="#8BE09B" FontFamily="Segoe UI" FontWeight="Bold" FontSize="12.5"/>
                                </StackPanel>
                            </Border>
                            <Border Grid.Column="4" Background="#191923" BorderBrush="#2A2A3B" BorderThickness="1" CornerRadius="8" Padding="6,4">
                                <StackPanel>
                                    <TextBlock x:Name="Label24hText" Text="近 24 小时" Foreground="#8E8EA6" FontFamily="Microsoft YaHei UI" FontSize="9.5"/>
                                    <TextBlock x:Name="Val24hText" Text="0" Foreground="#C8B6FF" FontFamily="Segoe UI" FontWeight="Bold" FontSize="12.5"/>
                                </StackPanel>
                            </Border>
                        </Grid>

                        <!-- Current Active Task + Base Model -->
                        <Border Background="#1B1B25" BorderBrush="#2D2D3E" BorderThickness="1" CornerRadius="10" Padding="7,5" Margin="0,0,0,5">
                            <StackPanel>
                                <Grid Margin="0,0,0,2.5">
                                    <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                                    <Border Background="#253552" CornerRadius="6" Padding="5,1" Margin="0,0,5,0" VerticalAlignment="Center">
                                        <TextBlock x:Name="CurCatText" Text="程序代码" Foreground="#7CC0FF" FontFamily="Microsoft YaHei UI" FontWeight="SemiBold" FontSize="9"/>
                                    </Border>
                                    <Border Grid.Column="1" Background="#271F3A" CornerRadius="6" Padding="5,1" HorizontalAlignment="Left" VerticalAlignment="Center">
                                        <TextBlock x:Name="CurModelText" Text="Gemini 4 Neon" Foreground="#D4C2FF" FontFamily="Segoe UI" FontWeight="SemiBold" FontSize="9.5" TextTrimming="CharacterEllipsis"/>
                                    </Border>
                                    <TextBlock x:Name="SessionTotalText" Grid.Column="2" Text="0" Foreground="#FFFFFF" FontFamily="Segoe UI" FontWeight="Bold" FontSize="12" Margin="6,0,0,0" VerticalAlignment="Center"/>
                                </Grid>
                                <TextBlock x:Name="CurTaskTitleText" Text="-" Foreground="#A8A8BE" FontFamily="Microsoft YaHei UI" FontSize="9.5" TextTrimming="CharacterEllipsis"/>
                            </StackPanel>
                        </Border>

                        <!-- Gemini Bar -->
                        <Border Background="#171720" BorderBrush="#262634" BorderThickness="1" CornerRadius="8" Padding="7,4.5" Margin="0,0,0,4.5">
                            <StackPanel>
                                <Grid>
                                    <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                                    <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                        <Ellipse x:Name="GemDot" Width="6" Height="6" Fill="#46A758" Margin="0,0,5,0"/>
                                        <TextBlock Text="Gemini" Foreground="#EAEAF2" FontFamily="Segoe UI" FontWeight="SemiBold" FontSize="10.5"/>
                                        <TextBlock x:Name="GemAlertTag" Text="" Foreground="#E59A24" FontFamily="Microsoft YaHei UI" FontWeight="Bold" FontSize="9.5" Margin="5,0,0,0"/>
                                    </StackPanel>
                                    <TextBlock x:Name="GemSummaryText" Grid.Column="1" Text="5h 0 | 7d 0" Foreground="#D8D8E8" FontFamily="Segoe UI" FontWeight="SemiBold" FontSize="10"/>
                                </Grid>
                                <Border x:Name="GemTrack" Background="#252532" Height="3.5" CornerRadius="2" Margin="0,3.5,0,0">
                                    <Border x:Name="GemBar" HorizontalAlignment="Left" Width="10" CornerRadius="2" Background="#46A758"/>
                                </Border>
                            </StackPanel>
                        </Border>

                        <!-- Claude/GPT Bar -->
                        <Border Background="#171720" BorderBrush="#262634" BorderThickness="1" CornerRadius="8" Padding="7,4.5">
                            <StackPanel>
                                <Grid>
                                    <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                                    <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                        <Ellipse x:Name="CldDot" Width="6" Height="6" Fill="#9B6BFF" Margin="0,0,5,0"/>
                                        <TextBlock Text="Claude / GPT" Foreground="#EAEAF2" FontFamily="Segoe UI" FontWeight="SemiBold" FontSize="10.5"/>
                                        <TextBlock x:Name="CldAlertTag" Text="" Foreground="#E59A24" FontFamily="Microsoft YaHei UI" FontWeight="Bold" FontSize="9.5" Margin="5,0,0,0"/>
                                    </StackPanel>
                                    <TextBlock x:Name="CldSummaryText" Grid.Column="1" Text="5h 0 | 7d 0" Foreground="#D8D8E8" FontFamily="Segoe UI" FontWeight="SemiBold" FontSize="10"/>
                                </Grid>
                                <Border x:Name="CldTrack" Background="#252532" Height="3.5" CornerRadius="2" Margin="0,3.5,0,0">
                                    <Border x:Name="CldBar" HorizontalAlignment="Left" Width="10" CornerRadius="2" Background="#9B6BFF"/>
                                </Border>
                            </StackPanel>
                        </Border>

                        <!-- Expandable Details -->
                        <StackPanel x:Name="DetailsPanel" Visibility="Collapsed" Margin="0,6,0,0">
                            <Border Background="#15151E" BorderBrush="#252533" BorderThickness="1" CornerRadius="8" Padding="7,5" Margin="0,0,0,5">
                                <StackPanel>
                                    <Grid Margin="0,0,0,4">
                                        <TextBlock x:Name="HourlyTitleText" Text="今日分小时消耗" Foreground="#9A9AB2" FontFamily="Microsoft YaHei UI" FontWeight="SemiBold" FontSize="10"/>
                                        <TextBlock x:Name="TodayAvgText" Text="" HorizontalAlignment="Right" Foreground="#8E8EA6" FontFamily="Microsoft YaHei UI" FontSize="9.5"/>
                                    </Grid>
                                    <StackPanel x:Name="HourlyListPanel"/>
                                </StackPanel>
                            </Border>
                            <Border Background="#15151E" BorderBrush="#252533" BorderThickness="1" CornerRadius="8" Padding="7,5" Margin="0,0,0,5">
                                <StackPanel>
                                    <TextBlock x:Name="TaskCatTitleText" Text="任务分类消耗 (近24小时)" Foreground="#9A9AB2" FontFamily="Microsoft YaHei UI" FontWeight="SemiBold" FontSize="10" Margin="0,0,0,4"/>
                                    <StackPanel x:Name="CategoryListPanel"/>
                                </StackPanel>
                            </Border>
                            <Border Background="#15151E" BorderBrush="#252533" BorderThickness="1" CornerRadius="8" Padding="7,5">
                                <StackPanel>
                                    <TextBlock x:Name="TopTasksTitleText" Text="具体任务消耗 Top 4" Foreground="#9A9AB2" FontFamily="Microsoft YaHei UI" FontWeight="SemiBold" FontSize="10" Margin="0,0,0,4"/>
                                    <StackPanel x:Name="TopTasksPanel"/>
                                </StackPanel>
                            </Border>
                            <TextBlock x:Name="UpdatedText" Text="" Foreground="#6E6E85" FontFamily="Microsoft YaHei UI" FontSize="9" HorizontalAlignment="Right" Margin="0,4,14,0"/>
                        </StackPanel>
                    </StackPanel>

                    <!-- Right-edge Width Resize Thumb -->
                    <Thumb x:Name="RightResizeThumb" Width="6" HorizontalAlignment="Right" VerticalAlignment="Stretch" Margin="0,24,-8,14" Cursor="SizeWE" Opacity="0.01"/>

                    <!-- Bottom-Right Corner Triangle Resize Handle (◢) -->
                    <Thumb x:Name="CornerResizeThumb" Width="16" Height="16" HorizontalAlignment="Right" VerticalAlignment="Bottom" Margin="0,0,-6,-6" Cursor="SizeNWSE">
                        <Thumb.Template>
                            <ControlTemplate TargetType="Thumb">
                                <Canvas Width="16" Height="16" Background="Transparent">
                                    <Polygon Points="15,4 15,15 4,15" Fill="#669B6BFF"/>
                                    <Line X1="13" Y1="8" X2="8" Y2="13" Stroke="#D4C2FF" StrokeThickness="1.2"/>
                                    <Line X1="14" Y1="11" X2="11" Y2="14" Stroke="#D4C2FF" StrokeThickness="1.2"/>
                                </Canvas>
                            </ControlTemplate>
                        </Thumb.Template>
                    </Thumb>
                </Grid>
            </Border>

            <!-- Small Cute Mascot at Top-Left -->
            <Image x:Name="MascotImage"
                   Width="48" Height="48"
                   HorizontalAlignment="Left" VerticalAlignment="Top"
                   Margin="2,-4,0,0"
                   RenderOptions.BitmapScalingMode="HighQuality"
                   Effect="{StaticResource MascotGlow}"
                   Cursor="Hand">
                <Image.RenderTransform><TranslateTransform x:Name="MascotTranslate" Y="0"/></Image.RenderTransform>
            </Image>
        </Grid>

        <!-- ==================== 2. TOP SLIM BAR MODE ==================== -->
        <Grid x:Name="TopBarView" Visibility="Collapsed" Margin="6,4,8,8">
            <Border CornerRadius="18" Background="#EE111117" BorderBrush="#669B6BFF" BorderThickness="1.2" Effect="{StaticResource CardShadow}" Padding="9,4.5,9,4.5">
                <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                    <Image x:Name="TopMascot" Width="30" Height="30" Margin="0,0,7,0" RenderOptions.BitmapScalingMode="HighQuality" Effect="{StaticResource MascotGlow}" Cursor="Hand"/>
                    <Ellipse x:Name="TopNetDot" Width="7" Height="7" Fill="#46A758" Margin="0,0,4,0"/>
                    <TextBlock x:Name="TopNetText" Text="" Foreground="#8BE09B" FontFamily="Microsoft YaHei UI" FontSize="9.5" VerticalAlignment="Center" Margin="0,0,7,0"/>
                    <Border Background="#271F3A" CornerRadius="8" Padding="6,1.5" Margin="0,0,7,0" VerticalAlignment="Center">
                        <TextBlock x:Name="TopModelText" Text="Gemini 4 Neon" Foreground="#D8C8FF" FontFamily="Segoe UI" FontWeight="Bold" FontSize="10"/>
                    </Border>
                    <TextBlock x:Name="TopSubText" Text="" Foreground="#D6C2FF" FontFamily="Microsoft YaHei UI" FontWeight="SemiBold" FontSize="10" VerticalAlignment="Center" Margin="0,0,7,0"/>
                    <TextBlock x:Name="Top1hText" Text="1时 0" Foreground="#FFFFFF" FontFamily="Microsoft YaHei UI" FontWeight="Bold" FontSize="11" VerticalAlignment="Center" Margin="0,0,7,0"/>
                    <TextBlock x:Name="Top5hText" Text="5时 0" Foreground="#8BE09B" FontFamily="Microsoft YaHei UI" FontWeight="Bold" FontSize="11" VerticalAlignment="Center" Margin="0,0,7,0"/>
                    <TextBlock x:Name="Top24hText" Text="24时 0" Foreground="#C8B6FF" FontFamily="Microsoft YaHei UI" FontWeight="Bold" FontSize="11" VerticalAlignment="Center" Margin="0,0,7,0"/>
                    <Border Background="#253552" CornerRadius="8" Padding="6,1.5" Margin="0,0,7,0" VerticalAlignment="Center">
                        <TextBlock x:Name="TopCatText" Text="程序代码" Foreground="#7CC0FF" FontFamily="Microsoft YaHei UI" FontWeight="SemiBold" FontSize="9.5"/>
                    </Border>
                    <Button x:Name="TopRefreshBtn" Content="↻" Width="21" Height="21" Margin="0,0,3,0" Background="#262634" Foreground="#A8E6B4" BorderThickness="0" FontSize="11.5" Cursor="Hand"/>
                    <Button x:Name="TopModeBtn" Content="▤" Width="21" Height="21" Margin="0,0,3,0" Background="#262634" Foreground="#D4D4E4" BorderThickness="0" FontSize="10.5" Cursor="Hand"/>
                    <Button x:Name="TopSettingsBtn" Content="⚙" Width="21" Height="21" Margin="0,0,3,0" Background="#2D2542" Foreground="#E2D6FF" BorderThickness="0" FontSize="11" Cursor="Hand"/>
                    <Button x:Name="TopCloseBtn" Content="×" Width="21" Height="21" Background="#262634" Foreground="#A0A0B4" BorderThickness="0" FontSize="11.5" Cursor="Hand"/>
                </StackPanel>
            </Border>
        </Grid>

        <!-- ==================== 3. LEFT / RIGHT SLIM VERTICAL BAR MODE ==================== -->
        <Grid x:Name="SideBarView" Visibility="Collapsed" Margin="4,8,6,8" Width="76">
            <Border Margin="0,12,0,0" CornerRadius="16" Background="#EE111117" BorderBrush="#669B6BFF" BorderThickness="1.2" Effect="{StaticResource CardShadow}" Padding="5,26,5,8">
                <StackPanel HorizontalAlignment="Center">
                    <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,0,0,4">
                        <Ellipse x:Name="SideNetDot" Width="6.5" Height="6.5" Fill="#46A758" Margin="0,0,3,0"/>
                        <TextBlock x:Name="SideNetText" Text="OK" Foreground="#8BE09B" FontFamily="Segoe UI" FontSize="8.5"/>
                    </StackPanel>
                    <Border Background="#271F3A" CornerRadius="7" Padding="4,1.5" Margin="0,0,0,5" HorizontalAlignment="Center">
                        <TextBlock x:Name="SideModelText" Text="Gem 4" Foreground="#D8C8FF" FontFamily="Segoe UI" FontWeight="Bold" FontSize="8.5" TextTrimming="CharacterEllipsis" MaxWidth="60"/>
                    </Border>
                    <TextBlock x:Name="Side1hLbl" Text="1时" Foreground="#8E8EA6" FontFamily="Microsoft YaHei UI" FontSize="9" HorizontalAlignment="Center"/>
                    <TextBlock x:Name="Side1hVal" Text="0" Foreground="#FFFFFF" FontFamily="Segoe UI" FontWeight="Bold" FontSize="11.5" HorizontalAlignment="Center" Margin="0,0,0,4"/>

                    <TextBlock x:Name="Side5hLbl" Text="5时" Foreground="#8E8EA6" FontFamily="Microsoft YaHei UI" FontSize="9" HorizontalAlignment="Center"/>
                    <TextBlock x:Name="Side5hVal" Text="0" Foreground="#8BE09B" FontFamily="Segoe UI" FontWeight="Bold" FontSize="11.5" HorizontalAlignment="Center" Margin="0,0,0,4"/>

                    <TextBlock x:Name="Side24hLbl" Text="24时" Foreground="#8E8EA6" FontFamily="Microsoft YaHei UI" FontSize="9" HorizontalAlignment="Center"/>
                    <TextBlock x:Name="Side24hVal" Text="0" Foreground="#C8B6FF" FontFamily="Segoe UI" FontWeight="Bold" FontSize="11.5" HorizontalAlignment="Center" Margin="0,0,0,6"/>

                    <TextBlock Text="Gemini" Foreground="#8BE09B" FontFamily="Segoe UI" FontSize="8" HorizontalAlignment="Left" Margin="4,0,0,1"/>
                    <Border Background="#252532" Height="4" Width="54" CornerRadius="2" Margin="0,0,0,4"><Border x:Name="SideGemBar" HorizontalAlignment="Left" Width="10" CornerRadius="2" Background="#46A758"/></Border>
                    <TextBlock Text="Claude/GPT" Foreground="#C8B6FF" FontFamily="Segoe UI" FontSize="8" HorizontalAlignment="Left" Margin="4,0,0,1"/>
                    <Border Background="#252532" Height="4" Width="54" CornerRadius="2" Margin="0,0,0,7"><Border x:Name="SideCldBar" HorizontalAlignment="Left" Width="10" CornerRadius="2" Background="#9B6BFF"/></Border>

                    <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,0,0,3">
                        <Button x:Name="SideRefreshBtn" Content="↻" Width="24" Height="20" Margin="0,0,3,0" Background="#262634" Foreground="#A8E6B4" BorderThickness="0" FontSize="11" Cursor="Hand"/>
                        <Button x:Name="SideModeBtn" Content="▤" Width="24" Height="20" Background="#262634" Foreground="#D4D4E4" BorderThickness="0" FontSize="10.5" Cursor="Hand"/>
                    </StackPanel>
                    <Button x:Name="SideSettingsBtn" Content="⚙" Width="51" Height="20" Background="#2D2542" Foreground="#E2D6FF" BorderThickness="0" FontSize="11" Cursor="Hand"/>
                </StackPanel>
            </Border>
            <Image x:Name="SideMascot" Width="42" Height="42" HorizontalAlignment="Center" VerticalAlignment="Top" Margin="0,-2,0,0" RenderOptions.BitmapScalingMode="HighQuality" Effect="{StaticResource MascotGlow}" Cursor="Hand"/>
        </Grid>

        <!-- ==================== 4. MINI CHIBI PILL MODE ==================== -->
        <Grid x:Name="MiniView" Visibility="Collapsed" Margin="4,10,8,8">
            <Border x:Name="MiniBorder" Margin="10,8,0,0" CornerRadius="16" Background="#EE111117" BorderBrush="#669B6BFF" BorderThickness="1.2" Effect="{StaticResource CardShadow}" Padding="38,5,9,5">
                <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                    <StackPanel Margin="0,0,8,0">
                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                            <Ellipse x:Name="MiniNetDot" Width="6.5" Height="6.5" Fill="#46A758" Margin="0,0,4,0"/>
                            <Border Background="#271F3A" CornerRadius="6" Padding="4.5,0.5" Margin="0,0,5,0">
                                <TextBlock x:Name="MiniModelText" Text="Gemini 4 Neon" Foreground="#D8C8FF" FontFamily="Segoe UI" FontWeight="Bold" FontSize="9.5"/>
                            </Border>
                            <TextBlock x:Name="Mini1hText" Text="1时 0" Foreground="#FFFFFF" FontFamily="Microsoft YaHei UI" FontWeight="Bold" FontSize="10.5"/>
                        </StackPanel>
                        <TextBlock x:Name="Mini5hText" Text="5时 0 · 24时 0" Foreground="#B4A8E8" FontFamily="Microsoft YaHei UI" FontSize="9.5" Margin="0,1.5,0,0"/>
                    </StackPanel>
                    <Button x:Name="MiniRefreshBtn" Content="↻" Width="20" Height="20" Margin="0,0,2.5,0" Background="#262634" Foreground="#A8E6B4" BorderThickness="0" FontSize="11" Cursor="Hand"/>
                    <Button x:Name="MiniModeBtn" Content="▤" Width="20" Height="20" Margin="0,0,2.5,0" Background="#262634" Foreground="#D4D4E4" BorderThickness="0" FontSize="10.5" Cursor="Hand"/>
                    <Button x:Name="MiniSettingsBtn" Content="⚙" Width="20" Height="20" Background="#2D2542" Foreground="#E2D6FF" BorderThickness="0" FontSize="11" Cursor="Hand"/>
                </StackPanel>
            </Border>
            <Image x:Name="MiniMascot" Width="46" Height="46" HorizontalAlignment="Left" VerticalAlignment="Top" Margin="0,-2,0,0" RenderOptions.BitmapScalingMode="HighQuality" Effect="{StaticResource MascotGlow}" Cursor="Hand"/>
        </Grid>

        <!-- Global Top-Left Corner Triangle Scale Handle (◤) - scales entire UI panel in ALL modes -->
        <Thumb x:Name="TopLeftScaleThumb" Width="18" Height="18" HorizontalAlignment="Left" VerticalAlignment="Top" Margin="1,1,0,0" Panel.ZIndex="99" Cursor="SizeNWSE">
            <Thumb.Template>
                <ControlTemplate TargetType="Thumb">
                    <Canvas Width="18" Height="18" Background="Transparent">
                        <Polygon Points="1,1 14,1 1,14" Fill="#889B6BFF"/>
                        <Line X1="3" Y1="9" X2="9" Y2="3" Stroke="#EFE8FF" StrokeThickness="1.3"/>
                        <Line X1="3" Y1="5" X2="5" Y2="3" Stroke="#EFE8FF" StrokeThickness="1.3"/>
                    </Canvas>
                </ControlTemplate>
            </Thumb.Template>
        </Thumb>
    </Grid>
</Window>
"@

$reader = New-Object System.Xml.XmlNodeReader $xaml
$window = [Windows.Markup.XamlReader]::Load($reader)

# Views & scale controls
$uiScaleTransform = $window.FindName("UiScaleTransform")
$cardView = $window.FindName("CardView")
$topBarView = $window.FindName("TopBarView")
$sideBarView = $window.FindName("SideBarView")
$miniView = $window.FindName("MiniView")

# Card controls
$cardBorder = $window.FindName("CardBorder")
$headerGrid = $window.FindName("HeaderGrid")
$appTitleText = $window.FindName("AppTitleText")
$liveDot = $window.FindName("LiveDot")
$netStatusText = $window.FindName("NetStatusText")
$mascotImg = $window.FindName("MascotImage")
$mascotTranslate = $window.FindName("MascotTranslate")
$refreshBtn = $window.FindName("RefreshBtn")
$modeBtn = $window.FindName("ModeBtn")
$settingsBtn = $window.FindName("SettingsBtn")
$toggleBtn = $window.FindName("ToggleBtn")
$closeBtn = $window.FindName("CloseBtn")
$detailsPanel = $window.FindName("DetailsPanel")
$subBadgeBorder = $window.FindName("SubBadgeBorder")
$subTierText = $window.FindName("SubTierText")
$subDaysText = $window.FindName("SubDaysText")
$burnRateText = $window.FindName("BurnRateText")
$hourLabelText = $window.FindName("HourLabelText")
$label5hText = $window.FindName("Label5hText")
$label24hText = $window.FindName("Label24hText")
$val1hText = $window.FindName("Val1hText")
$val5hText = $window.FindName("Val5hText")
$val24hText = $window.FindName("Val24hText")
$curCatText = $window.FindName("CurCatText")
$curModelText = $window.FindName("CurModelText")
$curTaskTitleText = $window.FindName("CurTaskTitleText")
$sessionTotalText = $window.FindName("SessionTotalText")
$gemDot = $window.FindName("GemDot")
$gemAlertTag = $window.FindName("GemAlertTag")
$gemSummaryText = $window.FindName("GemSummaryText")
$gemTrack = $window.FindName("GemTrack")
$gemBar = $window.FindName("GemBar")
$cldDot = $window.FindName("CldDot")
$cldAlertTag = $window.FindName("CldAlertTag")
$cldSummaryText = $window.FindName("CldSummaryText")
$cldTrack = $window.FindName("CldTrack")
$cldBar = $window.FindName("CldBar")
$hourlyTitleText = $window.FindName("HourlyTitleText")
$taskCatTitleText = $window.FindName("TaskCatTitleText")
$topTasksTitleText = $window.FindName("TopTasksTitleText")
$todayAvgText = $window.FindName("TodayAvgText")
$hourlyListPanel = $window.FindName("HourlyListPanel")
$categoryListPanel = $window.FindName("CategoryListPanel")
$topTasksPanel = $window.FindName("TopTasksPanel")
$updatedText = $window.FindName("UpdatedText")
$cornerResizeThumb = $window.FindName("CornerResizeThumb")
$rightResizeThumb = $window.FindName("RightResizeThumb")
$topLeftScaleThumb = $window.FindName("TopLeftScaleThumb")

# Top bar controls
$topMascot = $window.FindName("TopMascot")
$topNetDot = $window.FindName("TopNetDot")
$topNetText = $window.FindName("TopNetText")
$topModelText = $window.FindName("TopModelText")
$topSubText = $window.FindName("TopSubText")
$top1hText = $window.FindName("Top1hText")
$top5hText = $window.FindName("Top5hText")
$top24hText = $window.FindName("Top24hText")
$topCatText = $window.FindName("TopCatText")
$topRefreshBtn = $window.FindName("TopRefreshBtn")
$topModeBtn = $window.FindName("TopModeBtn")
$topSettingsBtn = $window.FindName("TopSettingsBtn")
$topCloseBtn = $window.FindName("TopCloseBtn")

# Side bar controls
$sideMascot = $window.FindName("SideMascot")
$sideNetDot = $window.FindName("SideNetDot")
$sideNetText = $window.FindName("SideNetText")
$sideModelText = $window.FindName("SideModelText")
$side1hLbl = $window.FindName("Side1hLbl"); $side1hVal = $window.FindName("Side1hVal")
$side5hLbl = $window.FindName("Side5hLbl"); $side5hVal = $window.FindName("Side5hVal")
$side24hLbl = $window.FindName("Side24hLbl"); $side24hVal = $window.FindName("Side24hVal")
$sideGemBar = $window.FindName("SideGemBar"); $sideCldBar = $window.FindName("SideCldBar")
$sideRefreshBtn = $window.FindName("SideRefreshBtn")
$sideModeBtn = $window.FindName("SideModeBtn"); $sideSettingsBtn = $window.FindName("SideSettingsBtn")

# Mini pill controls
$miniBorder = $window.FindName("MiniBorder")
$miniMascot = $window.FindName("MiniMascot")
$miniNetDot = $window.FindName("MiniNetDot")
$miniModelText = $window.FindName("MiniModelText")
$mini1hText = $window.FindName("Mini1hText")
$mini5hText = $window.FindName("Mini5hText")
$miniRefreshBtn = $window.FindName("MiniRefreshBtn")
$miniModeBtn = $window.FindName("MiniModeBtn")
$miniSettingsBtn = $window.FindName("MiniSettingsBtn")

function Load-MascotImage([string]$style) {
    $p = if ($style -eq "slime" -and (Test-Path $slimePath)) { $slimePath } elseif (Test-Path $chibiPath) { $chibiPath } else { $slimePath }
    if (Test-Path $p) {
        $bi = New-Object System.Windows.Media.Imaging.BitmapImage
        $bi.BeginInit()
        $bi.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        $bi.UriSource = New-Object System.Uri($p)
        $bi.EndInit()
        $mascotImg.Source = $bi
        $topMascot.Source = $bi
        $sideMascot.Source = $bi
        $miniMascot.Source = $bi
    }
}

Load-MascotImage $script:settings.mascotStyle

# Gentle idle bobbing animation
$anim = New-Object System.Windows.Media.Animation.DoubleAnimation
$anim.From = 0; $anim.To = -3.0
$anim.Duration = [System.Windows.Duration]::new([TimeSpan]::FromSeconds(1.8))
$anim.AutoReverse = $true
$anim.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
$anim.EasingFunction = New-Object System.Windows.Media.Animation.SineEase
$mascotTranslate.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $anim)

$window.Opacity = $script:settings.opacity
$window.Topmost = $script:settings.topmost
$cardView.Width = $script:cardWidth
$uiScaleTransform.ScaleX = $script:uiScale
$uiScaleTransform.ScaleY = $script:uiScale

function Apply-MascotVisibility([bool]$show) {
    $vis = if ($show) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $mascotImg.Visibility = $vis
    $topMascot.Visibility = $vis
    $sideMascot.Visibility = $vis
    $miniMascot.Visibility = $vis
    if ($show) {
        $cardView.Margin = "6,14,10,10"
        $cardBorder.Margin = "0,10,0,0"
        $headerGrid.Margin = "44,0,0,5"
        $miniBorder.Margin = "10,8,0,0"
        $miniBorder.Padding = "38,5,8,5"
    } else {
        $cardView.Margin = "6,6,10,10"
        $cardBorder.Margin = "0,0,0,0"
        $headerGrid.Margin = "0,0,0,5"
        $miniBorder.Margin = "0,0,0,0"
        $miniBorder.Padding = "10,5,8,5"
    }
    if ($null -ne $script:miMascot) { $script:miMascot.IsChecked = $show }
}

function Anchor-ForMode([string]$mode) {
    $wa = [System.Windows.SystemParameters]::WorkArea
    $window.UpdateLayout()
    $w = if ($window.ActualWidth -gt 0) { $window.ActualWidth } else { 280 }
    $h = if ($window.ActualHeight -gt 0) { $window.ActualHeight } else { 250 }
    switch ($mode) {
        "top" {
            $window.Left = [Math]::Max($wa.Left + 8, $wa.Left + ($wa.Width - $w) / 2.0)
            $window.Top = $wa.Top + 6
        }
        "left" {
            $window.Left = $wa.Left + 6
            $window.Top = [Math]::Max($wa.Top + 8, $wa.Top + ($wa.Height - $h) / 2.0)
        }
        "right" {
            $window.Left = $wa.Right - $w - 6
            $window.Top = [Math]::Max($wa.Top + 8, $wa.Top + ($wa.Height - $h) / 2.0)
        }
        "mini" {
            $window.Left = $wa.Left + 8
            $window.Top = $wa.Bottom - $h - 74
        }
        default {
            $window.Left = $wa.Left + 8
            $window.Top = $wa.Bottom - $h - 74
        }
    }
}

function Set-LayoutMode([string]$mode, [bool]$save = $true) {
    if ($mode -notin @("card", "top", "left", "right", "mini")) { $mode = "card" }
    $script:layoutMode = $mode
    $cardView.Visibility = if ($mode -eq "card") { "Visible" } else { "Collapsed" }
    $topBarView.Visibility = if ($mode -eq "top") { "Visible" } else { "Collapsed" }
    $sideBarView.Visibility = if ($mode -in @("left", "right")) { "Visible" } else { "Collapsed" }
    $miniView.Visibility = if ($mode -eq "mini") { "Visible" } else { "Collapsed" }

    foreach ($k in @("card","top","left","right","mini")) {
        if ($script:modeMenuItems[$k]) { $script:modeMenuItems[$k].IsChecked = ($k -eq $mode) }
    }

    if ($save) {
        $cur = Load-HudSettings
        $cur.layoutMode = $mode
        Save-HudSettings $cur
        $script:settings = $cur
    }
    Anchor-ForMode $mode
}

function Apply-LocaleTexts {
    $window.Title = L "appTitle"
    $appTitleText.Text = L "appTitle"
    $label5hText.Text = L "last5h"
    $label24hText.Text = L "last24h"
    $side1hLbl.Text = L "short1h"; $side5hLbl.Text = L "short5h"; $side24hLbl.Text = L "short24h"
    $hourlyTitleText.Text = L "todayHourlyTitle"
    $taskCatTitleText.Text = L "taskCatTitle"
    $topTasksTitleText.Text = L "topTasksTitle"
    $refreshBtn.ToolTip = L "tipRefresh"; $topRefreshBtn.ToolTip = L "tipRefresh"; $sideRefreshBtn.ToolTip = L "tipRefresh"; $miniRefreshBtn.ToolTip = L "tipRefresh"
    $modeBtn.ToolTip = L "tipMode"; $topModeBtn.ToolTip = L "tipMode"; $sideModeBtn.ToolTip = L "tipMode"; $miniModeBtn.ToolTip = L "tipMode"
    $settingsBtn.ToolTip = L "tipSettings"; $topSettingsBtn.ToolTip = L "tipSettings"; $sideSettingsBtn.ToolTip = L "tipSettings"; $miniSettingsBtn.ToolTip = L "tipSettings"
    $toggleBtn.ToolTip = L "tipToggle"; $closeBtn.ToolTip = L "tipClose"; $topCloseBtn.ToolTip = L "tipClose"
    $mascotImg.ToolTip = L "tipMascot"; $miniMascot.ToolTip = L "tipMascot"
    $subBadgeBorder.ToolTip = L "tipSubBadge"
    $cornerResizeThumb.ToolTip = L "tipResize"; $rightResizeThumb.ToolTip = L "tipResize"; $topLeftScaleThumb.ToolTip = L "tipResize"

    if ($script:miModeRoot) { $script:miModeRoot.Header = L "menuMode" }
    if ($script:modeMenuItems["card"]) { $script:modeMenuItems["card"].Header = L "modeCard" }
    if ($script:modeMenuItems["top"]) { $script:modeMenuItems["top"].Header = L "modeTop" }
    if ($script:modeMenuItems["left"]) { $script:modeMenuItems["left"].Header = L "modeLeft" }
    if ($script:modeMenuItems["right"]) { $script:modeMenuItems["right"].Header = L "modeRight" }
    if ($script:modeMenuItems["mini"]) { $script:modeMenuItems["mini"].Header = L "modeMini" }
    if ($script:miSettings) { $script:miSettings.Header = L "menuSettings" }
    if ($script:miToggle) { $script:miToggle.Header = L "menuToggle" }
    if ($script:miMascot) { $script:miMascot.Header = L "menuMascot" }
    if ($script:miReset) { $script:miReset.Header = L "menuReset" }
    if ($script:miAutoStart) { $script:miAutoStart.Header = L "menuAutoStart" }
    if ($script:miOp1) { $script:miOp1.Header = L "menuOp95" }
    if ($script:miOp2) { $script:miOp2.Header = L "menuOp78" }
    if ($script:miTop) { $script:miTop.Header = L "menuTopmost" }
    if ($script:miExit) { $script:miExit.Header = L "menuExit" }
}

$script:isExpanded = -not $script:settings.compact
function Set-Expanded([bool]$expand) {
    $oldBottom = $window.Top + $window.ActualHeight
    $script:isExpanded = $expand
    if ($expand) { $detailsPanel.Visibility = "Visible"; $toggleBtn.Content = "▴" }
    else { $detailsPanel.Visibility = "Collapsed"; $toggleBtn.Content = "▾" }
    $window.UpdateLayout()
    if ($oldBottom -gt 100) { $window.Top = [Math]::Max(8, $oldBottom - $window.ActualHeight) }
}

# Draggable Resize: Top-Left Corner Triangle (◤) - proportional scale of ENTIRE UI panel (all modes), bottom-right anchored
$topLeftScaleThumb.Add_DragDelta({
    param($s, $e)
    $oldRight = $window.Left + $window.ActualWidth
    $oldBottom = $window.Top + $window.ActualHeight
    # Pulling up-left (negative delta) enlarges; pushing down-right (positive delta) shrinks
    $delta = (-$e.HorizontalChange - $e.VerticalChange) / 360.0
    $newSc = [Math]::Max(0.65, [Math]::Min(1.80, $script:uiScale + $delta))
    if ([Math]::Abs($newSc - $script:uiScale) -gt 0.002) {
        $script:uiScale = $newSc
        $uiScaleTransform.ScaleX = $newSc
        $uiScaleTransform.ScaleY = $newSc
        $window.UpdateLayout()
        $window.Left = [Math]::Max(0.0, $oldRight - $window.ActualWidth)
        $window.Top = [Math]::Max(0.0, $oldBottom - $window.ActualHeight)
    }
})
$topLeftScaleThumb.Add_DragCompleted({
    $cur = Load-HudSettings
    $cur.uiScale = [Math]::Round($script:uiScale, 2)
    Save-HudSettings $cur
})

# Draggable Resize: Bottom-Right Corner Triangle (width + scale!)
$cornerResizeThumb.Add_DragDelta({
    param($s, $e)
    $newW = [Math]::Max(215.0, [Math]::Min(480.0, $cardView.Width + $e.HorizontalChange))
    $cardView.Width = $newW
    $script:cardWidth = $newW
    if ([Math]::Abs($e.VerticalChange) -gt 0.5) {
        $deltaScale = $e.VerticalChange / 260.0
        $newSc = [Math]::Max(0.78, [Math]::Min(1.45, $script:uiScale + $deltaScale))
        $script:uiScale = $newSc
        $uiScaleTransform.ScaleX = $newSc
        $uiScaleTransform.ScaleY = $newSc
    }
})
$cornerResizeThumb.Add_DragCompleted({
    $cur = Load-HudSettings
    $cur.cardWidth = [Math]::Round($script:cardWidth, 1)
    $cur.uiScale = [Math]::Round($script:uiScale, 2)
    Save-HudSettings $cur
})

# Draggable Resize: Right Border (width only: widen / narrow)
$rightResizeThumb.Add_DragDelta({
    param($s, $e)
    $newW = [Math]::Max(215.0, [Math]::Min(480.0, $cardView.Width + $e.HorizontalChange))
    $cardView.Width = $newW
    $script:cardWidth = $newW
})
$rightResizeThumb.Add_DragCompleted({
    $cur = Load-HudSettings
    $cur.cardWidth = [Math]::Round($script:cardWidth, 1)
    Save-HudSettings $cur
})

# One-click cycle through all 5 layout modes (Card -> Top -> Left -> Right -> Mini -> Card)
function Cycle-LayoutMode {
    $order = @("card", "top", "left", "right", "mini")
    $idx = [Array]::IndexOf($order, $script:layoutMode)
    $next = $order[($idx + 1) % $order.Count]
    Set-LayoutMode $next $true
}

# Settings Dialog
function Show-SettingsDialog {
    $cur = Load-HudSettings
    $isAuto = Test-Path $startupLnk

    [xml]$dlgXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="$(L 'dlgTitle')"
        Width="355" SizeToContent="Height"
        WindowStartupLocation="CenterScreen"
        ResizeMode="NoResize"
        Topmost="True"
        Background="#14141C"
        Foreground="#F0F0F8">
    <Window.Resources>
        <Style TargetType="Button">
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border Background="{TemplateBinding Background}" CornerRadius="8">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>
    <StackPanel Margin="16">
        <TextBlock Text="$(L 'secDisplay')" FontWeight="Bold" FontSize="12.5" Foreground="#C8B6FF" Margin="0,0,0,8"/>
        <Grid Margin="0,0,0,6">
            <Grid.ColumnDefinitions><ColumnDefinition Width="105"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
            <TextBlock Text="$(L 'lblLanguage')" VerticalAlignment="Center" Foreground="#B4B4C8"/>
            <ComboBox x:Name="LangBox" Grid.Column="1" Height="26" Foreground="#111111">
                <ComboBoxItem Tag="auto" Content="$(L 'langAuto')"/>
                <ComboBoxItem Tag="zh-CN" Content="简体中文"/>
                <ComboBoxItem Tag="zh-TW" Content="繁體中文"/>
                <ComboBoxItem Tag="en" Content="English"/>
                <ComboBoxItem Tag="ja" Content="日本語"/>
                <ComboBoxItem Tag="ko" Content="한국어"/>
            </ComboBox>
        </Grid>
        <Grid Margin="0,0,0,6">
            <Grid.ColumnDefinitions><ColumnDefinition Width="105"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
            <TextBlock Text="$(L 'lblLayoutMode')" VerticalAlignment="Center" Foreground="#B4B4C8"/>
            <ComboBox x:Name="ModeBox" Grid.Column="1" Height="26" Foreground="#111111">
                <ComboBoxItem Tag="card" Content="$(L 'modeCard')"/>
                <ComboBoxItem Tag="top" Content="$(L 'modeTop')"/>
                <ComboBoxItem Tag="left" Content="$(L 'modeLeft')"/>
                <ComboBoxItem Tag="right" Content="$(L 'modeRight')"/>
                <ComboBoxItem Tag="mini" Content="$(L 'modeMini')"/>
            </ComboBox>
        </Grid>
        <Grid Margin="0,0,0,6">
            <Grid.ColumnDefinitions><ColumnDefinition Width="105"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
            <TextBlock Text="$(L 'lblMascotStyle')" VerticalAlignment="Center" Foreground="#B4B4C8"/>
            <ComboBox x:Name="MascotStyleBox" Grid.Column="1" Height="26" Foreground="#111111">
                <ComboBoxItem Tag="chibi" Content="$(L 'mascotChibi')"/>
                <ComboBoxItem Tag="slime" Content="$(L 'mascotSlime')"/>
            </ComboBox>
        </Grid>
        <CheckBox x:Name="ShowMascotChk" Content="$(L 'chkShowMascot')" Foreground="#E4E4F0" Margin="0,2,0,12"/>

        <TextBlock Text="$(L 'secSub')" FontWeight="Bold" FontSize="12.5" Foreground="#C8B6FF" Margin="0,0,0,8"/>
        <Grid Margin="0,0,0,6">
            <Grid.ColumnDefinitions><ColumnDefinition Width="105"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
            <TextBlock Text="$(L 'lblTier')" VerticalAlignment="Center" Foreground="#B4B4C8"/>
            <ComboBox x:Name="TierBox" Grid.Column="1" IsEditable="True" Height="26" Foreground="#111111">
                <ComboBoxItem Content="Free"/>
                <ComboBoxItem Content="Google AI Pro"/>
                <ComboBoxItem Content="Google AI Ultra"/>
                <ComboBoxItem Content="Enterprise / Team"/>
            </ComboBox>
        </Grid>
        <Grid Margin="0,0,0,12">
            <Grid.ColumnDefinitions><ColumnDefinition Width="105"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
            <TextBlock Text="$(L 'lblRenew')" VerticalAlignment="Center" Foreground="#B4B4C8"/>
            <TextBox x:Name="RenewBox" Grid.Column="1" Height="26" Padding="6,3" Background="#1E1E2A" Foreground="#F0F0F8" BorderBrush="#353548"/>
        </Grid>

        <TextBlock Text="$(L 'secBudget')" FontWeight="Bold" FontSize="12" Foreground="#C8B6FF" Margin="0,0,0,6"/>
        <Grid Margin="0,0,0,5"><Grid.ColumnDefinitions><ColumnDefinition Width="145"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions><TextBlock Text="$(L 'lblG5')" VerticalAlignment="Center" Foreground="#B4B4C8"/><TextBox x:Name="G5Box" Grid.Column="1" Height="23" Padding="6,2" Background="#1E1E2A" Foreground="#F0F0F8" BorderBrush="#353548"/></Grid>
        <Grid Margin="0,0,0,5"><Grid.ColumnDefinitions><ColumnDefinition Width="145"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions><TextBlock Text="$(L 'lblG7')" VerticalAlignment="Center" Foreground="#B4B4C8"/><TextBox x:Name="G7Box" Grid.Column="1" Height="23" Padding="6,2" Background="#1E1E2A" Foreground="#F0F0F8" BorderBrush="#353548"/></Grid>
        <Grid Margin="0,0,0,5"><Grid.ColumnDefinitions><ColumnDefinition Width="145"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions><TextBlock Text="$(L 'lblC5')" VerticalAlignment="Center" Foreground="#B4B4C8"/><TextBox x:Name="C5Box" Grid.Column="1" Height="23" Padding="6,2" Background="#1E1E2A" Foreground="#F0F0F8" BorderBrush="#353548"/></Grid>
        <Grid Margin="0,0,0,5"><Grid.ColumnDefinitions><ColumnDefinition Width="145"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions><TextBlock Text="$(L 'lblC7')" VerticalAlignment="Center" Foreground="#B4B4C8"/><TextBox x:Name="C7Box" Grid.Column="1" Height="23" Padding="6,2" Background="#1E1E2A" Foreground="#F0F0F8" BorderBrush="#353548"/></Grid>
        <Grid Margin="0,0,0,10"><Grid.ColumnDefinitions><ColumnDefinition Width="145"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions><TextBlock Text="$(L 'lblWarnPct')" VerticalAlignment="Center" Foreground="#B4B4C8"/><TextBox x:Name="WarnBox" Grid.Column="1" Height="23" Padding="6,2" Background="#1E1E2A" Foreground="#F0F0F8" BorderBrush="#353548"/></Grid>

        <CheckBox x:Name="AutoStartChk" Content="$(L 'chkAutoStart')" Foreground="#E4E4F0" Margin="0,0,0,12"/>

        <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
            <Button x:Name="CancelBtn" Content="$(L 'btnCancel')" Width="72" Height="28" Margin="0,0,8,0" Background="#262634" Foreground="#D4D4E4" BorderThickness="0" Cursor="Hand"/>
            <Button x:Name="SaveBtn" Content="$(L 'btnSave')" Width="86" Height="28" Background="#7B4CE2" Foreground="#FFFFFF" BorderThickness="0" FontWeight="Bold" Cursor="Hand"/>
        </StackPanel>
    </StackPanel>
</Window>
"@
    $dr = New-Object System.Xml.XmlNodeReader $dlgXaml
    $dlg = [Windows.Markup.XamlReader]::Load($dr)
    $langBox = $dlg.FindName("LangBox")
    $modeBox = $dlg.FindName("ModeBox")
    $mascotStyleBox = $dlg.FindName("MascotStyleBox")
    $mascotChk = $dlg.FindName("ShowMascotChk")
    $tierBox = $dlg.FindName("TierBox")
    $renewBox = $dlg.FindName("RenewBox")
    $g5Box = $dlg.FindName("G5Box"); $g7Box = $dlg.FindName("G7Box")
    $c5Box = $dlg.FindName("C5Box"); $c7Box = $dlg.FindName("C7Box")
    $warnBox = $dlg.FindName("WarnBox"); $autoChk = $dlg.FindName("AutoStartChk")
    $saveBtn = $dlg.FindName("SaveBtn"); $cancelBtn = $dlg.FindName("CancelBtn")

    foreach ($it in $langBox.Items) { if ($it.Tag -eq $cur.language) { $langBox.SelectedItem = $it; break } }
    if ($null -eq $langBox.SelectedItem) { $langBox.SelectedIndex = 0 }
    foreach ($it in $modeBox.Items) { if ($it.Tag -eq $cur.layoutMode) { $modeBox.SelectedItem = $it; break } }
    if ($null -eq $modeBox.SelectedItem) { $modeBox.SelectedIndex = 0 }
    foreach ($it in $mascotStyleBox.Items) { if ($it.Tag -eq $cur.mascotStyle) { $mascotStyleBox.SelectedItem = $it; break } }
    if ($null -eq $mascotStyleBox.SelectedItem) { $mascotStyleBox.SelectedIndex = 0 }

    $mascotChk.IsChecked = [bool]$cur.showMascot
    $tierBox.Text = $cur.subscription.tier
    $renewBox.Text = if ($cur.subscription.renewDate) { $cur.subscription.renewDate } else { (Get-Date).AddDays(30).ToString("yyyy-MM-dd") }
    $g5Box.Text = [Math]::Round($cur.budgets.gemini5h / 1000000.0, 1).ToString()
    $g7Box.Text = [Math]::Round($cur.budgets.gemini7d / 1000000.0, 1).ToString()
    $c5Box.Text = [Math]::Round($cur.budgets.claude5h / 1000000.0, 1).ToString()
    $c7Box.Text = [Math]::Round($cur.budgets.claude7d / 1000000.0, 1).ToString()
    $warnBox.Text = $cur.budgets.warnPercent.ToString()
    $autoChk.IsChecked = $isAuto

    $cancelBtn.Add_Click({ $dlg.Close() })
    $saveBtn.Add_Click({
        $cur.language = if ($langBox.SelectedItem) { [string]$langBox.SelectedItem.Tag } else { "auto" }
        $cur.layoutMode = if ($modeBox.SelectedItem) { [string]$modeBox.SelectedItem.Tag } else { "card" }
        $cur.mascotStyle = if ($mascotStyleBox.SelectedItem) { [string]$mascotStyleBox.SelectedItem.Tag } else { "chibi" }
        $cur.showMascot = [bool]$mascotChk.IsChecked
        $cur.subscription.tier = $tierBox.Text.Trim()
        $cur.subscription.renewDate = $renewBox.Text.Trim()
        $v = 0.0
        if ([double]::TryParse($g5Box.Text, [ref]$v)) { $cur.budgets.gemini5h = [Math]::Max(0, $v) * 1000000.0 }
        if ([double]::TryParse($g7Box.Text, [ref]$v)) { $cur.budgets.gemini7d = [Math]::Max(0, $v) * 1000000.0 }
        if ([double]::TryParse($c5Box.Text, [ref]$v)) { $cur.budgets.claude5h = [Math]::Max(0, $v) * 1000000.0 }
        if ([double]::TryParse($c7Box.Text, [ref]$v)) { $cur.budgets.claude7d = [Math]::Max(0, $v) * 1000000.0 }
        $w = 80
        if ([int]::TryParse($warnBox.Text, [ref]$w)) { $cur.budgets.warnPercent = [Math]::Max(10, [Math]::Min(99, $w)) }

        Save-HudSettings $cur
        $script:settings = $cur
        $script:activeLocale = Resolve-Locale $cur.language
        Load-MascotImage $cur.mascotStyle
        Apply-LocaleTexts
        Apply-MascotVisibility ([bool]$cur.showMascot)
        Set-LayoutMode $cur.layoutMode $false
        Set-AutoStart ([bool]$autoChk.IsChecked)
        $script:miAutoStart.IsChecked = [bool]$autoChk.IsChecked
        Update-HudStats
        $dlg.Close()
    })
    $dlg.ShowDialog() | Out-Null
}

# Context Menu
$ctx = New-Object System.Windows.Controls.ContextMenu

$script:miModeRoot = New-Object System.Windows.Controls.MenuItem
$script:modeMenuItems = @{}
foreach ($m in @("card", "top", "left", "right", "mini")) {
    $subMi = New-Object System.Windows.Controls.MenuItem
    $subMi.IsCheckable = $true
    $subMi.IsChecked = ($script:layoutMode -eq $m)
    $modeId = $m
    $subMi.Add_Click({ Set-LayoutMode $modeId $true }.GetNewClosure())
    $script:miModeRoot.Items.Add($subMi) | Out-Null
    $script:modeMenuItems[$m] = $subMi
}
$ctx.Items.Add($script:miModeRoot) | Out-Null

$script:miSettings = New-Object System.Windows.Controls.MenuItem
$script:miSettings.Add_Click({ Show-SettingsDialog })
$ctx.Items.Add($script:miSettings) | Out-Null

$script:miToggle = New-Object System.Windows.Controls.MenuItem
$script:miToggle.Add_Click({ if ($script:layoutMode -ne "card") { Set-LayoutMode "card" $true }; Set-Expanded (-not $script:isExpanded) })
$ctx.Items.Add($script:miToggle) | Out-Null

$script:miMascot = New-Object System.Windows.Controls.MenuItem
$script:miMascot.IsCheckable = $true
$script:miMascot.IsChecked = [bool]$script:settings.showMascot
$script:miMascot.Add_Click({
    $cur = Load-HudSettings; $cur.showMascot = [bool]$script:miMascot.IsChecked
    Save-HudSettings $cur; $script:settings = $cur
    Apply-MascotVisibility ([bool]$cur.showMascot)
})
$ctx.Items.Add($script:miMascot) | Out-Null

$script:miReset = New-Object System.Windows.Controls.MenuItem
$script:miReset.Add_Click({
    $script:cardWidth = 268.0; $script:uiScale = 1.0
    $cardView.Width = 268.0; $uiScaleTransform.ScaleX = 1.0; $uiScaleTransform.ScaleY = 1.0
    $cur = Load-HudSettings; $cur.cardWidth = 268.0; $cur.uiScale = 1.0; Save-HudSettings $cur
    Anchor-ForMode $script:layoutMode
})
$ctx.Items.Add($script:miReset) | Out-Null

$script:miAutoStart = New-Object System.Windows.Controls.MenuItem
$script:miAutoStart.IsCheckable = $true; $script:miAutoStart.IsChecked = (Test-Path $startupLnk)
$script:miAutoStart.Add_Click({ Set-AutoStart ([bool]$script:miAutoStart.IsChecked) })
$ctx.Items.Add($script:miAutoStart) | Out-Null

$script:miOp1 = New-Object System.Windows.Controls.MenuItem; $script:miOp1.Add_Click({ $window.Opacity = 0.95 }); $ctx.Items.Add($script:miOp1) | Out-Null
$script:miOp2 = New-Object System.Windows.Controls.MenuItem; $script:miOp2.Add_Click({ $window.Opacity = 0.78 }); $ctx.Items.Add($script:miOp2) | Out-Null
$script:miTop = New-Object System.Windows.Controls.MenuItem; $script:miTop.IsCheckable = $true; $script:miTop.IsChecked = $window.Topmost; $script:miTop.Add_Click({ $window.Topmost = $script:miTop.IsChecked }); $ctx.Items.Add($script:miTop) | Out-Null
$ctx.Items.Add((New-Object System.Windows.Controls.Separator)) | Out-Null
$script:miExit = New-Object System.Windows.Controls.MenuItem; $script:miExit.Add_Click({ $window.Close() }); $ctx.Items.Add($script:miExit) | Out-Null

$window.ContextMenu = $ctx

Apply-LocaleTexts
Apply-MascotVisibility ([bool]$script:settings.showMascot)

$window.Add_ContentRendered({
    if ($script:isExpanded) { $detailsPanel.Visibility = "Visible"; $toggleBtn.Content = "▴" }
    Set-LayoutMode $script:layoutMode $false
})

# Drag window
$script:mouseDownPos = $null
$window.Add_MouseLeftButtonDown({
    param($s, $e)
    $script:mouseDownPos = $e.GetPosition($window)
    try { $window.DragMove() } catch {}
})

# Clicking mascot in Card mode minimizes to Mini Chibi Pill; clicking in Mini/Side/Top restores Card!
$mascotImg.Add_MouseLeftButtonUp({
    param($s, $e)
    if ($null -ne $script:mouseDownPos) {
        $p = $e.GetPosition($window)
        if (([Math]::Abs($p.X - $script:mouseDownPos.X) + [Math]::Abs($p.Y - $script:mouseDownPos.Y)) -lt 6) {
            Set-LayoutMode "mini" $true
        }
    }
})
$miniMascot.Add_MouseLeftButtonUp({
    param($s, $e)
    if ($null -ne $script:mouseDownPos) {
        $p = $e.GetPosition($window)
        if (([Math]::Abs($p.X - $script:mouseDownPos.X) + [Math]::Abs($p.Y - $script:mouseDownPos.Y)) -lt 6) {
            Set-LayoutMode "card" $true
        }
    }
})
$topMascot.Add_MouseLeftButtonUp({
    param($s, $e)
    if ($null -ne $script:mouseDownPos) {
        $p = $e.GetPosition($window)
        if (([Math]::Abs($p.X - $script:mouseDownPos.X) + [Math]::Abs($p.Y - $script:mouseDownPos.Y)) -lt 6) {
            Set-LayoutMode "card" $true
        }
    }
})
$sideMascot.Add_MouseLeftButtonUp({
    param($s, $e)
    if ($null -ne $script:mouseDownPos) {
        $p = $e.GetPosition($window)
        if (([Math]::Abs($p.X - $script:mouseDownPos.X) + [Math]::Abs($p.Y - $script:mouseDownPos.Y)) -lt 6) {
            Set-LayoutMode "card" $true
        }
    }
})

$subBadgeBorder.Add_MouseLeftButtonUp({
    param($s, $e)
    if ($null -ne $script:mouseDownPos) {
        $p = $e.GetPosition($window)
        if (([Math]::Abs($p.X - $script:mouseDownPos.X) + [Math]::Abs($p.Y - $script:mouseDownPos.Y)) -lt 6) { Show-SettingsDialog }
    }
})

function Force-RefreshNow {
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = "node"
        $psi.Arguments = "`"$collectorScript`" --once"
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true
        $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
        $p = [System.Diagnostics.Process]::Start($psi)
        $out = $p.StandardOutput.ReadToEnd()
        $p.WaitForExit(3500) | Out-Null
        if (-not [string]::IsNullOrWhiteSpace($out)) {
            [System.IO.File]::WriteAllText($statsPath, $out, [System.Text.UTF8Encoding]::new($false))
        }
    } catch {}
    Update-HudStats
}

$refreshBtn.Add_Click({ Force-RefreshNow })
$topRefreshBtn.Add_Click({ Force-RefreshNow })
$sideRefreshBtn.Add_Click({ Force-RefreshNow })
$miniRefreshBtn.Add_Click({ Force-RefreshNow })

$modeBtn.Add_Click({ Cycle-LayoutMode })
$topModeBtn.Add_Click({ Cycle-LayoutMode })
$sideModeBtn.Add_Click({ Cycle-LayoutMode })
$miniModeBtn.Add_Click({ Cycle-LayoutMode })

$settingsBtn.Add_Click({ Show-SettingsDialog })
$topSettingsBtn.Add_Click({ Show-SettingsDialog })
$sideSettingsBtn.Add_Click({ Show-SettingsDialog })
$miniSettingsBtn.Add_Click({ Show-SettingsDialog })

$toggleBtn.Add_Click({ Set-Expanded (-not $script:isExpanded) })
$closeBtn.Add_Click({ $window.Close() })
$topCloseBtn.Add_Click({ $window.Close() })

function Apply-AlertBar($barCtrl, $trackCtrl, $dotCtrl, $tagCtrl, $sideBarCtrl, $alert5, $alert7, $fallbackRatio, $defaultHex) {
    $maxBarW = if ($trackCtrl.ActualWidth -gt 40) { $trackCtrl.ActualWidth } else { [Math]::Max(150.0, $cardView.Width - 46.0) }
    $best = $null
    if ($alert5 -and $null -ne $alert5.percent) { $best = $alert5 }
    if ($alert7 -and $null -ne $alert7.percent) {
        if ($null -eq $best -or $alert7.percent -gt $best.percent) { $best = $alert7 }
    }
    $ratio = $fallbackRatio
    $colorHex = $defaultHex
    if ($null -ne $best) {
        $pct = [double]$best.percent
        $ratio = $pct / 100.0
        if ($best.level -eq "danger") {
            $colorHex = "#E54D66"
            $tagCtrl.Text = (L "dangerTag").Replace("{pct}", "$pct"); $tagCtrl.Foreground = Get-Brush $colorHex
        } elseif ($best.level -eq "warn") {
            $colorHex = "#E59A24"
            $tagCtrl.Text = (L "warnTag").Replace("{pct}", "$pct"); $tagCtrl.Foreground = Get-Brush $colorHex
        } else {
            $tagCtrl.Text = "$pct%"; $tagCtrl.Foreground = Get-Brush "#8E8EA6"
        }
    } else {
        $tagCtrl.Text = ""
    }
    $b = Get-Brush $colorHex
    $barCtrl.Width = [Math]::Max(6.0, [Math]::Min($maxBarW, $ratio * $maxBarW))
    $barCtrl.Background = $b; $dotCtrl.Fill = $b
    $sideBarCtrl.Width = [Math]::Max(4.0, [Math]::Min(46.0, $ratio * 46.0))
    $sideBarCtrl.Background = $b
}

function Update-HudStats {
    if (-not (Test-Path $statsPath)) { return }
    try {
        $raw = Get-Content $statsPath -Raw -Encoding UTF8
        if ([string]::IsNullOrWhiteSpace($raw)) { return }
        $d = $raw | ConvertFrom-Json

        if ($d.locale -and $d.locale -ne $script:activeLocale) {
            $script:activeLocale = $d.locale; Apply-LocaleTexts
        }
        if ($null -ne $d.showMascot) {
            $wantShow = [bool]$d.showMascot
            if ($wantShow -ne ($mascotImg.Visibility -eq "Visible")) { Apply-MascotVisibility $wantShow }
        }

        # 4-color Network Status (gray=offline, red=congested, yellow=fair, green=excellent)
        $net = $d.network
        if ($net) {
            $netColorHex = if ($net.color) { [string]$net.color } else { "#46A758" }
            $nb = Get-Brush $netColorHex
            $liveDot.Fill = $nb; $topNetDot.Fill = $nb; $sideNetDot.Fill = $nb; $miniNetDot.Fill = $nb
            $netLabel = switch ($net.status) {
                "offline"   { L "netOffline" }
                "congested" { "$(L 'netCongested') $($net.latencyMs)ms" }
                "fair"      { "$(L 'netFair') $($net.latencyMs)ms" }
                default     { "$(L 'netGood') $($net.latencyMs)ms" }
            }
            $netStatusText.Text = $netLabel; $netStatusText.Foreground = $nb
            $topNetText.Text = $netLabel; $topNetText.Foreground = $nb
            $sideNetText.Text = if ($net.status -eq "offline") { "OFF" } else { "$($net.latencyMs)ms" }
            $sideNetText.Foreground = $nb
        }

        $sub = $d.subscription
        $tierStr = if ($sub.hasManualTier) { $sub.tier } else { L "subAutoTier" }
        $subTierText.Text = "★ $tierStr"
        if ($null -ne $sub.daysRemaining) {
            $daysStr = if ($sub.daysRemaining -ge 0) { (L "subDaysLeft").Replace("{days}", "$($sub.daysRemaining)") } else { (L "subDaysExpired").Replace("{days}", "$([Math]::Abs($sub.daysRemaining))") }
        } else {
            $daysStr = ((L "subAutoReset").Replace("{d}", "$($sub.autoReset7dDays)")).Replace("{h}", "$($sub.autoReset7dHours)")
        }
        $subDaysText.Text = $daysStr
        if ($sub.status -eq "expired") { $subBadgeBorder.BorderBrush = Get-Brush "#99E54D66"; $subDaysText.Foreground = Get-Brush "#FF8EA1" }
        elseif ($sub.status -eq "soon") { $subBadgeBorder.BorderBrush = Get-Brush "#99E59A24"; $subDaysText.Foreground = Get-Brush "#FFD17A" }
        else { $subBadgeBorder.BorderBrush = Get-Brush "#669B6BFF"; $subDaysText.Foreground = Get-Brush "#C8B6FF" }

        $s1 = Format-Tokens $d.todayHourly.currentHour
        $s5 = Format-Tokens $d.window5h.all.total
        $s24 = Format-Tokens $d.window24h.all.total

        # Card trio
        $hourLabelText.Text = (L "thisHour").Replace("{label}", "$($d.todayHourly.currentHourLabel)")
        $val1hText.Text = $s1; $val5hText.Text = $s5; $val24hText.Text = $s24

        # Top bar / Side bar / Mini pill
        $topSubText.Text = if ($sub.tier) { "★ $tierStr · $daysStr" } else { "" }
        $top1hText.Text = "$(L 'short1h') $s1"
        $top5hText.Text = "$(L 'short5h') $s5"
        $top24hText.Text = "$(L 'short24h') $s24"
        $side1hVal.Text = $s1; $side5hVal.Text = $s5; $side24hVal.Text = $s24
        $mini1hText.Text = "$(L 'short1h') $s1"
        $mini5hText.Text = "$(L 'short5h') $s5 · $(L 'short24h') $s24"

        # Current session + base model name across ALL modes
        $cs = $d.currentSession
        $modelBase = Format-ModelName $cs.model
        $modelShort = Format-ModelShort $cs.model
        $curModelText.Text = $modelBase
        $topModelText.Text = $modelBase
        $sideModelText.Text = $modelShort
        $miniModelText.Text = $modelBase
        $sessionTotalText.Text = Format-Tokens $cs.total
        $curTaskTitleText.Text = if ($cs.title -and $cs.title -ne "暂无活跃会话") { $cs.title } else { L "noSession" }
        $catText = LCat $cs.categoryId $cs.categoryLabel
        $curCatText.Text = $catText; $topCatText.Text = $catText
        if ($cs.categoryColor) {
            $cb = Get-Brush $cs.categoryColor
            $curCatText.Foreground = $cb; $topCatText.Foreground = $cb
        }
        $burnRateText.Text = ((L "burnFmt").Replace("{rate}", (Format-Tokens $d.burnRatePerMin))).Replace("{cache}", "$($cs.cacheHitRate)")

        # Alert bars
        $g5 = $d.window5h.gemini; $g7 = $d.window7d.gemini
        $c5 = $d.window5h.claude_gpt; $c7 = $d.window7d.claude_gpt
        $all7 = [Math]::Max(1.0, [double]$d.window7d.all.total)
        $gemSummaryText.Text = "5h $(Format-Tokens $g5.total) | 7d $(Format-Tokens $g7.total)"
        $cldSummaryText.Text = "5h $(Format-Tokens $c5.total) | 7d $(Format-Tokens $c7.total)"
        Apply-AlertBar $gemBar $gemTrack $gemDot $gemAlertTag $sideGemBar $d.alerts.gemini5h $d.alerts.gemini7d ($g7.total / $all7) "#46A758"
        Apply-AlertBar $cldBar $cldTrack $cldDot $cldAlertTag $sideCldBar $d.alerts.claude5h $d.alerts.claude7d ($c7.total / $all7) "#9B6BFF"

        if ($script:isExpanded -and $script:layoutMode -eq "card") {
            $todayAvgText.Text = ((L "todayAvg").Replace("{today}", (Format-Tokens $d.today.total))).Replace("{avg}", (Format-Tokens $d.todayHourly.avgPerHour))

            $hourlyListPanel.Children.Clear()
            $nonZeroHours = @($d.todayHourly.slots | Where-Object { $_.total -gt 0 })
            $recentHours = if ($nonZeroHours.Count -gt 5) { $nonZeroHours[-5..-1] } else { $nonZeroHours }
            $maxH = 1.0; foreach ($s in $recentHours) { if ($s.total -gt $maxH) { $maxH = [double]$s.total } }
            $barMaxW = [Math]::Max(80.0, $cardView.Width - 144.0)
            foreach ($s in $recentHours) {
                $g = New-Object System.Windows.Controls.Grid; $g.Margin = "0,1.5,0,1.5"
                $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = "38"
                $c2 = New-Object System.Windows.Controls.ColumnDefinition; $c2.Width = "*"
                $c3 = New-Object System.Windows.Controls.ColumnDefinition; $c3.Width = "46"
                $g.ColumnDefinitions.Add($c1); $g.ColumnDefinitions.Add($c2); $g.ColumnDefinitions.Add($c3)
                $t1 = New-Object System.Windows.Controls.TextBlock; $t1.Text = $s.label; $t1.Foreground = Get-Brush "#9A9AB2"; $t1.FontSize = 9.5; [System.Windows.Controls.Grid]::SetColumn($t1, 0)
                $barBg = New-Object System.Windows.Controls.Border; $barBg.Background = Get-Brush "#222230"; $barBg.Height = 5; $barBg.CornerRadius = 2; $barBg.Margin = "2,0,4,0"; $barBg.VerticalAlignment = "Center"
                $barFg = New-Object System.Windows.Controls.Border; $barFg.Background = Get-Brush "#7B5CFF"; $barFg.HorizontalAlignment = "Left"; $barFg.CornerRadius = 2; $barFg.Width = [Math]::Max(4.0, ([double]$s.total / $maxH) * $barMaxW)
                $barBg.Child = $barFg; [System.Windows.Controls.Grid]::SetColumn($barBg, 1)
                $t3 = New-Object System.Windows.Controls.TextBlock; $t3.Text = Format-Tokens $s.total; $t3.Foreground = Get-Brush "#E2E2F0"; $t3.FontSize = 9.5; $t3.HorizontalAlignment = "Right"; [System.Windows.Controls.Grid]::SetColumn($t3, 2)
                $g.Children.Add($t1) | Out-Null; $g.Children.Add($barBg) | Out-Null; $g.Children.Add($t3) | Out-Null
                $hourlyListPanel.Children.Add($g) | Out-Null
            }

            $categoryListPanel.Children.Clear()
            $activeCats = @($d.categories24h | Where-Object { $_.total -gt 0 })
            if ($activeCats.Count -eq 0) { $activeCats = @($d.categories7d | Where-Object { $_.total -gt 0 }) }
            foreach ($cat in $activeCats) {
                $g = New-Object System.Windows.Controls.Grid; $g.Margin = "0,1.5,0,1.5"
                $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = "*"
                $c2 = New-Object System.Windows.Controls.ColumnDefinition; $c2.Width = "Auto"
                $g.ColumnDefinitions.Add($c1); $g.ColumnDefinitions.Add($c2)
                $sp = New-Object System.Windows.Controls.StackPanel; $sp.Orientation = "Horizontal"
                $dot = New-Object System.Windows.Shapes.Ellipse; $dot.Width = 6; $dot.Height = 6; $dot.Margin = "0,0,5,0"; $dot.Fill = Get-Brush $cat.color
                $lbl = New-Object System.Windows.Controls.TextBlock; $lbl.Text = "$(LCat $cat.id $cat.label) ($($cat.tasks))"; $lbl.Foreground = Get-Brush "#DCDCE8"; $lbl.FontSize = 9.5
                $sp.Children.Add($dot) | Out-Null; $sp.Children.Add($lbl) | Out-Null; [System.Windows.Controls.Grid]::SetColumn($sp, 0)
                $val = New-Object System.Windows.Controls.TextBlock; $val.Text = "$(Format-Tokens $cat.total) · $($cat.percent)%"; $val.Foreground = Get-Brush $cat.color; $val.FontSize = 9.5; $val.FontWeight = "SemiBold"; [System.Windows.Controls.Grid]::SetColumn($val, 1)
                $g.Children.Add($sp) | Out-Null; $g.Children.Add($val) | Out-Null
                $categoryListPanel.Children.Add($g) | Out-Null
            }

            $topTasksPanel.Children.Clear()
            $tasks = if ($d.topTasks24h.Count -gt 0) { $d.topTasks24h } else { $d.topTasks7d }
            $titleMaxW = [Math]::Max(130.0, $cardView.Width - 92.0)
            foreach ($tk in ($tasks | Select-Object -First 4)) {
                $g = New-Object System.Windows.Controls.Grid; $g.Margin = "0,1.5,0,1.5"
                $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = "*"
                $c2 = New-Object System.Windows.Controls.ColumnDefinition; $c2.Width = "Auto"
                $g.ColumnDefinitions.Add($c1); $g.ColumnDefinitions.Add($c2)
                $t1 = New-Object System.Windows.Controls.TextBlock; $t1.Text = "[$(LCat $tk.categoryId $tk.categoryLabel)] $($tk.title)"; $t1.Foreground = Get-Brush "#CBCBDE"; $t1.FontSize = 9.5; $t1.TextTrimming = "CharacterEllipsis"; $t1.MaxWidth = $titleMaxW; [System.Windows.Controls.Grid]::SetColumn($t1, 0)
                $t2 = New-Object System.Windows.Controls.TextBlock; $t2.Text = Format-Tokens $tk.total; $t2.Foreground = Get-Brush $tk.categoryColor; $t2.FontSize = 9.5; $t2.FontWeight = "SemiBold"; $t2.Margin = "6,0,0,0"; [System.Windows.Controls.Grid]::SetColumn($t2, 1)
                $g.Children.Add($t1) | Out-Null; $g.Children.Add($t2) | Out-Null
                $topTasksPanel.Children.Add($g) | Out-Null
            }
        }

        $updatedText.Text = (L "syncedAt").Replace("{time}", (Get-Date).ToString("HH:mm:ss"))
    } catch {}
}

$timer = New-Object System.Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromSeconds(2)
$timer.Add_Tick({ Update-HudStats })
$timer.Start()
Update-HudStats

$window.Add_Closing({
    $timer.Stop()
    try { if ($null -ne $nodeProc -and -not $nodeProc.HasExited) { $nodeProc.Kill() } } catch {}
    if (Test-Path $pidPath) {
        $cur = (Get-Content $pidPath -Raw).Trim()
        if ($cur -eq "$PID") { Remove-Item $pidPath -Force -ErrorAction SilentlyContinue }
    }
})

$window.ShowDialog() | Out-Null
