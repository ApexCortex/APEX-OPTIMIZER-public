# Development installation qualification - not executed

Use only explicitly authorized, named disposable Windows 10/11 x64 VMs. Compilation and portable checks do not authorize installation on the developer machine. Record source commit, installer/ZIP SHA256, VM snapshot, OS build, user SIDs, execution policy and each observed result. Preserve all startup and broker gates.

1. Verify the unsigned installer hash and expected SignTool rejection. Install into the default Program Files directory using an authorized administrator, including elevation through a different administrator from a standard account. Confirm no settings, tasks, credentials or downloads are created and no GUI is launched automatically.
2. Check code effective read/write/replace permissions with two distinct standard accounts. Both may read/launch; neither may overwrite installed code. The GUI must run as the launching account, not the setup administrator. Check Start Menu, desktop and uninstall shortcuts, 64-bit STA host, paths containing spaces and redirected Windows user data locations.
3. Confirm Restricted/AllSigned and organizational restrictions block this unsigned edition without changing policies. Test only VM policies authorized in the lab plan. Do not infer restriction compliance from unrestricted development-host execution.
4. Use only the inert laboratory HKCU resource outside the production catalog for authorized apply/restore interruption checks. Keep real optimizations unchanged. Verify each user's settings, logs and recovery remain isolated under that user's LocalAppData.
5. Exercise clean install, repeat install, upgrade, interrupted setup and repair. Preserve exact-original recovery records; do not start uninstall/upgrade during a mutation. The installer does not forcibly terminate PowerShell processes.
6. Uninstall through the generated shortcut. Confirm installed files/shortcuts are removed while both users' recovery/settings/logs remain. Use the retained portable recovery console to inspect inert records; uninstall must never implicitly restore settings or delete recovery.
7. Record antivirus/application-control behavior and qualified publisher requirements. No signed or production-qualified result may be inferred from the development installer.

All rows remain UNVERIFIED until actual named-VM evidence exists. Protected startup installation seeding and its separate security lab remain unqualified; ordinary Program Files packaging does not satisfy those gates.
