const fs=require('fs'),path=require('path');
class Phase3Settings {
 constructor(file){this.file=file;this.value={launchAtLogin:false};try{const data=JSON.parse(fs.readFileSync(file));this.value.launchAtLogin=data.launchAtLogin===true;}catch{}}
 save(value){if(typeof value!=='boolean')throw Error('launchAtLogin must be boolean');this.value.launchAtLogin=value;fs.mkdirSync(path.dirname(this.file),{recursive:true});fs.writeFileSync(this.file,JSON.stringify(this.value));return this.value;}
}
module.exports={Phase3Settings};
