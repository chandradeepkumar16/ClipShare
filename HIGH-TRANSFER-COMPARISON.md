# NearBind high-transfer code comparison

Baseline: pushed phase-3 commit df486d662e08c0ff290469f37e513d65dc21d5d3, verified against origin/phase-3.
Candidate: E:\NearBind\phase3-high transfer\Clipshare_phase3.
The requested __MACOSX\Clipshare_phase3 directory contains AppleDouble archive metadata, not application source; the sibling source directory was compared instead.

This is a source comparison, not an end-to-end certification or throughput benchmark. No application code, branch, installed app or remote repository was changed. Generated binaries, caches, dependencies, signing material and Apple metadata were excluded. Line-ending differences were normalized.

## Scope

Across the compared source/document/configuration files: 30 modified, 15 baseline files missing, and no additional candidate source files. New functionality is implemented inside existing files. The missing files include release reports, tests and callback/notification modules; this is not 15 missing product features.

Platform coverage: iOS 31 tracked files unchanged; macOS 5/40 differ; Android 13/60 differ; desktop 16/84 differ; browser extension 11 unchanged; website 51 unchanged; shared module 1 unchanged; desktop-kmp 4 unchanged; protocol notes 1 unchanged. Remaining differences concern build, MSIX, documentation and scripts.

## Added or improved in the high-transfer candidate

1. Windows large-file sending streams from disk using 256 KiB reads and HTTP backpressure instead of loading the entire file and multipart body into RAM. SHA-256 computation is streamed too. Progress and transfer completion/failure records remain.
2. Windows incoming general-file limit rises from 210 MiB to 10 GiB. Send/group-relay socket inactivity timeouts rise from 30 to 120 seconds. Server request/socket timeouts are disabled. These are implementation limits/settings, not measured transfer speed or proof that every 10 GiB route succeeds.
3. Android general-file receive limit rises from 200 MiB to 10 GiB. New streamMultipartFileUpload sends selected files directly from content-provider streams, using 64 KiB buffers, fixed-length streaming where the size is known, and chunked streaming otherwise. Group relays stream from disk instead of reading each file into memory. Upload connection/read timeouts are increased. Generic /api/upload forwarding is removed from the old memory-buffered relay path so the dedicated upload flow can handle it.
4. macOS /api/upload body ceiling rises from 210 MiB to 10 GiB. The known-length incoming upload path spools the HTTP body to temporary disk, parses multipart content from disk, tracks byte counts and validates/stores file-backed parts. The chunked incoming path is still a separate buffered implementation; this is not a universal streaming rewrite.
5. macOS adds file-URL validation using a 4 KiB signature prefix plus image/PDF file checks, and move/copy storage from temporary files. This avoids materializing the whole file for the revised validation/storage paths. Existing blocked executable formats are still blocked.
6. macOS adds file-backed group relay uploads and longer upload resource timeouts (300 seconds to 7,200 seconds). Upload request timeout changes from 30 to 120 seconds. Extra temporary-disk usage and cleanup behavior need large-file testing.
7. Windows adds WASAPI active-audio-session fallback. Browsers/players without SMTC metadata can appear as media sessions using process/window labels. More player/browser names are recognized, and an idle browser extension no longer hides fallback sessions. Query retry delay falls from 15 to 3 seconds. Fallback audio sessions have no timeline/seek data; this does not guarantee full playback controls for every application.
8. macOS adds MediaRemote.framework now-playing metadata/control integration: artwork, elapsed time, duration, playback state, play/pause/skip and seek attempts, combined with existing media sources. This dynamically loads a private macOS framework, making OS compatibility and distribution validation necessary.
9. macOS improves audio process-to-parent-application attribution, Safari DOM probing, selection of the playing audio/video element, recognition of additional music/video services and some previously unrecognized active web media. Actual detail/control availability still depends on browser permissions, DOM access and source metadata.
10. Clicking media artwork on macOS also attempts to focus native/MediaRemote sessions; previously the click behavior targeted extension/browser-tab sources.

## Present in pushed phase-3 but missing/regressed in candidate

1. Phone-side exact contact-name resolution for callbacks is absent. Candidate Windows UI/server again requires a number and asks for manual input if it is missing.
2. Android CallbackManager/CallbackNumbers/CallbackActivity modules are missing. That removes the optional local Contacts lookup, ambiguity selection, contact picker, dedicated callback opt-in and permission setup, and the dark consistent callback page.
3. Actual SIM callback placement regresses to ACTION_DIAL, which opens the dialer. Pushed code uses TelecomManager.placeCall after consent and CALL_PHONE permission. Candidate's callback_opened/Calling messages do not establish that a phone call was placed.
4. The explicit non-dialling callback preview path, validation tests, honest phone-action/status handling and separate Windows Call via phone option for WhatsApp rows are absent. WhatsApp links still open a handoff/chat; they do not themselves prove voice-call initiation.
5. The call-history store no longer prioritizes an explicit phoneNumber field, relying on text extraction instead.
6. Independent native Windows activity notifications are absent. Candidate restores notch-dependent/custom toast behavior for ordinary activities and lacks activity-notification.js, centralized native dispatch, the native helper's per-user shortcut/AppUserModelID registration/repair and associated tests. Mirrored phone notifications still exist; all notification functionality has not been removed.
7. Windows Tray Recent Transfers loses its named, 168-DIP bounded ScrollViewer, reintroducing the growing-notch problem. Alerts still has its bounded scrolling implementation. The transfer-history layout regression tests are absent.
8. Android version drops from 3.0.6/code 14 to 3.0.3/code 11; Windows package/UI version drops from 3.0.5 to 3.0.1. Candidate package versioning cannot be used directly as an update over the current releases.
9. Android build fixes are missing: plugin-management AGP reverts from 8.10.1 to 8.5.2, the explicit Kotlin root build-file selection is absent despite both root build files being present, and the Kotlin clean-task registration fix is absent. The release build script no longer runs callback unit tests. A fresh build must be verified before adopting this folder.
10. Release/deployment reports and several callback/notification regression-test files from the pushed branch are absent.

## Substantial features retained in both

Android/Windows text and clipboard sharing, screenshot/photo sharing, automatic photo sharing, general-file sharing, multiple-file sending, group/device management, discovery/manual IP, history/resend/file management, screen viewing/phone mirroring, remote input/trackpad, call/notification mirroring, notch UI, existing browser media bridge, and the already present Apple code remain. The new folder is mainly a large-transfer/media enhancement over an older Windows/Android callback/build baseline.

iOS has no source changes at all in this comparison, so it has not received the new large-file streaming or MediaRemote improvements. Website, extensions, shared, desktop-kmp and protocol notes are also unchanged.

## Separate note: local Windows 3.0.6 is newer than the pushed baseline

The current working tree additionally contains the connection-aware notification fix built after df486d6: source reachability checks before presentation and native delivery, bounded/coalesced/expiring pending banners, offline mirrored-toast removal, startup cleanup and disconnect tests. These changes are absent from the high-transfer candidate, but were not part of the last pushed baseline used above.

## Recommended release base

Keep phase-3 as the base and selectively port the streaming/large-file and media improvements. Preserve the callback, native activity notification, Tray scrolling, build and local connection-aware notification fixes. Do not replace the whole current workspace with this candidate. Retest direct and group transfers in each supported direction, unknown-size/chunked uploads, insufficient disk space, interrupted transfers, duplicate handling, and receiver limits. Streaming is not resumable transfer and does not increase Wi-Fi bandwidth by itself.

Machine-readable changed-file inventory and per-file diffs: .work/high-transfer-compare/changes.json and adjacent .diff files in the current workspace.
