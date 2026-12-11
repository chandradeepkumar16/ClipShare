param([Parameter(Mandatory=$true)][string]$Shortcut, [string]$AppId = 'ClipShare.Desktop', [string]$DisplayName = 'ClipShare')
$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
[StructLayout(LayoutKind.Sequential)] public struct ClipPropKey { public Guid fmtid; public uint pid; }
[StructLayout(LayoutKind.Explicit, Size=24)] public struct ClipPropVariant { [FieldOffset(0)] public ushort vt; [FieldOffset(8)] public IntPtr pwszVal; }
[ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
public interface ClipIPropertyStore { void GetCount(out uint count); void GetAt(uint i, out ClipPropKey key); void GetValue(ref ClipPropKey key, out ClipPropVariant value); void SetValue(ref ClipPropKey key, ref ClipPropVariant value); void Commit(); }
public static class ClipShellProperty {
 [DllImport("shell32.dll", CharSet=CharSet.Unicode, PreserveSig=true)]
 static extern int SHGetPropertyStoreFromParsingName(string path, IntPtr bind, uint flags, ref Guid iid, out ClipIPropertyStore store);
 [DllImport("ole32.dll")] static extern int PropVariantClear(ref ClipPropVariant value);
 public static void SetAppId(string path, string appId) {
  Guid iid = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"); ClipIPropertyStore store;
  Marshal.ThrowExceptionForHR(SHGetPropertyStoreFromParsingName(path, IntPtr.Zero, 2, ref iid, out store));
  ClipPropKey key = new ClipPropKey { fmtid = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3"), pid = 5 };
  ClipPropVariant value = new ClipPropVariant { vt = 31, pwszVal = Marshal.StringToCoTaskMemUni(appId) };
  try { store.SetValue(ref key, ref value); store.Commit(); }
  finally { PropVariantClear(ref value); Marshal.ReleaseComObject(store); }
 }
}
'@
$shell = New-Object -ComObject WScript.Shell
$link = $shell.CreateShortcut($Shortcut)
$link.Save()
[ClipShellProperty]::SetAppId((Resolve-Path -LiteralPath $Shortcut).Path, $AppId)
New-Item -Path "HKCU:\Software\Classes\AppUserModelId\$AppId" -Force | Out-Null
Set-ItemProperty -Path "HKCU:\Software\Classes\AppUserModelId\$AppId" -Name DisplayName -Value $DisplayName
