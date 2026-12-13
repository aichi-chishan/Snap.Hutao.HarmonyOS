// Text-only audit. CI has no Windows checkout. An optional checkout argument also detects upstream drift.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const docs = path.join(__dirname, '..', 'docs');
const manifest = fs.readFileSync(path.join(docs, 'PORT_PARITY.md'), 'utf8');
const revision = manifest.match(/Snap\.Hutao\.Remastered\/tree\/([a-f0-9]{40})/)?.[1];
const project = 'src/Snap.Hutao.Remastered/Snap.Hutao.Remastered';
const files = new Set(), commands = new Set();
assert.ok(revision, 'specify the reference revision');
const prefix = 'https://github.com/SnapHutaoRemasteringProject/Snap.Hutao.Remastered/blob/' + revision + '/' + project + '/';
for (const link of manifest.matchAll(/\]\((\.\.?\/[^)]+)\)/g)) {
  assert.ok(fs.statSync(path.resolve(docs, link[1])).isFile(), link[1]);
}

for (const line of manifest.split(/\r?\n/).filter(line => line.startsWith('| ['))) {
  const [, source, names, status, evidence, regression] = line.split('|').map(value => value.trim());
  const url = source.match(/^\[.+\]\((.+\.cs)\)$/)?.[1];
  assert.ok(url?.startsWith(prefix), source);
  const file = url.slice(prefix.length);
  files.add(file);
  assert.ok(['接通','适配','部分','待补','排除','平台','内部'].includes(status), line);
  if (['接通','适配','部分'].includes(status)) {
    assert.match(evidence, /\.\.\/entry\/src\/main\/ets\/.+\.ets\)/);
    assert.match(regression, /\.\.\/tests\/.+\.[cm]js\)/);
  }
  for (const token of names.split(/\s+/)) {
    const name = token.match(/^\x60(\w+)\x60$/)?.[1];
    assert.ok(name, line);
    const key = file + '#' + name;
    assert.ok(!commands.has(key), 'duplicate: ' + key);
    commands.add(key);
  }
}
assert.ok(commands.size > 0 && manifest.includes(files.size + ' 个文件的 ' + commands.size + ' 个'), 'refresh manifest totals');

function collect(directory, relative, result) {
  for (const entry of fs.readdirSync(directory, {withFileTypes:true})) {
    const target = path.join(directory, entry.name);
    const file = relative + entry.name;
    if (entry.isDirectory() && !['bin', 'obj', '.git'].includes(entry.name)) {
      collect(target, file + '/', result);
    } else if (entry.isFile() && entry.name.endsWith('.cs')) {
      const source = fs.readFileSync(target, 'utf8');
      for (const attribute of source.matchAll(/^\s*\[Command\s*\(\s*([^\r\n]*)/gm)) {
        const name = attribute[1].match(/^"(\w+)Command"/)?.[1];
        assert.ok(name, 'review unfamiliar command declaration in ' + file + ': ' + attribute[1]);
        const key = file + '#' + name;
        assert.ok(!result.has(key), 'duplicate upstream declaration: ' + key);
        result.add(key);
      }
    }
  }
}
if (process.argv[2]) {
  const upstream = new Set();
  collect(path.resolve(process.argv[2], project), '', upstream);
  const added = [...upstream].filter(key => !commands.has(key));
  const removed = [...commands].filter(key => !upstream.has(key));
  assert.deepEqual({ added, removed }, { added: [], removed: [] }, 'review Windows command changes');
}
console.log('PASS: ' + commands.size + ' command mappings, ' + files.size + ' Windows files' +
  (process.argv[2] ? ', checked against local checkout' : ', checked manifest and local links'));
