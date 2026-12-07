const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

function safeFileName(original) {
  const basename = path.win32.basename(String(original || 'file'));
  const cleaned = basename.replace(/[<>:"/\\|?*\x00-\x1f]/g, '_').replace(/[. ]+$/g, '').trim();
  const name = cleaned || 'file';
  const ext = path.extname(name).slice(0, 24);
  const stem = path.basename(name, ext).slice(0, 180 - ext.length) || 'file';
  return `${stem}${ext}`;
}

async function sha256(file) {
  const hash = crypto.createHash('sha256');
  for await (const chunk of fs.createReadStream(file)) hash.update(chunk);
  return hash.digest('hex');
}

async function saveReceivedFile(source, originalName, destinationDir, expectedSize, expectedHash) {
  const name = safeFileName(originalName);
  const ext = path.extname(name);
  const stem = path.basename(name, ext);
  await fs.promises.mkdir(destinationDir, { recursive: true });
  for (let index = 0; index < 1000; index++) {
    const candidate = index === 0 ? name : `${stem} (${index})${ext}`;
    const target = path.join(destinationDir, candidate);
    try {
      await fs.promises.copyFile(source, target, fs.constants.COPYFILE_EXCL);
    } catch (error) {
      if (error.code === 'EEXIST') continue;
      throw error;
    }
    try {
      const size = (await fs.promises.stat(target)).size;
      if (Number.isFinite(expectedSize) && size !== expectedSize) throw new Error('Received file size mismatch');
      const hash = await sha256(target);
      if (expectedHash && hash !== String(expectedHash).toLowerCase()) throw new Error('Received file hash mismatch');
      return { path: target, name: candidate, size, sha256: hash };
    } catch (error) {
      await fs.promises.unlink(target).catch(() => {});
      throw error;
    }
  }
  throw new Error('Too many files with the same name');
}

module.exports = { safeFileName, saveReceivedFile };
