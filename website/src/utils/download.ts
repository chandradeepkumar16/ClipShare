import type { PlatformReleaseConfig, ReleaseFormatOption } from '../config/releases';

export interface DownloadToastState {
  id: number;
  kind: 'started' | 'unavailable' | 'error';
  platformName: string;
  title: string;
  detail: string;
}

export async function triggerReleaseDownload(
  release: PlatformReleaseConfig,
  format?: ReleaseFormatOption,
  onNotify?: (toast: DownloadToastState) => void
): Promise<void> {
  const url = format?.downloadUrl ?? release.downloadUrl;
  const fileName = format?.fileName ?? release.fileName;
  const fileSize = format?.fileSize ?? release.fileSize;

  if (!url || !fileName || release.availability === 'coming-soon' || release.availability === 'unavailable') {
    onNotify?.({
      id: Date.now(),
      kind: 'unavailable',
      platformName: release.name,
      title: `${release.name} installer is not available for direct download`,
      detail: release.distributionNote,
    });
    return;
  }

  try {
    const isExternal = url.startsWith('http://') || url.startsWith('https://');
    if (!isExternal) {
      const probe = await fetch(url, { method: 'HEAD' });
      const contentType = probe.headers.get('content-type') || '';
      if (!probe.ok || contentType.includes('text/html')) {
        onNotify?.({
          id: Date.now(),
          kind: 'error',
          platformName: release.name,
          title: `Missing package: ${fileName}`,
          detail: `Expected package at ${url}. Place the installer in public${url} or update src/config/releases.ts.`,
        });
        return;
      }
    }

    const link = document.createElement('a');
    link.href = url;
    link.download = fileName;
    if (isExternal) {
      link.target = '_blank';
      link.rel = 'noopener noreferrer';
    }
    document.body.appendChild(link);
    link.click();
    link.remove();

    const extraNote = !format && release.installHint ? ` · ${release.installHint}` : '';
    onNotify?.({
      id: Date.now(),
      kind: 'started',
      platformName: release.name,
      title: `Downloading ClipShare ${release.version} for ${release.name}`,
      detail: `${fileName} (${fileSize})${extraNote}`,
    });
  } catch {
    onNotify?.({
      id: Date.now(),
      kind: 'error',
      platformName: release.name,
      title: `Could not start ${release.name} download`,
      detail: release.distributionNote,
    });
  }
}
