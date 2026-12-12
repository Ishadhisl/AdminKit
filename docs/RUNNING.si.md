# AdminKit ක්‍රියාත්මක කරන විදිය (සිංහල)

මෙය Hyper-V lab VM එකක ඇති domain controller (DC) එකට, ඔබේ Windows PC එකෙන් (*host*) AdminKit ධාවනය කරන ආකාරයයි. English version: [RUNNING.md](RUNNING.md).

## එක් වරක් පමණක් කරන දේවල්
1. **Host එකේ AD tools** (PowerShell, Run as Administrator):
   ```powershell
   Add-WindowsCapability -Online -Name Rsat.ActiveDirectory.DS-LDS.Tools~~~~0.0.1.0
   ```
2. **Network:** Host එකට DC එකේ TCP 9389, 445, 5985, 88, 389 ports වලට යන්න පුළුවන් විය යුතුයි. DC එකේ **සම්පූර්ණ නම** (උදා. `dc1.lab.local`) host එකට resolve වෙන්න ඕනේ.
3. **Config:** `config\*.example.json` තුන `settings.json`, `departments.json`, `health.json` ලෙස copy කර edit කරන්න. `settings.json` හි `adServer` එකට DC එකේ **සම්පූර්ණ නම** දාන්න.
4. **Shares:** `homeRoot` සහ (Leave පාවිච්චි කරනවා නම්) `archiveRoot` share දෙක file server එකේ තිබිය යුතුයි.

## සෑම වතාවකම
1. **VM (DC) එක on කරන්න.** Boot වෙලා ඉවර වෙනකම් ඉන්න. ඊට පස්සේ:
   ```powershell
   Test-NetConnection dc1.lab.local -Port 9389 | Select TcpTestSucceeded
   ```
   `True` එන්න ඕනේ.
2. **Web UI එක start කරන්න.** මේ window එක වහන්න එපා:
   ```powershell
   cd D:\AdminKit
   .\web\Start-AkWebServer.ps1
   ```
3. Browser එකේ **http://localhost:8080** open කර Domain Admins account එකකින් Sign in වෙන්න (උදා. `LAB\Administrator`).
4. නවත්තන්න: server window එකේ **Ctrl+C**.

## People Engine
1. CSV එක load කරන්න (`samples\joiners.sample.csv` බලන්න).
2. **Dry-run plan** ඔබන්න. මොකවත් වෙනස් වෙන්නේ නෑ.
3. රතු rows තිබුණොත් හදලා ආයෙත් Dry-run කරන්න.
4. **Execute changes** ඔබන්න.

මතක තියාගන්න:
- `EffectiveDate` `yyyy-MM-dd` විදියට. **අනාගත දිනයක්** තියෙන row එක apply වෙන්නේ නෑ (scheduled). ඒ දිනේ හෝ පසුව එම CSV එකම ආයෙත් run කරන්න.
- `Manager` AD එකේ ඉන්න user කෙනෙකුගේ username එක විය යුතුයි. නැත්නම් account එක හැදෙනවා, ඒත් Manager set වෙන්නේ නෑ.
- **Move** පරණ department එකේ groups අයින් කරයි. **Leave** home folder එක archive කරයි, account එක delete කරන්නේ නෑ.
- `protectedAccounts` වල ඇති accounts කිසිදා වෙනස් වෙන්නේ නෑ.

## Health Engine
**Server Health Engine** tab එකේ **Run checks** ඔබන්න. Green / Yellow / Red පෙන්නයි. කිසිවක් වෙනස් වෙන්නේ නෑ.

## ප්‍රතිඵල බලන්න
- **ADUC** (`dsa.msc`): users department OU එකේ, leavers Disabled OU එකේ.
- **Logs:** `logs\people-<run id>\summary.html` browser එකේ open කරන්න.
- **Temporary passwords:** `welcome\welcome-<username>.txt`. මේ folder එක රහසිගතව තියාගන්න.

## ප්‍රශ්න ආවොත්
| පෙනෙන දේ | කරන්න ඕනේ |
|---|---|
| `Cannot connect to AD server ... no changes were made` | DC එක off හෝ reach වෙන්නේ නෑ. `Test-NetConnection` ආයෙත් බලන්න. |
| Execute ගොඩක් හෙමින් | `adServer` සම්පූර්ණ DNS නමින් දාන්න, කෙටි නමින් නෙවෙයි. |
| `Archive location ... was not found` | `archiveRoot` share එක හදන්න. |
| `Sign-in failed` | Password වැරදි, හෝ account එක Domain Admins නෙවෙයි. 5 වරක් වැරදුනොත් විනාඩි 5ක් lock වෙයි. |
| Health: `unreachable` | DC එකට TCP 5985 ඇත්ද, නම සම්පූර්ණ නමද බලන්න. |
| Port 8080 පාවිච්චියේ | තවත් copy එකක් තාම run වෙනවා. Port owner පෙන්නන්නේ `System` කියලා නිසා ඒක command line එකෙන් හොයාගෙන නවත්තන්න: `Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -like '*Start-AkWebServer.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }`. නැත්නම් `-Port 8081` දාන්න. |

## ආරක්ෂාව
Web UI එක **plain HTTP**. `localhost` හෝ private lab network එකේ විතරක් පාවිච්චි කරන්න. මෙය lab project එකක්: හැම විටම Dry-run මුලින්, සහ ඇත්ත domain එකකට යොදන්න කලින් lab එකේ test කරන්න.
