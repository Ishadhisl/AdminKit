# AdminKit

**AdminKit** is a PowerShell automation framework with a built-in Web UI (Frontend + Backend) for Windows Server & Active Directory administrators. It combines two engines under one shared config, safety rules, logging, and reporting system:

1. **People Engine (JML Kit):** Automates Joiner, Mover, Leaver, and stale account Cleanup workflows from CSV input. Dry-run by default (`-Execute` required to apply changes).
2. **Server Health Engine:** Strictly read-only daily checks (Disk + trend, Services, AD Replication, DNS/Time, Backup, Event Logs, and Identity Hygiene) producing a Green/Yellow/Red `daily-report.html`.
3. **Web UI (`web/`):** Native PowerShell `HttpListener` backend + HTML/CSS/JS dashboard to run Dry-Runs, Execute People changes, and view Health Checks from a browser.

## Quick Start

1. Copy the example configs in `config/`:
   - `settings.example.json` -> `settings.json`
   - `departments.example.json` -> `departments.json`
   - `health.example.json` -> `health.json`
2. Import the module:
   ```powershell
   Import-Module .\src\AdminKit.psd1 -Force
   ```
3. Run People Engine (Dry-Run):
   ```powershell
   Invoke-AkPeopleRun -CsvPath .\samples\joiners.sample.csv
   ```
4. Run Health Engine:
   ```powershell
   Invoke-AkHealthRun
   ```
5. Start the Web UI:
   ```powershell
   .\web\Start-AkWebServer.ps1 -Port 8080
   ```
   Then open `http://localhost:8080/` in your browser.

## What the People Engine does

Every run starts as a **dry-run** (a preview). Nothing changes until you press *Execute changes* in the Web UI, or pass `-Execute`. Execute stays locked until the dry-run of the same CSV has no failed rows.

| Action | What happens |
|---|---|
| **Join** | Creates the AD account in the department's OU, sets Title, Department and **Manager**, adds the department's groups, creates the home folder with restricted permissions, writes a welcome sheet with a temporary password to `welcome\`. |
| **Move** | Moves the account to the new department's OU, updates Department, Title and Manager, adds the new department's groups and **removes the old department's groups**. Only groups that `departments.json` hands out are removed: other groups, and `protectedGroups`, stay. An undo file is saved first. |
| **Leave** | Resets the password, disables the account, removes its groups, moves it to `disabledOu`, then **archives the home folder** to `archiveRoot` (copy, verify, then remove the original). Accounts are never deleted. |

Rules that apply to every action:

- **EffectiveDate** (`yyyy-MM-dd`): a row dated in the future is not applied yet. Execute logs it as *scheduled* and changes nothing; run the same CSV again on or after that date. Set `"honorEffectiveDate": false` in `settings.json` to apply every row at once.
- A manager who is not in AD is reported (`SetManager: Skipped`); the account is still created.
- Accounts in `protectedAccounts` are never touched. A disabled account, or one in the Disabled OU, cannot be Moved.
- Every step is written to `logs\people-<run id>\actions.csv` (and `summary.html`).

## Web UI sign-in

The Web UI needs a sign-in. The account must be a member of **Domain Admins** (or the group given with `-AllowedGroup`; on a computer that is not on a domain: local Administrators). Sessions end after 30 minutes idle; 5 wrong passwords lock that address for 5 minutes. Sign-ins are logged to `logs\web-signins.csv`.

By default the server only answers on `http://localhost:8080/`. `-AllowRemote` listens on the network too (run as Administrator, open the port in the firewall). The traffic is **plain HTTP**, so use `-AllowRemote` only on a private lab network.

## Running AdminKit on another PC than the domain controller

1. Install the AD tools once: `Add-WindowsCapability -Online -Name Rsat.ActiveDirectory.DS-LDS.Tools~~~~0.0.1.0` (as Administrator).
2. In `settings.json` set `"adServer"` to the **full** name of a domain controller (for example `dc1.lab.local`) and point `homeRoot` / `archiveRoot` at its shares.
3. Make that name resolve on this PC (DNS, a `hosts` entry, or an NRPT rule for the domain). Use the full name: a short name makes every AD call wait for a Kerberos-to-NTLM fallback.
4. Allow TCP 9389 (AD Web Services), 445 (shares), 5985 (WinRM, for the Health checks) and 88/389 from this PC to the DC.
5. Start the Web UI and sign in with a domain account. Changes run as that account, which is kept in memory only, for the life of the session.

Step-by-step instructions for running it day to day, with troubleshooting: [docs/RUNNING.md](docs/RUNNING.md) (Sinhala: [docs/RUNNING.si.md](docs/RUNNING.si.md)).

## Tests

```powershell
Invoke-Pester .\tests
```

The tests use stubbed AD cmdlets and temporary folders, so they never touch a real domain or the repo's `config\` and `logs\`.
