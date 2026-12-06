$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class ClipShareClipboardSequence {
    [DllImport("user32.dll")]
    public static extern uint GetClipboardSequenceNumber();
}
'@

$lastSequence = [uint32]0
while ($true) {
    $sequence = [ClipShareClipboardSequence]::GetClipboardSequenceNumber()
    if ($sequence -ne $lastSequence) {
        try {
            $value = Get-Clipboard -Raw -ErrorAction Stop
            $encoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes([string]$value))
            [Console]::Out.WriteLine("$sequence|$encoded")
            [Console]::Out.Flush()
            $lastSequence = $sequence
        } catch {
            # Another application can temporarily lock the clipboard. Retry on the next tick.
        }
    }
    Start-Sleep -Milliseconds 300
}
