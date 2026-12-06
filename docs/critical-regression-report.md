# Critical regression report

## Starting state and recovery

The latest repository is `ClipsharePs512/Clipshare` on branch `master` at `758920b`. Git status already contained extensive uncommitted work in Windows, macOS, Android, and iOS sources. This repair changed only the Windows desktop files and these reports; no reset or cleanup of user changes was performed. The repository itself is the recovery point, and the prior installer remains available from Git history. Work-specific build cache and temporary paths are on E:.

## Discovery and device state

- **Observed:** activity showed `[discovery] subnet scan started interfaces=3 targets=1518` repeatedly; devices sometimes disappeared.
- **Root causes:** `server.js:scanLocalSubnet` was scheduled every six seconds and released `scanInProgress` after queueing requests rather than after completion. The virtual `vgate0` interface was scanned. Under heavy load, overlapping UI log polls could append the same entry repeatedly; fractional timestamp IDs could also arrive out of order and skip entries. The identical timestamps in the supplied log therefore do not, by themselves, prove that 11 scans started in one second.
- **macOS reference:** `MacNetworkDiscoveryManager` has one Bonjour browser, one guarded sweep task, path monitoring, and a device ID keyed map.
- **Repair:** one scanner awaits all probes with 32 workers and 900 ms timeouts; mDNS remains active; a 120 s fallback and 15 s manual cooldown apply. Virtual tunnel interfaces are skipped, known peers get liveness checks, network changes queue a refresh, and shutdown cancels requests. Activity log IDs are monotonic integers. Manual IP checks all platform ports or an explicit port.
- **Result:** packaged EXE reported one scan start with 759 targets while observed, and a subsequent activity query from the latest ID returned zero replayed entries. Device discovery across actual Mac/Android/iOS devices remains to be tested.

## Clipboard send and receive

- **Observed:** copies were not reliably sent or received.
- **Root causes:** `server.js:readClipboard` started a PowerShell process every second; errors were returned as empty text. Incoming writes could be seen by the local poller before `lastCopiedText` was updated. Device discovery failures left outgoing sends with no targets.
- **macOS reference:** `MacBackgroundWatchers` watches pasteboard change count; `MacClipboardSyncEngine` sends JSON to `/api/clipboard` and requires a `received` acknowledgement after write.
- **Repair:** `clipboard_monitor.ps1` is one persistent STA process using `GetClipboardSequenceNumber`, with a 300 ms check and restart if it exits. The server marks incoming text before writing, verifies the Windows write before acknowledging, sends to peers concurrently, and records local copies with IDs in history. Payload text is not logged.
- **Result:** packaged EXE started the monitor and logged `monitor ready`. A Unicode and multiline `/api/send-direct` request to a local protocol test receiver returned `success: true`. This proves the outgoing JSON/HTTP/ack path; it does **not** prove a second device applied the clipboard. Actual Windows ↔ macOS/Android/iOS clipboard tests remain for the user.

## Notch Mode

- **Observed:** clicking Notch Mode appeared to do nothing.
- **Root cause:** `server.js:/api/window/minimize` hid the dashboard first, ignored WPF output, and returned success before the window existed. Under load, WPF startup exceeded the initial eight second readiness limit.
- **macOS reference:** `MacNotchWindowController` presents a native overlay while sharing the app's model.
- **Repair:** `notch.ps1` emits a readiness marker after content is rendered; the endpoint waits, reports launch failures, keeps the dashboard visible on failure, reuses an already open notch, and restores the dashboard after notch exit. The browser button shows the actual result.
- **Result:** packaged EXE returned `status:notch`; `/api/notch-state` reported active; one `notch.ps1` process was present. A second minimize kept the same PID, and restore returned `status:restored`. Individual notch media, transfer, and screenshot actions were not exercised end to end.

## Lag and excess processes

- **Observed:** slow UI and many PowerShell processes.
- **Root cause:** `queryMediaState` used `exec` to launch a shell and PowerShell, while dashboard and background pollers started new requests every few seconds. Timeout could leave the PowerShell child alive. During the first packaged run, 49 `media_control.ps1` processes were observed.
- **Repair:** direct `execFile` now owns the child process; status queries are single flight, back off 15 seconds after failure, and run from one six second background timer. `/api/media` returns cached shared state immediately.
- **Result:** after the repair, observed media helper count was 0 at the sample point and one scan start was present. A native media status call took about 3.9 s on this host, explaining why per request launching was harmful. Long duration CPU and memory profiling remains to be done.

## Terminal window and installer

- **Observed:** direct EXE launch showed a terminal; wrapper paths behaved differently.
- **Root cause:** `pkg` emitted a console subsystem executable. A PowerShell child attempting to hide its own console could not change the parent EXE subsystem.
- **Repair:** `set-gui-subsystem.js` changes only the packaged PE subsystem from 3 to 2 after `pkg`; the debug `npm start` path retains its console. The installer includes the persistent clipboard monitor script. Build caches and temp files were redirected to E:.
- **Result:** PE subsystem was read back as 2. The packaged EXE launched and `/api/ping` returned 200; `build.bat` produced `ClipShare.exe` and `ClipShare-Setup-1.0.0.exe` successfully. A visual check on the user's laptop is still needed to confirm no console appears there.

## Verification commands and limits

- `node --check desktop/server.js`: passed.
- PowerShell parser for `desktop/notch.ps1` and `desktop/clipboard_monitor.ps1`: zero errors.
- `cmd /c desktop/build.bat`: EXE and NSIS installer built successfully.
- Live packaged API: `/api/ping`, log cursor, Notch Mode, restore, direct-send protocol receiver: passed as described above.
- Final rebuilt EXE startup: `/api/ping` returned `ok`, clipboard monitor reported ready, one scan start was logged, and quit left zero ClipShare/helper processes.
- Physical device matrix and macOS runtime: unavailable on this Windows host; no claim of cross-device success is made.

## Remaining risks

The Windows clipboard is shared with the user. The live test avoided overwriting its existing HTML clipboard data, so an actual receive/write test and rapid-copy stress test still need to be performed after installation. Network policies, firewall state, Wi-Fi client isolation, and peer app versions can affect discovery independently of the Windows code. The WPF notch's full action matrix and long duration performance have not been measured on the target laptop.
