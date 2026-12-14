// Exercise native resources from the repository in the host CI, including numeric positional placeholders.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require(process.env.TYPESCRIPT_PATH || '../../ci/node_modules/typescript');
const root = path.resolve(__dirname,'../../entry/src/main');
const strings = new Map(), programs = new Map();

function resources(locale = 'base') {
  if (!strings.has(locale)) {
    const values = new Map();
    const dir = path.join(root,'resources',locale,'element');
    for (const name of fs.readdirSync(dir).filter(s=>s.endsWith('.json'))) {
      for (const row of JSON.parse(fs.readFileSync(path.join(dir,name),'utf8')).string??[]) {
        values.set('app.string.'+row.name,row.value);
      }
    }
    strings.set(locale,values);
  }
  return (key,...args)=>{
    const value=strings.get(locale).get(key);
    assert.ok(value,locale+' '+key);
    let index=0;
    const result=value.replace(/%(?:(\d+)\$)?([dsf])/g,(_,position,type)=>{
      const argument=args[position?Number(position)-1:index];
      index++;assert.notEqual(argument,undefined,locale+' '+key);
      if (type==='d')assert.ok(Number.isInteger(argument),locale+' '+key);
      return String(argument);
    });
    assert.equal(index,args.length,locale+' '+key);
    return result;
  };
}

function labels(locale = 'base', raw = false) {
  const env = { $r:raw ? (id,...params)=>({id,params}) : resources(locale) };
  const modules = {};
  for(const name of ['common/DateUtil','model/DailyNote','components/DailyNoteLabels']){
    if(!programs.has(name)){
      const source=fs.readFileSync(path.join(root,'ets',name+'.ets'),'utf8');
      const output=ts.transpileModule(source,{compilerOptions:{
        module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022
      },reportDiagnostics:true});
      assert.equal(output.diagnostics.length,0);
      programs.set(name,new vm.Script(output.outputText,{filename:name+'.ets'}));
    }
    const exports={};
    programs.get(name).runInNewContext({...env,exports,require:id=>modules[id.split('/').at(-1)]});
    modules[name.split('/').at(-1)]=exports;
  }
  return {...modules.DailyNote,...modules.DailyNoteLabels,...modules.DateUtil};
}

module.exports={labels,resources};
