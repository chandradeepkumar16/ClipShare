const fs = require('fs');
const path = require('path');

const source = path.resolve(__dirname, '..', 'browser-extension');
const destination = path.join(__dirname, 'browser-extension');
const files = fs.readdirSync(source, { recursive: true }).filter(name => fs.statSync(path.join(source, name)).isFile());
const check = process.argv.includes('--check');
let different = false;

for (const name of files) {
  const from = path.join(source, name);
  const to = path.join(destination, name);
  fs.mkdirSync(path.dirname(to), { recursive: true });
  const sourceBytes = fs.readFileSync(from);
  const same = fs.existsSync(to) && sourceBytes.equals(fs.readFileSync(to));
  if (same) continue;
  different = true;
  if (!check) fs.copyFileSync(from, to);
}

const extra = fs.readdirSync(destination, { recursive: true }).filter(name => fs.statSync(path.join(destination, name)).isFile() && !files.includes(name));
if (extra.length) throw new Error(`Packaged extension has files absent from source: ${extra.join(', ')}`);
if (check && different) throw new Error('Packaged extension differs from browser-extension source');
console.log(check ? 'Browser extension copies match' : 'Packaged browser extension synchronized');
