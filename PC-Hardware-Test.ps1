<#
.SYNOPSIS
    Windows PC (Dell, HP, Lenovo, ASUS, Acer etc.) ke hardware components ko test karti hai
    aur Desktop par HTML report banati hai.

.USAGE
    Admin PowerShell me:
        powershell -ExecutionPolicy Bypass -File .\PC-Hardware-Test.ps1

    Options:
        -SkipStress        CPU stress test skip karein
        -StressSeconds 30  CPU stress test ka time (default 20)
        -MemoryTestMB 512  RAM test size (default 512 MB)
        -DiskTestMB 256    Disk speed test size (default 256 MB)
        -ScreenTest        Dead pixel test (full screen colors)
#>

param(
    [int]$StressSeconds = 20,
    [int]$MemoryTestMB  = 512,
    [int]$DiskTestMB    = 256,
    [switch]$SkipStress,
    [switch]$ScreenTest
)

$ErrorActionPreference = 'SilentlyContinue'
$stamp    = Get-Date -Format 'yyyyMMdd_HHmmss'
$desktop  = [Environment]::GetFolderPath('Desktop')
$htmlPath = Join-Path $desktop "PC_Hardware_Test_$stamp.html"
$isAdmin  = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
            ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

$script:Results = New-Object System.Collections.Generic.List[object]

function Add-Result {
    param([string]$Component, [string]$Test, [ValidateSet('PASS','WARN','FAIL','INFO')][string]$Status, [string]$Detail)
    $script:Results.Add([pscustomobject]@{ Component=$Component; Test=$Test; Status=$Status; Detail=$Detail })
    $color = switch ($Status) { 'PASS'{'Green'} 'WARN'{'Yellow'} 'FAIL'{'Red'} default{'Cyan'} }
    Write-Host ("[{0}] {1} - {2}: {3}" -f $Status, $Component, $Test, $Detail) -ForegroundColor $color
}

function Step { param([string]$Msg) Write-Host "`n>> $Msg" -ForegroundColor White }

# ---------------------------------------------------------------
# Native test helpers (C#) - fast CPU stress, RAM pattern test, disk speed
# ---------------------------------------------------------------
if (-not ('HwTest' -as [type])) {
Add-Type -TypeDefinition @"
using System;
using System.Diagnostics;
using System.IO;
using System.Threading;

public static class HwTest {
    public static volatile bool Stop;
    public static long Ops;

    static void Burn() {
        long local = 0;
        while (!Stop) {
            double x = 1.0001;
            for (int i = 1; i <= 100000; i++) { x = Math.Sqrt(x * x + i) * 1.0000001; }
            local += 100000;
        }
        Interlocked.Add(ref Ops, local);
    }

    public static long CpuStress(int seconds) {
        Stop = false; Ops = 0;
        int n = Environment.ProcessorCount;
        Thread[] t = new Thread[n];
        for (int i = 0; i < n; i++) { t[i] = new Thread(Burn); t[i].IsBackground = true; t[i].Start(); }
        Thread.Sleep(seconds * 1000);
        Stop = true;
        foreach (Thread th in t) th.Join();
        return Ops;
    }

    public static long MemTest(int mb) {
        long errors = 0;
        byte[] patterns = new byte[] { 0x55, 0xAA, 0x00, 0xFF };
        byte[] buf = new byte[mb * 1024 * 1024];
        foreach (byte p in patterns) {
            for (int i = 0; i < buf.Length; i++) buf[i] = p;
            for (int i = 0; i < buf.Length; i++) if (buf[i] != p) errors++;
        }
        for (int i = 0; i < buf.Length; i++) buf[i] = (byte)(i * 31);
        for (int i = 0; i < buf.Length; i++) if (buf[i] != (byte)(i * 31)) errors++;
        return errors;
    }

    // returns { writeMBps, readMBps, mismatchedBytes }
    public static double[] DiskTest(string dir, int mb) {
        string file = Path.Combine(dir, "hwtest_" + Guid.NewGuid().ToString("N") + ".tmp");
        byte[] chunk = new byte[1024 * 1024];
        new Random(42).NextBytes(chunk);
        double w = 0, r = 0, bad = 0;
        try {
            Stopwatch sw = Stopwatch.StartNew();
            using (FileStream fs = new FileStream(file, FileMode.Create, FileAccess.Write, FileShare.None, 1024 * 1024, FileOptions.WriteThrough)) {
                for (int i = 0; i < mb; i++) fs.Write(chunk, 0, chunk.Length);
                fs.Flush(true);
            }
            sw.Stop();
            w = mb / sw.Elapsed.TotalSeconds;

            byte[] rb = new byte[1024 * 1024];
            sw.Restart();
            using (FileStream fs = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.None, 1024 * 1024, FileOptions.SequentialScan)) {
                int n;
                while ((n = fs.Read(rb, 0, rb.Length)) > 0) {
                    for (int i = 0; i < n; i++) if (rb[i] != chunk[i]) bad++;
                }
            }
            sw.Stop();
            r = mb / sw.Elapsed.TotalSeconds;
        } finally {
            if (File.Exists(file)) File.Delete(file);
        }
        return new double[] { w, r, bad };
    }
}
"@
}

function Get-CpuTemp {
    try {
        $t = Get-CimInstance -Namespace root/wmi -ClassName MSAcpi_ThermalZoneTemperature -ErrorAction Stop
        $vals = $t | ForEach-Object { [math]::Round(($_.CurrentTemperature / 10) - 273.15, 1) }
        return ($vals | Measure-Object -Maximum).Maximum
    } catch { return $null }
}

# ---------------------------------------------------------------
# 0. Brand / machine identification
# ---------------------------------------------------------------
Clear-Host
Write-Host "=== Windows PC Hardware Diagnostic ===" -ForegroundColor Cyan
if (-not $isAdmin) {
    Write-Host "NOTE: Admin ke bina SMART, temperature aur kuch checks nahi chalenge." -ForegroundColor Yellow
}

$cs   = Get-CimInstance Win32_ComputerSystem
$bios = Get-CimInstance Win32_BIOS
$os   = Get-CimInstance Win32_OperatingSystem
$brand = switch -Regex ($cs.Manufacturer) {
    'Dell'              { 'Dell' }
    'HP|Hewlett'        { 'HP' }
    'LENOVO'            { 'Lenovo' }
    'ASUS'              { 'ASUS' }
    'Acer'              { 'Acer' }
    'Micro-Star|MSI'    { 'MSI' }
    default             { $cs.Manufacturer }
}
$serial = $bios.SerialNumber
$isLaptop = $cs.PCSystemType -eq 2 -or (Get-CimInstance Win32_Battery)

Step "Machine identification"
Add-Result 'System' 'Brand / Model' 'INFO' "$brand $($cs.Model)"
$serialLabel = if ($brand -eq 'Dell') { 'Service Tag' } else { 'Serial Number' }
Add-Result 'System' $serialLabel 'INFO' "$serial"
Add-Result 'System' 'OS' 'INFO' "$($os.Caption) (Build $($os.BuildNumber))"
Add-Result 'System' 'BIOS' 'INFO' "$($bios.SMBIOSBIOSVersion) - $($bios.ReleaseDate)"

$warrantyUrl = switch ($brand) {
    'Dell'   { 'https://www.dell.com/support/home' }
    'HP'     { 'https://support.hp.com/checkwarranty' }
    'Lenovo' { 'https://pcsupport.lenovo.com/warrantylookup' }
    default  { $null }
}
if ($warrantyUrl) {
    Add-Result 'System' 'Warranty check' 'INFO' "$warrantyUrl par $serialLabel '$serial' daalein"
}

# Vendor diagnostic tools installed?
$uninst = Get-ItemProperty 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
                           'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
$vendorTool = $uninst | Where-Object {
    $_.DisplayName -match 'SupportAssist|Dell Command|HP PC Hardware Diagnostics|HP Support Assistant|Lenovo Vantage|Lenovo Diagnostics'
} | Select-Object -ExpandProperty DisplayName -Unique
if ($vendorTool) { Add-Result 'System' 'Vendor tools installed' 'INFO' ($vendorTool -join ', ') }

$preboot = switch ($brand) {
    'Dell'   { 'Boot ke time F12 dabayein > Diagnostics (ePSA / SupportAssist pre-boot test)' }
    'HP'     { 'Boot ke time F2 dabayein > System Diagnostics (HP PC Hardware Diagnostics UEFI)' }
    'Lenovo' { 'Boot ke time F10 dabayein > Lenovo Diagnostics (ya Novo button)' }
    default  { $null }
}
if ($preboot) { Add-Result 'System' 'Built-in pre-boot hardware test' 'INFO' $preboot }

# ---------------------------------------------------------------
# 1. CPU
# ---------------------------------------------------------------
Step "CPU test"
$cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
Add-Result 'CPU' 'Detected' 'INFO' "$($cpu.Name) | $($cpu.NumberOfCores) cores / $($cpu.NumberOfLogicalProcessors) threads | Max $($cpu.MaxClockSpeed) MHz"

if ($SkipStress) {
    Add-Result 'CPU' 'Stress test' 'INFO' 'Skipped (-SkipStress)'
} else {
    $tempBefore = Get-CpuTemp
    Write-Host "CPU stress test chal raha hai ($StressSeconds sec)... PC garam ho sakta hai." -ForegroundColor Gray
    $ops = [HwTest]::CpuStress($StressSeconds)
    $tempAfter = Get-CpuTemp
    $mops = [math]::Round($ops / $StressSeconds / 1e6, 1)
    Add-Result 'CPU' 'Stress test' 'PASS' "Poore $StressSeconds sec bina crash ke chala | Score: $mops Mops/sec (compare karne ke liye)"

    if ($tempAfter) {
        $st = if ($tempAfter -ge 95) {'FAIL'} elseif ($tempAfter -ge 85) {'WARN'} else {'PASS'}
        Add-Result 'CPU' 'Temperature under load' $st "Before: $tempBefore C | After: $tempAfter C (95+ = overheating, fan/thermal paste check karein)"
    } else {
        Add-Result 'CPU' 'Temperature' 'INFO' 'Sensor BIOS se expose nahi hua (Admin run karein ya HWiNFO use karein)'
    }
}

# ---------------------------------------------------------------
# 2. RAM
# ---------------------------------------------------------------
Step "RAM test"
$totalGB = [math]::Round($os.TotalVisibleMemorySize / 1MB, 1)
$freeMB  = [math]::Round($os.FreePhysicalMemory / 1KB)
$mods = Get-CimInstance Win32_PhysicalMemory
$modInfo = ($mods | ForEach-Object { "$([math]::Round($_.Capacity/1GB))GB @ $($_.Speed)MHz" }) -join ' + '
Add-Result 'RAM' 'Installed' 'INFO' "$totalGB GB usable | Modules: $modInfo"

$testMB = [math]::Min($MemoryTestMB, [math]::Floor($freeMB * 0.4))
if ($testMB -ge 64) {
    Write-Host "RAM pattern test chal raha hai ($testMB MB)..." -ForegroundColor Gray
    $memErr = [HwTest]::MemTest([int]$testMB)
    if ($memErr -eq 0) {
        Add-Result 'RAM' 'Pattern test' 'PASS' "$testMB MB tested, 0 errors"
    } else {
        Add-Result 'RAM' 'Pattern test' 'FAIL' "$memErr errors mile - RAM faulty ho sakti hai"
    }
} else {
    Add-Result 'RAM' 'Pattern test' 'WARN' 'Free RAM bahut kam hai, test skip hua. Baaki apps band karke dobara chalayein.'
}
Add-Result 'RAM' 'Full test suggestion' 'INFO' 'Poore RAM ke liye Windows Key + R > mdsched.exe (restart par chalta hai)'

# ---------------------------------------------------------------
# 3. Storage
# ---------------------------------------------------------------
Step "Storage test"
$pdisks = Get-PhysicalDisk
foreach ($d in $pdisks) {
    $st = if ($d.HealthStatus -eq 'Healthy') {'PASS'} elseif ($d.HealthStatus -eq 'Warning') {'WARN'} else {'FAIL'}
    Add-Result 'Storage' "Health: $($d.FriendlyName)" $st "$($d.MediaType) | $([math]::Round($d.Size/1GB)) GB | $($d.HealthStatus) / $($d.OperationalStatus)"
}
if ($isAdmin) {
    foreach ($d in $pdisks) {
        $rel = $d | Get-StorageReliabilityCounter
        if ($rel) {
            $parts = @()
            if ($null -ne $rel.Temperature)      { $parts += "Temp: $($rel.Temperature) C" }
            if ($null -ne $rel.Wear)             { $parts += "Wear: $($rel.Wear)%" }
            if ($null -ne $rel.PowerOnHours)     { $parts += "Power-on: $($rel.PowerOnHours) hrs" }
            if ($null -ne $rel.ReadErrorsTotal)  { $parts += "Read errors: $($rel.ReadErrorsTotal)" }
            if ($null -ne $rel.WriteErrorsTotal) { $parts += "Write errors: $($rel.WriteErrorsTotal)" }
            $st = 'PASS'
            if ($rel.Wear -ge 80 -or $rel.Temperature -ge 70) { $st = 'WARN' }
            if ($rel.ReadErrorsTotal -gt 0 -or $rel.WriteErrorsTotal -gt 0) { $st = 'WARN' }
            if ($parts.Count -gt 0) { Add-Result 'Storage' "SMART: $($d.FriendlyName)" $st ($parts -join ' | ') }
        }
    }
    $pf = Get-CimInstance -Namespace root/wmi -ClassName MSStorageDriver_FailurePredictStatus
    if ($pf) {
        $failing = $pf | Where-Object { $_.PredictFailure }
        if ($failing) { Add-Result 'Storage' 'SMART failure prediction' 'FAIL' 'Disk fail hone ki warning! Turant backup lein.' }
        else          { Add-Result 'Storage' 'SMART failure prediction' 'PASS' 'Koi failure prediction nahi' }
    }
}

Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3" | ForEach-Object {
    $pct = [math]::Round(($_.FreeSpace / $_.Size) * 100, 1)
    $st = if ($pct -lt 5) {'FAIL'} elseif ($pct -lt 15) {'WARN'} else {'PASS'}
    Add-Result 'Storage' "Free space $($_.DeviceID)" $st "$([math]::Round($_.FreeSpace/1GB,1)) GB free of $([math]::Round($_.Size/1GB,1)) GB ($pct%)"
}

$dirty = (fsutil dirty query $env:SystemDrive) -join ' '
if ($dirty -match 'NOT Dirty') { Add-Result 'Storage' 'File system (dirty bit)' 'PASS' 'Clean' }
elseif ($dirty -match 'Dirty')  { Add-Result 'Storage' 'File system (dirty bit)' 'WARN' 'Dirty - chkdsk /f chalayein' }

Write-Host "Disk speed test chal raha hai ($DiskTestMB MB)..." -ForegroundColor Gray
$free = (Get-PSDrive -Name $env:SystemDrive.TrimEnd(':')).Free / 1MB
if ($free -gt ($DiskTestMB * 2)) {
    $res = [HwTest]::DiskTest($env:TEMP, $DiskTestMB)
    $mediaType = 'Unknown'
    try {
        $dn = (Get-Partition -DriveLetter $env:SystemDrive[0] | Get-Disk).Number
        $mediaType = (Get-PhysicalDisk | Where-Object { $_.DeviceId -eq "$dn" }).MediaType
    } catch {}
    $minWrite = if ($mediaType -eq 'HDD') { 40 } else { 100 }
    $w = [math]::Round($res[0],1); $r = [math]::Round($res[1],1)
    $st = if ($res[2] -gt 0) {'FAIL'} elseif ($w -lt $minWrite) {'WARN'} else {'PASS'}
    Add-Result 'Storage' 'Read/Write speed + integrity' $st "Write: $w MB/s | Read: $r MB/s | Data mismatches: $($res[2]) | Type: $mediaType"
} else {
    Add-Result 'Storage' 'Read/Write speed' 'WARN' 'Disk par jagah kam hai, test skip hua'
}

# ---------------------------------------------------------------
# 4. Battery (laptops)
# ---------------------------------------------------------------
Step "Battery test"
if ($isLaptop) {
    $bat    = Get-CimInstance Win32_Battery | Select-Object -First 1
    $design = (Get-CimInstance -Namespace root/wmi -ClassName BatteryStaticData | Select-Object -First 1).DesignedCapacity
    $full   = (Get-CimInstance -Namespace root/wmi -ClassName BatteryFullChargedCapacity | Select-Object -First 1).FullChargedCapacity
    $cycles = (Get-CimInstance -Namespace root/wmi -ClassName BatteryCycleCount | Select-Object -First 1).CycleCount
    if ($design -and $full) {
        $health = [math]::Round(($full / $design) * 100, 1)
        $st = if ($health -lt 60) {'FAIL'} elseif ($health -lt 80) {'WARN'} else {'PASS'}
        $cyc = if ($cycles) { " | Cycles: $cycles" } else { '' }
        Add-Result 'Battery' 'Health' $st "Design: $design mWh | Current full: $full mWh | Health: $health %$cyc"
    } else {
        Add-Result 'Battery' 'Health' 'INFO' 'Capacity data available nahi (battery ya driver issue ho sakta hai)'
    }
    if ($bat) { Add-Result 'Battery' 'Charge now' 'INFO' "$($bat.EstimatedChargeRemaining)%" }
    if ($isAdmin) {
        $bpath = Join-Path $desktop "Battery_Report_$stamp.html"
        powercfg /batteryreport /output $bpath | Out-Null
        Add-Result 'Battery' 'Detailed report' 'INFO' "Saved: $bpath"
    }
} else {
    Add-Result 'Battery' 'Detected' 'INFO' 'Desktop PC - battery nahi'
}

# ---------------------------------------------------------------
# 5. GPU / Display
# ---------------------------------------------------------------
Step "GPU and display"
Get-CimInstance Win32_VideoController | ForEach-Object {
    $st = if ($_.Status -eq 'OK') {'PASS'} else {'FAIL'}
    $res = if ($_.CurrentHorizontalResolution) { "$($_.CurrentHorizontalResolution)x$($_.CurrentVerticalResolution) @ $($_.CurrentRefreshRate)Hz" } else { 'No active display' }
    Add-Result 'GPU' $_.Name $st "Driver: $($_.DriverVersion) ($($_.DriverDate.ToString('yyyy-MM-dd'))) | $res"
}
if ($ScreenTest) {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    Write-Host "Screen test: har color par click ya koi key dabayein. Esc se band." -ForegroundColor Gray
    $script:abort = $false
    foreach ($c in 'Red','Green','Blue','White','Black') {
        $f = New-Object Windows.Forms.Form
        $f.FormBorderStyle = 'None'; $f.WindowState = 'Maximized'; $f.TopMost = $true
        $f.BackColor = [Drawing.Color]::$c; $f.KeyPreview = $true
        $f.Add_KeyDown({ param($s,$e) if ($e.KeyCode -eq 'Escape') { $script:abort = $true }; $s.Close() })
        $f.Add_Click({ param($s,$e) $s.Close() })
        [void]$f.ShowDialog()
        if ($script:abort) { break }
    }
    $ans = Read-Host "Screen par dead pixel, line ya colour patch dikha? (y/n)"
    if ($ans -match '^[yY]') { Add-Result 'Display' 'Dead pixel test' 'FAIL' 'User ne display defect report kiya' }
    else                      { Add-Result 'Display' 'Dead pixel test' 'PASS' 'Koi defect nahi dikha' }
} else {
    Add-Result 'Display' 'Dead pixel test' 'INFO' '-ScreenTest switch ke saath chalayein'
}

# ---------------------------------------------------------------
# 6. Peripherals: audio, camera, keyboard, touchpad, USB, wireless
# ---------------------------------------------------------------
Step "Peripherals"
$snd = Get-CimInstance Win32_SoundDevice
if ($snd) { foreach ($s in $snd) { Add-Result 'Audio' $s.Name $(if ($s.Status -eq 'OK') {'PASS'} else {'FAIL'}) "Status: $($s.Status)" } }
else      { Add-Result 'Audio' 'Sound device' 'FAIL' 'Koi audio device nahi mila' }

$cam = Get-PnpDevice -Class Camera, Image -PresentOnly
if ($cam) { foreach ($c in $cam) { Add-Result 'Camera' $c.FriendlyName $(if ($c.Status -eq 'OK') {'PASS'} else {'WARN'}) "Status: $($c.Status)" } }
else      { Add-Result 'Camera' 'Webcam' 'INFO' 'Koi webcam detect nahi hua' }

$kb = Get-CimInstance Win32_Keyboard
Add-Result 'Input' 'Keyboard' $(if ($kb) {'PASS'} else {'FAIL'}) $(if ($kb) { "$(@($kb).Count) detected" } else { 'Koi keyboard nahi mila' })
$ptr = Get-CimInstance Win32_PointingDevice
Add-Result 'Input' 'Mouse / Touchpad' $(if ($ptr) {'PASS'} else {'WARN'}) $(if ($ptr) { ($ptr.Name | Select-Object -Unique) -join ', ' } else { 'Koi pointing device nahi mila' })

$usb = Get-CimInstance Win32_USBController
if ($usb) {
    $badUsb = $usb | Where-Object { $_.Status -ne 'OK' }
    if ($badUsb) { Add-Result 'USB' 'Controllers' 'FAIL' "$(@($badUsb).Count) controller me problem" }
    else         { Add-Result 'USB' 'Controllers' 'PASS' "$(@($usb).Count) controllers OK" }
}

$wifi = Get-NetAdapter -Physical | Where-Object { $_.InterfaceDescription -match 'Wi-?Fi|Wireless|802.11' }
if ($wifi) { foreach ($w in $wifi) { Add-Result 'Wireless' "Wi-Fi: $($w.InterfaceDescription)" $(if ($w.Status -in 'Up','Disconnected') {'PASS'} else {'WARN'}) "Status: $($w.Status) | $($w.LinkSpeed)" } }
else       { Add-Result 'Wireless' 'Wi-Fi adapter' 'WARN' 'Wi-Fi adapter nahi mila' }

$bt = Get-PnpDevice -Class Bluetooth -PresentOnly | Where-Object { $_.FriendlyName -match 'Bluetooth' -and $_.FriendlyName -notmatch 'Enumerator|RFCOMM|Device$' } | Select-Object -First 1
if ($bt) { Add-Result 'Wireless' 'Bluetooth' $(if ($bt.Status -eq 'OK') {'PASS'} else {'WARN'}) "$($bt.FriendlyName) - $($bt.Status)" }
else     { Add-Result 'Wireless' 'Bluetooth' 'INFO' 'Bluetooth adapter detect nahi hua' }

# ---------------------------------------------------------------
# 7. Network
# ---------------------------------------------------------------
Step "Network test"
$ping = New-Object System.Net.NetworkInformation.Ping
$times = @(); $lost = 0
1..5 | ForEach-Object {
    try { $r = $ping.Send('8.8.8.8', 2000); if ($r.Status -eq 'Success') { $times += $r.RoundtripTime } else { $lost++ } } catch { $lost++ }
}
if ($times.Count -gt 0) {
    $avg = [math]::Round(($times | Measure-Object -Average).Average)
    $st = if ($lost -gt 1 -or $avg -gt 150) {'WARN'} else {'PASS'}
    Add-Result 'Network' 'Internet latency' $st "Avg: $avg ms | Lost: $lost/5"
} else {
    Add-Result 'Network' 'Internet latency' 'FAIL' 'Internet reachable nahi (8.8.8.8)'
}
try { [void](Resolve-DnsName 'google.com' -ErrorAction Stop); Add-Result 'Network' 'DNS' 'PASS' 'google.com resolve hua' }
catch { Add-Result 'Network' 'DNS' 'FAIL' 'DNS resolve nahi ho raha' }

# ---------------------------------------------------------------
# 8. Drivers / devices with errors
# ---------------------------------------------------------------
Step "Driver and device errors"
$bad = Get-CimInstance Win32_PnPEntity | Where-Object { $_.ConfigManagerErrorCode -ne 0 }
if ($bad) { foreach ($b in $bad) { Add-Result 'Drivers' $b.Name 'WARN' "Error code: $($b.ConfigManagerErrorCode)" } }
else      { Add-Result 'Drivers' 'Device Manager errors' 'PASS' 'Koi device error nahi' }

# ---------------------------------------------------------------
# 9. Hardware errors in event logs (last 30 days)
# ---------------------------------------------------------------
Step "Hardware events (last 30 days)"
$since = (Get-Date).AddDays(-30)
$whea = @(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-WHEA-Logger'; StartTime=$since})
Add-Result 'Events' 'WHEA hardware errors' $(if ($whea.Count -eq 0) {'PASS'} else {'WARN'}) "$($whea.Count) event(s) (CPU/RAM/PCIe hardware error reports)"
$diskEv = @(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='disk'; Id=7,11,51,153; StartTime=$since})
Add-Result 'Events' 'Disk errors' $(if ($diskEv.Count -eq 0) {'PASS'} else {'WARN'}) "$($diskEv.Count) bad block / IO error event(s)"
$kp = @(Get-WinEvent -FilterHashtable @{LogName='System'; Id=41; StartTime=$since})
$bsod = @(Get-WinEvent -FilterHashtable @{LogName='System'; Id=1001; ProviderName='Microsoft-Windows-WER-SystemErrorReporting'; StartTime=$since})
$st = if ($bsod.Count -gt 0) {'FAIL'} elseif ($kp.Count -gt 0) {'WARN'} else {'PASS'}
Add-Result 'Events' 'Crashes / unexpected shutdowns' $st "Unexpected shutdown: $($kp.Count) | BSOD: $($bsod.Count)"

# ---------------------------------------------------------------
# 10. Firmware / security hardware
# ---------------------------------------------------------------
Step "Firmware and security"
if ($isAdmin) {
    $tpm = Get-Tpm
    if ($tpm) { Add-Result 'Firmware' 'TPM' $(if ($tpm.TpmPresent -and $tpm.TpmReady) {'PASS'} else {'WARN'}) "Present: $($tpm.TpmPresent) | Ready: $($tpm.TpmReady)" }
}
try { $sb = Confirm-SecureBootUEFI; Add-Result 'Firmware' 'Secure Boot' $(if ($sb) {'PASS'} else {'WARN'}) "Enabled: $sb" }
catch { Add-Result 'Firmware' 'Secure Boot' 'INFO' 'Legacy BIOS mode ya check possible nahi' }
Add-Result 'Firmware' 'BIOS update' 'INFO' "Current: $($bios.SMBIOSBIOSVersion). $brand ki support site par model/serial se latest BIOS check karein."

# ---------------------------------------------------------------
# Build HTML report
# ---------------------------------------------------------------
$enc = { param($s) [System.Net.WebUtility]::HtmlEncode([string]$s) }
$cnt = @{ PASS=0; WARN=0; FAIL=0; INFO=0 }
$script:Results | ForEach-Object { $cnt[$_.Status]++ }

$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine('<!DOCTYPE html><html><head><meta charset="utf-8"><title>PC Hardware Test</title><style>')
[void]$sb.AppendLine('body{font-family:Segoe UI,Arial,sans-serif;margin:24px;background:#f4f6f8;color:#1f2933}')
[void]$sb.AppendLine('h1{margin:0 0 4px}.sub{color:#52606d;margin-bottom:16px}')
[void]$sb.AppendLine('.cards{display:flex;gap:12px;margin:16px 0}.card{padding:14px 22px;border-radius:8px;color:#fff;font-size:15px}')
[void]$sb.AppendLine('.card b{font-size:26px;display:block}.cPASS{background:#2e9e5b}.cWARN{background:#d99a00}.cFAIL{background:#d64545}.cINFO{background:#3b82c4}')
[void]$sb.AppendLine('table{border-collapse:collapse;width:100%;background:#fff;box-shadow:0 1px 3px rgba(0,0,0,.1)}')
[void]$sb.AppendLine('th,td{padding:8px 12px;text-align:left;border-bottom:1px solid #e4e7eb;font-size:14px;vertical-align:top}th{background:#243b53;color:#fff}')
[void]$sb.AppendLine('.b{padding:2px 10px;border-radius:12px;color:#fff;font-weight:600;font-size:12px}')
[void]$sb.AppendLine('.PASS{background:#2e9e5b}.WARN{background:#d99a00}.FAIL{background:#d64545}.INFO{background:#3b82c4}')
[void]$sb.AppendLine('</style></head><body>')
[void]$sb.AppendLine("<h1>PC Hardware Diagnostic Report</h1>")
[void]$sb.AppendLine("<div class='sub'>$(& $enc "$brand $($cs.Model)") &nbsp;|&nbsp; $(& $enc "$serialLabel`: $serial") &nbsp;|&nbsp; $(Get-Date -Format 'dd MMM yyyy HH:mm')</div>")
[void]$sb.AppendLine("<div class='cards'><div class='card cPASS'><b>$($cnt.PASS)</b>Passed</div><div class='card cWARN'><b>$($cnt.WARN)</b>Warnings</div><div class='card cFAIL'><b>$($cnt.FAIL)</b>Failed</div><div class='card cINFO'><b>$($cnt.INFO)</b>Info</div></div>")
[void]$sb.AppendLine('<table><tr><th>Component</th><th>Test</th><th>Status</th><th>Details</th></tr>')
foreach ($r in $script:Results) {
    [void]$sb.AppendLine("<tr><td>$(& $enc $r.Component)</td><td>$(& $enc $r.Test)</td><td><span class='b $($r.Status)'>$($r.Status)</span></td><td>$(& $enc $r.Detail)</td></tr>")
}
[void]$sb.AppendLine('</table></body></html>')
[System.IO.File]::WriteAllText($htmlPath, $sb.ToString(), [System.Text.Encoding]::UTF8)

Write-Host "`n==================== SUMMARY ====================" -ForegroundColor Cyan
Write-Host ("PASS: {0}   WARN: {1}   FAIL: {2}   INFO: {3}" -f $cnt.PASS, $cnt.WARN, $cnt.FAIL, $cnt.INFO)
Write-Host "Report: $htmlPath" -ForegroundColor Green
Start-Process $htmlPath
