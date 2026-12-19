# Samae Icon Themes — third-party notice

Vehicle's Icon Themes implementation is derived in part from the user-supplied
`Samae-main.zip` source (`IconThemeStore.swift`, `IconLayout.swift`,
`IconThemeRepoBrowser.swift` icon ZIP extraction, `AppCatalog.swift`, and
`CSStore` / `CSSandbox` support).

The transferred icon-theme mechanisms include WebClip creation and removal,
`IconState.plist` / `DesiredIconState.plist` transactional updates, backups,
rollback, per-app restore, installed-app filtering, and ZIP PNG extraction by
reverse-DNS Bundle ID filename.

The transferred portions are distributed under **GPL-3.0-only**. See
`Samae-GPL-3.0.txt` for the complete license text. Vehicle-specific UI and
staging behavior are separate adaptations; source-file notices are preserved.
