# Running AdminKit

This guide covers running AdminKit from a Windows PC (the *host*) against an Active Directory domain controller, for example a lab VM in Hyper-V. (A Sinhala version is in [RUNNING.si.md](RUNNING.si.md).)

## One-time setup

1. **AD tools on the host** (PowerShell as Administrator):
   ```powershell
   Add-WindowsCapability -Online -Name Rsat.ActiveDirectory.DS-LDS.Tools~~~~0.0.1.0
   ```
2. **Network:** the host must reach the domain controller (DC) on TCP 9389 (AD Web Services), 445 (shares), 5985 (WinRM, Health checks), 88 and 389. Make the DC's **full** name resolve on the host (DNS, a `hosts` entry, or an NRPT rule for the domain).
3. **Config:** copy `config\*.example.json` to `config\settings.json`, `departments.json` and `health.json`, then edit them:
   - `settings.json`: `domain`, `adServer` (the DC's **full** name, e.g. `dc1.lab.local`), `homeRoot`, `archiveRoot`, `disabledOu`.
   - `departments.json`: each department's OU and groups. The OUs and groups must exist in AD.
   - `health.json`: the servers to check.
4. **Shares on the file server:** `homeRoot` (home folders) and, if you use Leave, `archiveRoot` (e.g. `\\dc1.lab.local\Archive$`).

## Every time

1. **Start the DC** and wait until it has booted. Check the host can reach it:
   ```powershell
   Test-NetConnection dc1.lab.local -Port 9389 | Select TcpTestSucceeded
   ```
2. **Start the Web UI** and leave that window open:
   ```powershell
   cd D:\AdminKit
   .\web\Start-AkWebServer.ps1
   ```
   It should print `AdminKit Web UI running at http://localhost:8080/` and the AD server name.
3. Open **http://localhost:8080** and sign in with a Domain Admins account, for example `LAB\Administrator`.
4. Stop the server with **Ctrl+C** in its window.

## People Engine

1. Load or paste a CSV (see `samples\joiners.sample.csv`). Columns: `Action, FirstName, LastName, Username, Department, JobTitle, Manager, EffectiveDate`.
2. Press **Dry-run plan**. Nothing is changed; every row shows what *would* happen.
3. Fix any red rows (the number is the CSV line, header = row 1) and dry-run again.
4. Press **Execute changes**.

Things to know:

- `EffectiveDate` is `yyyy-MM-dd`. A row dated **in the future** is not applied: it is logged as *scheduled*. Run the same CSV again on or after that date. (`"honorEffectiveDate": false` in `settings.json` applies everything at once.)
- `Manager` should be the username of an existing AD user. If it is not found the account is still created and the step is logged as skipped.
- **Move** removes the old department's groups; **Leave** archives the home folder and never deletes the account.
- Accounts listed in `protectedAccounts` are never changed.

## Health Engine

Open the **Server Health Engine** tab and press **Run checks**. Each check is Green, Yellow or Red. Nothing is changed.

## Checking the result

- **ADUC** (`dsa.msc` on the DC): users appear under the department OU; leavers under the Disabled OU.
- **Logs:** `logs\people-<run id>\actions.csv` and `summary.html` (open it in a browser).
- **Temporary passwords** for new users: `welcome\welcome-<username>.txt`. Keep this folder private.

## Without the Web UI

```powershell
cd D:\AdminKit
Import-Module .\src\AdminKit.psd1 -Force
$cred = New-Object PSCredential('LAB\Administrator', (Read-Host 'Password' -AsSecureString))
Invoke-AkPeopleRun -CsvPath .\samples\joiners.sample.csv -Credential $cred            # dry-run
Invoke-AkPeopleRun -CsvPath .\samples\joiners.sample.csv -Credential $cred -Execute   # apply
Invoke-AkHealthRun -Credential $cred
```

## Troubleshooting

| What you see | What to do |
|---|---|
| `Cannot connect to AD server ... no changes were made` | The DC is off or unreachable. Re-run the `Test-NetConnection` check above. |
| Execute is very slow | Make sure `adServer` is the **full** DNS name, not a short name. |
| `Archive location ... was not found` | Create the `archiveRoot` share, or fix the path in `settings.json`. |
| `Sign-in failed` | Wrong password, or the account is not in Domain Admins. Five wrong attempts lock that address for 5 minutes. |
| Health: `unreachable` | Check TCP 5985 to the DC and that `adServer` / the health target is the full name. |
| Port 8080 already in use | Another copy is still running. Stop it (Windows shows the port owner as `System`, so find it by its command line): `Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -like '*Start-AkWebServer.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }`. Or start with `-Port 8081`. |

## Safety

The Web UI is **plain HTTP**: use it on `localhost` or a private lab network only. AdminKit is a lab project: dry-run first, and test on a lab domain before pointing it at anything real.
