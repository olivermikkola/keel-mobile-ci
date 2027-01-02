import { chromium } from 'playwright-core';
import assert from 'node:assert/strict';
import { readFileSync, mkdtempSync, rmSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { join } from 'node:path';

const scratch=mkdtempSync(join(process.env.TMPDIR || process.cwd(),'interactive-'));
const browser=await chromium.launch({executablePath:process.env.CHROMIUM,headless:true,
  args:['--enable-unsafe-swiftshader','--use-angle=swiftshader']});
try {
  const page=await browser.newPage({viewport:{width:390,height:844},offline:true});
  const errors=[], requests=[];
  page.on('pageerror', e=>errors.push(String(e)));
  page.on('request', r=>{if(/^https?:/.test(r.url())) requests.push(r.url())});
  for(const key of ['Plot','Diagram','Physics','Scene']){
    await page.addInitScript({path:'../../Resources/Interactive'+key+'.txt'});
  }
  const main=join(scratch,'main.swift');
  const {writeFileSync}=await import('node:fs');
  writeFileSync(main,`import Foundation
let html = try String(contentsOfFile: "../../Resources/InteractiveExamples.html", encoding: .utf8)
let page = CommandLine.arguments.count == 1 ? html : QuickPage.parse(CommandLine.arguments[1])!.html
print(WebPreview.document(html: page, path: "examples.html") { _ in nil })`);
  execFileSync('swiftc',['../../Harness/WebPreview.swift','../../Harness/QuickPage.swift',main,'-o',join(scratch,'preview')]);
  const html=execFileSync(join(scratch,'preview'),[],{encoding:'utf8'});
  await page.goto('data:text/html;charset=utf-8,'+encodeURIComponent(html));
  const select=async name=>page.getByRole('button',{name,exact:true}).click();
  async function check(name) {
    assert.equal(await page.locator('#stage').innerText().then(x=>x.includes('could not start')),false);
    assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
    if(process.env.PROOF) await page.screenshot({path:join(process.env.PROOF,name+'.png'),fullPage:true});
    console.log('passed',name);
  }
  await page.getByRole('slider').fill('250');
  const last=()=>page.evaluate(()=>Chart.getChart(document.querySelector('canvas')).data.datasets[0].data.at(-1));
  assert.equal(await last(),1500);
  await check('chart');
  await select('Math');
  await page.getByRole('slider').fill('3');
  assert.equal(await page.evaluate(()=>Chart.getChart(document.querySelector('canvas')).data.datasets[0].data[300].y),-1);
  await check('math');
  await select('Diagram'); await select('Add review');
  assert.equal(await page.locator('svg text').count(),5);
  await check('diagram');
  await select('Physics');
  const pixels=()=>page.evaluate(()=>document.querySelector('canvas').toDataURL());
  await page.waitForTimeout(140);const before=await pixels();
  await page.waitForTimeout(200);assert.notEqual(before,await pixels());
  await check('physics');
  await select('3D');await page.waitForTimeout(400);
  const c=page.locator('canvas');
  const original=await c.screenshot();
  const bounds=await c.boundingBox();
  await page.mouse.move(bounds.x+100,bounds.y+100);await page.mouse.down();
  await page.mouse.move(bounds.x+205,bounds.y+160,{steps:5});await page.mouse.up();
  assert(original.length>3000);assert(!original.equals(await c.screenshot()));
  await check('three');
  assert(await page.evaluate(async()=>{try{await fetch('https://example.com');return false}catch{return true}}));
  async function ask(query){
    const wrapped=execFileSync(join(scratch,'preview'),[query],{encoding:'utf8'});
    await page.goto('data:text/html;charset=utf-8,'+encodeURIComponent(wrapped));
  }
  await ask("Make an interactive chart of my savings for Jan 120, Feb 220 and Mar 350. Let me change Mar with a slider.");
  const series=()=>page.locator('keel-chart').evaluate(el=>el.chart.data.datasets[0].data);
  assert.deepEqual(await series(),[120,220,350]);
  await page.getByRole('slider',{name:'Mar'}).press('End');
  assert.deepEqual(await series(),[120,220,700]);
  if(process.env.PROOF) await page.screenshot({path:join(process.env.PROOF,'series.png'),fullPage:true});
  await ask("Build a diagram showing the steps of my trip from Turku to Helsinki to Tallinn.");
  assert.deepEqual(await page.locator('svg text').allTextContents(),['Turku','Helsinki','Tallinn']);
  assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
  if(process.env.PROOF) await page.screenshot({path:join(process.env.PROOF,'simple.png'),fullPage:true});
  console.log('passed editable series and ordered flow');
  assert.deepEqual(requests,[]);assert.deepEqual(errors,[]);
  console.log('No external requests or script errors');
} finally {await browser.close();rmSync(scratch,{recursive:true,force:true})}
