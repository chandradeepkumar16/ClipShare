const fs = require('fs');
const path = require('path');
const { rcedit } = require('rcedit');

const executable = path.resolve(process.argv[2] || 'NearBind.exe');
const icon = path.resolve(__dirname, 'icon.ico');

if (!fs.existsSync(executable)) throw new Error(`Executable not found: ${executable}`);
if (!fs.existsSync(icon)) throw new Error(`NearBind icon not found: ${icon}`);

rcedit(executable, {
  icon,
  'version-string': {
    ProductName: 'NearBind',
    FileDescription: 'NearBind desktop companion',
    CompanyName: 'NearBind',
    OriginalFilename: 'NearBind.exe',
  },
  'file-version': '1.0.0.0',
  'product-version': '1.0.0.0',
}).then(() => {
  console.log(`${path.basename(executable)}: NearBind icon and Windows version resources embedded`);
}).catch(error => {
  console.error(`Could not embed NearBind Windows resources: ${error.message}`);
  process.exitCode = 1;
});
