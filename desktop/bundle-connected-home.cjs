// Bundle presentation assets into the HTML served by the packaged desktop app.
// The local HTTP server deliberately exposes only specific public resources.
const fs = require('fs');
const path = require('path');
const publicDir = path.join(__dirname, 'public');
const htmlPath = path.join(publicDir, 'index.html');
let html = fs.readFileSync(htmlPath, 'utf8');
const assets = [
  { name: 'style', file: 'connected-home.css', tag: 'style',
    legacy: /<link rel="stylesheet" href="\/connected-home\.css">/ },
  { name: 'script', file: 'connected-home.js', tag: 'script',
    legacy: /<script src="\/connected-home\.js"><\/script>/ }
];
for (const asset of assets) {
  const source = fs.readFileSync(path.join(publicDir, asset.file), 'utf8');
  if (new RegExp(`</${asset.tag}`, 'i').test(source)) throw new Error(`Unexpected closing tag in ${asset.file}`);
  const start = `<!-- connected-home-${asset.name}:start -->`;
  const end = `<!-- connected-home-${asset.name}:end -->`;
  const generated = `${start}\n<${asset.tag} id="connected-home-${asset.name}">\n${source}\n</${asset.tag}>\n${end}`;
  const block = new RegExp(`${start}[\\s\\S]*?${end}`);
  if (block.test(html)) html = html.replace(block, () => generated);
  else if (asset.legacy.test(html)) html = html.replace(asset.legacy, () => generated);
  else throw new Error(`Missing Connected Home ${asset.name} slot`);
}
if (/\b(?:src|href)="\/connected-home\.(?:css|js)"/.test(html)) throw new Error('Unbundled Connected Home asset remains');
fs.writeFileSync(htmlPath, html, 'utf8');
console.log('Connected Home stylesheet and view script embedded in desktop HTML.');
