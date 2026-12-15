const fs = require('fs');
const os = require('os');
const path = require('path');
const { rcedit } = require('rcedit');
const pkgFetchVersion = require('pkg-fetch/package.json').version.split('.');

const executable = path.resolve(process.argv[2] || 'NearBind.exe');
const cacheRoot = process.env.PKG_CACHE_PATH || path.join(os.homedir(), '.pkg-cache');
const runtime = path.resolve(process.argv[3] || path.join(cacheRoot, `v${pkgFetchVersion[0]}.${pkgFetchVersion[1]}`, 'fetched-v18.5.0-win-x64'));
const icon = path.resolve(__dirname, 'icon.ico');
if (!fs.existsSync(executable) || !fs.existsSync(runtime) || !fs.existsSync(icon)) {
  throw new Error('Packaged executable, pkg runtime, or NearBind icon is missing.');
}

const rawPackage = `${executable}.pkg-raw`;
const payloadStart = fs.statSync(runtime).size;
fs.copyFileSync(executable, rawPackage);

function writeAll(fd, buffer, position) {
  let written = 0;
  while (written < buffer.length) written += fs.writeSync(fd, buffer, written, buffer.length - written, position + written);
}

(async () => {
  try {
    await rcedit(executable, {
      icon,
      'version-string': {
        ProductName: 'NearBind',
        FileDescription: 'NearBind desktop companion',
        CompanyName: 'NearBind',
        OriginalFilename: 'NearBind.exe',
      },
      'file-version': '1.0.0.0',
      'product-version': '1.0.0.0',
    });

    const brandedBase = fs.readFileSync(executable);
    const packaged = fs.readFileSync(rawPackage);
    if (brandedBase.length > payloadStart || packaged.length <= payloadStart) {
      throw new Error(`Unexpected pkg layout (base=${brandedBase.length}, payload=${payloadStart}, package=${packaged.length}).`);
    }

    const fd = fs.openSync(executable, 'w');
    try {
      writeAll(fd, brandedBase, 0);
      let position = brandedBase.length;
      const zeroes = Buffer.alloc(Math.min(64 * 1024, payloadStart - position));
      while (position < payloadStart) {
        const size = Math.min(zeroes.length, payloadStart - position);
        writeAll(fd, zeroes.subarray(0, size), position);
        position += size;
      }
      writeAll(fd, packaged.subarray(payloadStart), payloadStart);
    } finally {
      fs.closeSync(fd);
    }
    console.log(`${path.basename(executable)}: NearBind resources applied; pkg payload preserved.`);
  } finally {
    try { fs.rmSync(rawPackage, { force: true }); } catch {}
  }
})().catch(error => {
  console.error(`Could not finalize NearBind executable: ${error.message}`);
  process.exitCode = 1;
});
