# APEX Optimizer

A Windows 10/11 development preview for inspecting hardware and startup preferences, previewing supported changes, and restoring settings from recovery records. Three per-user startup preferences have manual apply and restore support. The remaining legacy tweaks are disabled.

## Run from source

Open **Run-APEX-OPTIMIZER.bat** on 64-bit Windows with Windows PowerShell 5.1. For a load check, run:

    .\Run-APEX-OPTIMIZER.bat --validate-only

The preview is unsigned. See the installation and recovery instructions in [the packaging guide](Packaging/INSTALLATION.md). Production qualification and measured performance results are pending.

## Verify

    powershell.exe -NoProfile -File .\Tests\Test-Foundation.ps1
    powershell.exe -NoProfile -File .\Tests\Test-Planning.ps1

Keep local logs, machine inventories, and test evidence private. Reports are written under the ignored TestResults directory.
