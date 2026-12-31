# Windows connection-aware notifications — 3.0.6

Phone notification presentation now checks the trusted originating device's NearBind HTTP service and identity. A discovery entry or remembered pairing alone does not permit a new popup. History can still be recorded silently. Source reachability is checked again immediately before Windows delivery.

Pending Windows notifications are coalesced by notification key, bounded to 50 entries and expire after 10 seconds. Removed or superseded events cannot later appear. Mirrored events older than 30 seconds do not create new native popups; unchanged content is not repeatedly announced. A 5-second source monitor removes delivered mirrored toasts after a failed reachability probe, and clears that source's live call/notification banner. Previously delivered mirrored Windows notifications are cleared on app startup; NearBind's saved history remains available.

Local file/clipboard activity notifications remain separate from mirrored phone notifications. Being on the same Wi-Fi with NearBind's service reachable counts as connected; no USB cable or open foreground phone screen is required.

Validation: 32 desktop tests passed, including HTTP integration with a test phone reachable and then stopped, and delivery-queue tests for disconnect-before-delivery, expiry, coalescing and removal. No real phone call was placed. Windows installer and MSIX builds passed. The previous Windows application was uninstalled and 3.0.6 installed at D:\nearbindphase3. Installed binary hash matches the build; one NearBind process is running. Pairing-file hash was unchanged across the final replacement. Windows Notification Center showed zero retained mirrored phone notifications after startup.

Installer: artifacts/Nearbind-Setup-3.0.6.exe
Android and Apple sources were not modified. No Git push or store submission was performed for this update.
