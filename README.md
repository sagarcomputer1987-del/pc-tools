# PC Hardware Test

Windows PC ka hardware diagnostic tool by **Sagar Computers**.
Dell, HP, Lenovo, ASUS, Acer, MSI jaise kisi bhi Windows PC ya laptop par chalta hai. Ek PowerShell command se poora hardware test hota hai aur HTML report ban jaati hai.

## Quick Start

1. **Start menu** me `PowerShell` search karein.
2. Us par right-click karke **Run as Administrator** chunein.
3. Yeh command chalayein:

```powershell
irm https://raw.githubusercontent.com/sagarcomputer1987-del/pc-tools/main/PC-Hardware-Test.ps1 | iex
```

Test poora hone par Desktop par `PC_Hardware_Test_<date>.html` report khul jayegi.

> PC ka internet se connected hona zaroori hai (sirf script download karne ke liye).

## Options ke saath chalana

Options dene ke liye yeh form use karein:

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/sagarcomputer1987-del/pc-tools/main/PC-Hardware-Test.ps1))) -ScreenTest -StressSeconds 30
```

| Option | Kaam |
|---|---|
| `-ScreenTest` | Full-screen colors se dead pixel test |
| `-SkipStress` | CPU stress test skip karta hai |
| `-StressSeconds 30` | CPU stress test ka time (default 20 sec) |
| `-MemoryTestMB 512` | RAM test ka size (default 512 MB) |
| `-DiskTestMB 256` | Disk speed test ka size (default 256 MB) |

## Kya check hota hai

| Component | Test |
|---|---|
| **System** | Brand, model, Service Tag / Serial, BIOS, warranty link, vendor tools |
| **CPU** | Stress test, load ke baad temperature |
| **RAM** | Pattern test (data likhkar verify), module details |
| **Storage** | Disk health, SMART, SSD wear, free space, file system, read/write speed |
| **Battery** | Health %, charge cycles, detailed battery report (laptop) |
| **GPU / Display** | Driver status, resolution, dead pixel test |
| **Peripherals** | Audio, webcam, keyboard, touchpad, USB, Wi-Fi, Bluetooth |
| **Network** | Internet latency, DNS |
| **Drivers** | Device Manager errors |
| **Events** | Pichle 30 din ke hardware errors, disk errors, BSOD, unexpected shutdowns |
| **Firmware** | TPM, Secure Boot |

Har test ka result **PASS**, **WARN**, **FAIL** ya **INFO** me dikhta hai.

## Report

- Report Desktop par HTML file ke roop me save hoti hai aur apne aap khul jaati hai.
- Upar summary cards (Passed, Warnings, Failed) aur neeche poori table hoti hai.
- Laptop par Admin mode me battery ki alag detailed report bhi banti hai.

## Safety

- Script sirf **padhti** hai aur report banati hai. Koi setting, driver ya file change nahi karti.
- Disk speed test ke dauran Temp folder me ek temporary file banti hai, jo test ke baad delete ho jaati hai.
- CPU stress test ke dauran PC garam hoga aur fan tez chalega. Laptop ko hard surface par rakhein aur charger laga rehne dein.
- Script ka poora code isi repo me khula hai. Chalane se pehle aap use padh sakte hain.

## Zaroori Baatein

- **Admin mode** me chalayein. Bina Admin ke SMART, temperature aur kuch checks nahi chalenge.
- Windows 10 aur Windows 11 par chalne ke liye banayi gayi hai (Windows PowerShell 5.1 ya naya).
- Agar "connection error" aaye, toh pehle yeh line chalayein aur phir upar wali command dobara:

```powershell
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
```

- Temperature sensor har BIOS se nahi milta. Aise me report me "INFO" dikhega.
- Poore RAM ka test Windows ka `mdsched.exe` karta hai. Yeh script RAM ka sirf kuch hissa test karti hai.
- Agar koi component FAIL dikhaye, toh brand ka built-in pre-boot diagnostic bhi chalayein:
  - **Dell:** boot ke time `F12` > Diagnostics
  - **HP:** boot ke time `F2` > System Diagnostics
  - **Lenovo:** boot ke time `F10` > Lenovo Diagnostics

## Disclaimer

Yeh tool sirf jaankari aur jaanch ke liye hai. Report ke results ek andaza dete hain, kisi bhi hardware ka final faisla nahi. Koi bada fault dikhe toh kisi qualified technician se check karwayein. Zaroori data ka backup hamesha rakhein.

## Contact

**Sagar Computers**
Mandsaur, Madhya Pradesh
Phone: _apna number yahan likhein_
