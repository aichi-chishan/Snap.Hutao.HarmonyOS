const test=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const path=require('node:path');
const ts=require(process.env.TYPESCRIPT_PATH||'../ci/node_modules/typescript');
const root=path.join(__dirname,'../entry/src/main/ets');
const read=file=>fs.readFileSync(path.join(root,file),'utf8');

test('navigation in pages and shared controls has no global router dependency',()=>{
  const pages=['pages','components','common'];
  for(const dir of pages){
    for(const file of fs.readdirSync(path.join(root,dir)).filter(name=>name.endsWith('.ets'))){
      assert.doesNotMatch(read(dir+'/'+file),/\brouter\.(?:pushUrl|getParams|getState|back)\s*\(/,file);
    }
  }
  const shell=read('pages/Index.ets');
  assert.match(shell,/this\.getUIContext\(\)\.getRouter\(\)\.getState\(\)/);
  assert.match(shell,/this\.getUIContext\(\)\.getRouter\(\)\.back\(\)/);
});

test('complete verification response uses the current decoder and never logs session content',()=>{
  const source=read('data/network/AigisSession.ets');
  const out=ts.transpileModule(source,{reportDiagnostics:true,compilerOptions:{
    module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});
  assert.equal(out.diagnostics.length,0);
  const messages=[],exports={};
  const util={Base64Helper:class {decodeSync(raw){return Buffer.from(raw,'base64');}},
    TextDecoder:{create:()=>({decodeToString:bytes=>new TextDecoder().decode(bytes)})}};
  vm.runInNewContext(out.outputText,{exports,require:name=>{
    if(name==='@kit.ArkTS')return {util};
    assert.ok(name.endsWith('/Logger'));return {Logger:{info:(tag,s)=>messages.push(s),warn:(tag,s)=>messages.push(s)}};
  }});
  const input={session_id:'private-fixture',mmt_type:3,
    data:JSON.stringify({gt:'test-only',challenge:'synthetic-测试'})};
  const encode=text=>Buffer.from(text,'utf8').toString('base64');
  const valid=exports.AigisSession.parse(encode(JSON.stringify(input)));
  assert.equal(valid.sessionId,input.session_id);assert.equal(valid.challenge,'synthetic-测试');
  assert.equal(exports.AigisSession.parse(encode('private-fixture invalid response')),undefined);
  assert.doesNotMatch(messages.join(' '),/private-fixture|synthetic|test-only/);
});
