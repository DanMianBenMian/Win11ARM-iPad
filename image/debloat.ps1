# Win11ARM slim recipe — runs once at first logon inside the guest.
# Goal: keep Windows 11 Pro bootable and touch-friendly, drop the weight.

$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference = 'SilentlyContinue'
$log = "$env:SystemDrive\slim.log"
function Note($m) { Add-Content -Path $log -Value "$(Get-Date -Format o) $m" }

Note "=== slim start ==="

# 1. VirtIO drivers (network / GPU / disk) from the staging ISO.
$virtio = Join-Path $PSScriptRoot 'virtio'
if (Test-Path $virtio) {
    foreach ($sub in 'NetKVM', 'viogpudo', 'viofs', 'vioser', 'viostor', 'qgafx', 'pvpanic') {
        $inf = Join-Path $virtio "$sub\w11\ARM64"
        if (Test-Path $inf) {
            Note "installing driver $sub"
            pnputil.exe /add-driver "$inf\*.inf" /subdirs /install | Out-Null
        }
    }
}

# 2. Remove provisioned + installed store apps, keeping only a useful minimum.
$keep = @(
    'Microsoft.WindowsCalculator',
    'Microsoft.WindowsNotepad',
    'Microsoft.Windows.Photos',
    'Microsoft.WindowsStore',
    'Microsoft.WindowsAppRuntime',
    'Microsoft.NET.Native.Runtime',
    'Microsoft.NET.Native.Framework',
    'Microsoft.VCLibs',
    'Microsoft.UI.Xaml',
    'Microsoft.Windows.SDK.NET',
    'Microsoft.Services.Store.Engagement'
)
Get-AppxPackage -AllUsers | Where-Object {
    $n = $_.Name
    -not ($keep | Where-Object { $n -like $_ } | Select-Object -First 1)
} | Remove-AppxPackage -AllUsers

# 3. Defender / SmartScreen / telemetry / Copilot / widgets / Xbox.
$tweaks = @(
    'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection|AllowTelemetry|0',
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer|NoDriveTypeAutoRun|255',
    'HKLM:\SOFTWARE\Policies\Microsoft\MicrosoftEdge\Main|AllowServiceForAllUsers|0',
    'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search|AllowCloudSearch|0',
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced|ShowCopilotButton|0',
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced|TaskbarDa|0',
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced|TaskbarMn|0',
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced|TaskbarAl|0'
)
foreach ($t in $tweaks) {
    $p = $t -split '\|'
    if ($p.Count -eq 3) {
        New-Item -Path $p[0] -Force | Out-Null
        New-ItemProperty -Path $p[0] -Name $p[1] -Value $p[2] -PropertyType DWord -Force | Out-Null
    }
}
Set-MpPreference -DisableRealtimeMonitoring $true -DisableBehaviorMonitoring $true `
                 -DisableIOAVProtection $true -DisableScriptScanning $true `
                 -DisableIntrusionPreventionSystem $true -MAPSReporting 0 `
                 -SubmitSamplesConsent 2 -EnableRemoteProtection $false

# 4. Services that cost CPU/RAM and are useless in a VM.
$services = @(
    'DiagTrack','dmwappushservice','WSearch','SysMain','Spooler',' Fax',
    'RemoteRegistry','RetailDemo','MapsBroker','PcaSvc','WpnService',
    'WpnUserService','CDPSvc','CDPUserSvc','wisvc','TokenizerCollection',
    'SharedRealitySvc','SpectrumService','BcastDVRUserService'
)
foreach ($s in $services) {
    $svc = Get-Service -Name $s.Trim() -ErrorAction SilentlyContinue
    if ($svc) {
        Stop-Service -Name $svc.Name -Force -ErrorAction SilentlyContinue
        Set-Service -Name $svc.Name -StartupType Disabled -ErrorAction SilentlyContinue
    }
}

# 5. Enable RDP so the host can reach the guest over the forwarded port.
Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' -Name fDenyTSConnections -Value 0
Enable-NetFirewallRule -DisplayGroup 'Remote Desktop' -ErrorAction SilentlyContinue

# 6. CompactOS + trim to shrink the qcow2 footprint.
compact.exe /compactos:always | Out-Null
Optimize-Volume -DriveLetter C -ReTrim -Verbose -ErrorAction SilentlyContinue

# 7. Cleanup.
Remove-Item "$env:SystemDrive\Windows\SoftwareDistribution\Download\*" -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item "$env:SystemDrive\Windows.old" -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item "$env:TEMP\*" -Recurse -Force -ErrorAction SilentlyContinue
cleanmgr.exe /sageset:1 /d C | Out-Null
cleanmgr.exe /sagerun:1 /d C | Out-Null

Note "=== slim done ==="
# Signal completion to the host via a marker file on the staging share if present.
$marker = Join-Path $PSScriptRoot 'slim-done.txt'
"done $(Get-Date -Format o)" | Set-Content -Path $marker -ErrorAction SilentlyContinue
