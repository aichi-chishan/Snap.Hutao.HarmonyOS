// Exercise the real bounded suspicion set and resource lifecycle with a deterministic native decoder.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require(process.env.TYPESCRIPT_PATH || '../../ci/node_modules/typescript');
const source = fs.readFileSync(path.resolve(__dirname,'../../entry/src/main/ets/data/local/CachedImageProbe.ets'),'utf8');
const code = ts.transpileModule(source,{reportDiagnostics:true,
  compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});
assert.equal(code.diagnostics.length,0);

module.exports = (read = () => Buffer.from([1]), valid = bytes => bytes.length > 0) => {
  const exports={}, open = new Set();
  const fileIo = {
    OpenMode:{READ_ONLY:1,NOFOLLOW:16},
    async open(file,flags){assert.equal(flags,17);open.add(file);return{fd:file}},
    async stat(fd){return{isFile:()=>true,size:read(fd).length}},
    async close({fd}){assert.ok(open.delete(fd))},
  };
  const fileUri = {FileUri:class{constructor(uri){
    this.path=decodeURIComponent(uri.startsWith('file://fixture/')?uri.slice('file://fixture/'.length):new URL(uri).pathname);
  }}};
  const image = {createImageSource(value){
    const bytes = typeof value==='string'?read(value):Buffer.from(value);
    return {getImageInfo:async()=>({size:{width:32,height:32}}),
      createPixelMap:async()=>{if(!valid(bytes))throw Error('invalid image');return{release:async()=>{}}},
      release:async()=>{}};
  }};
  vm.runInNewContext(code.outputText,{exports,require:id=>id==='@kit.CoreFileKit'?{fileIo,fileUri}:{image}});
  return {...exports,open};
};
