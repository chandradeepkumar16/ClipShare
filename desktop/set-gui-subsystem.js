// Set the packaged Windows executable to the GUI subsystem. The development
// entry point stays a console application so npm start still shows logs.
const fs = require('fs');
const target = process.argv[2] || 'ClipShare.exe';
const fd = fs.openSync(target, 'r+');
try {
  const header = Buffer.alloc(512);
  fs.readSync(fd, header, 0, header.length, 0);
  if (header.toString('ascii', 0, 2) !== 'MZ') throw new Error('Not a PE executable');
  const pe = header.readUInt32LE(0x3c);
  if (pe + 96 > header.length || header.toString('ascii', pe, pe + 4) !== 'PE\0\0') throw new Error('Invalid PE header');
  const optional = pe + 24;
  const magic = header.readUInt16LE(optional);
  if (magic !== 0x20b && magic !== 0x10b) throw new Error('Unsupported PE format');
  const offset = optional + 68;
  const oldValue = header.readUInt16LE(offset);
  if (oldValue !== 3 && oldValue !== 2) throw new Error(`Unexpected subsystem ${oldValue}`);
  const gui = Buffer.alloc(2);
  gui.writeUInt16LE(2);
  fs.writeSync(fd, gui, 0, 2, offset);
  console.log(`${target}: Windows GUI subsystem configured`);
} finally {
  fs.closeSync(fd);
}
