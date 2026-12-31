import { build } from 'esbuild';
import { readFileSync, writeFileSync } from 'node:fs';

const root = '../../Resources/';
const entries = { Plot:'plot.js', Diagram:'diagram.js', Physics:'physics.js', Scene:'scene.js' };
for (const [name, entry] of Object.entries(entries)) {
  await build({entryPoints:[entry], bundle:true, platform:'browser', target:'safari17',
    format:'iife', minify:true, legalComments:'none', outfile:root+'Interactive'+name+'.txt'});
}
const read = file => readFileSync(file, 'utf8');
const heading = '\n\nOffline interactive pages\n-------------------------\n';
let text = read(root+'ThirdPartyNotices.txt').split(heading)[0] + heading;
for (const pkg of ['three','chart.js','@kurkle/color','@dagrejs/dagre','@dagrejs/graphlib','matter-js']) {
  const dir = 'node_modules/'+pkg+'/';
  const info = JSON.parse(read(dir+'package.json'));
  text += '\n'+pkg+' '+info.version+'\n'+read(dir+(['chart.js','@kurkle/color'].includes(pkg)?'LICENSE.md':'LICENSE')).trim()+'\n';
}
writeFileSync(root+'ThirdPartyNotices.txt',text);
