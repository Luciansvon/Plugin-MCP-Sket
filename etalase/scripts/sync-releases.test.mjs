import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createHash} from 'node:crypto';
import {assertNoRollback, resolveCatalog, repo, filename} from './sync-releases.mjs';

const base=JSON.parse(readFileSync(new URL('../catalog/plugins.json',import.meta.url),'utf8'));
const fixture=Buffer.concat([Buffer.from('504b0304','hex'),Buffer.alloc(100)]);
const hash=createHash('sha256').update(fixture).digest('hex');
const bom=(v='0.2.2',overrides={})=>({id:'bom-workshop',version:v,asset:`BOM-Workshop-${v}.rbz`,sha256:hash,...overrides});
function setup(entries, tag='bom-v0.2.2', flags={}, payload=fixture) {
  const manifest=Buffer.from(JSON.stringify({schema:1,plugins:entries}));
  const meta=(name,bytes)=>({name,size:bytes.length,state:'uploaded',browser_download_url:`https://github.com/${repo}/releases/download/${tag}/${name}`});
  const assets=[meta(filename,manifest),...entries.map(p=>meta(p.asset,payload))];
  return {tag_name:tag,published_at:'2026-12-11',draft:false,prerelease:false,...flags,assets,
    fetcher:async (u)=>u.endsWith('/'+filename)?manifest:payload};
}
test('satu patch hanya mengubah versi/ukuran/link BOM',async()=>{
  const x=setup([bom()]);
  const result=await resolveCatalog(base,[x],x.fetcher);
  const i=base.findIndex(p=>p.id==='bom-workshop');
  assert.deepEqual(result,base.map((p,j)=>i!==j?p:{...p,version:'0.2.2',size:'1 KiB',downloadUrl:x.assets[1].browser_download_url}));
});
test('rilis gabungan boleh, termasuk versi plugin berbeda',async()=>{
  const x=setup([bom(),{id:'ecodraft',version:'0.3.3',asset:'ecodraft-0.3.3-windows-x64.rbz',sha256:hash}],'bundle-v0.8.0');
  const next=await resolveCatalog(base,[x],x.fetcher);
  assert.deepEqual(next.filter((p,i)=>p.version!==base[i].version).map(p=>[p.id,p.version]),[['bom-workshop','0.2.2'],['ecodraft','0.3.3']]);
});
test('draft, beta, dan rilis lama tanpa manifest tidak menyentuh katalog',async()=>{
  const none=()=>{throw new Error('tidak boleh mengunduh');};
  assert.deepEqual(await resolveCatalog(base,[setup([bom()],'draft',{draft:true}),setup([bom()],'beta',{prerelease:true}),{assets:[],published_at:'x'}],none),base);
});
test('pakai versi tertinggi per plugin, bukan urutan rilis',async()=>{
  const old=setup([bom()]), next=setup([bom('0.2.10')],'patch-10');
  const get=(u)=>u.includes('/patch-10/')?next.fetcher(u):old.fetcher(u);
  for(const releases of [[old,next],[next,old]]) assert.equal((await resolveCatalog(base,releases,get)).find(p=>p.id==='bom-workshop').version,'0.2.10');
});
test('patch lama tidak menurunkan versi bawaan',async()=>{
  const x=setup([bom('0.2.0')]);
  assert.deepEqual(await resolveCatalog(base,[x],x.fetcher),base);
});
test('version collision dibatalkan',async()=>{
  const x=setup([bom()]), y=setup([bom()],'tag-lain');
  await assert.rejects(resolveCatalog(base,[x,y],x.fetcher),/lebih dari satu rilis/);
});
test('Sket CNC tetap ditahan, termasuk jika keliru ditandai available',async()=>{
  const x=setup([bom('0.1.1',{id:'sket-cnc',asset:'sket_cnc-0.1.1-windows-x64.rbz'})]);
  await assert.rejects(resolveCatalog(base,[x],x.fetcher),/ditahan/);
  await assert.rejects(resolveCatalog(base.map(p=>p.id==='sket-cnc'?{...p,status:'available'}:p),[x],x.fetcher),/ditahan/);
});
test('tolak RBZ yang tidak cocok dengan ID dan versi',async()=>{
  const x=setup([bom('0.2.2',{asset:'EcoDraft-0.2.2.rbz'})]);
  await assert.rejects(resolveCatalog(base,[x],x.fetcher),/nama RBZ/);
});
test('checksum salah atau paket hilang tidak menghasilkan katalog baru',async()=>{
  const x=setup([bom('0.2.2',{sha256:'a'.repeat(64)})]);
  await assert.rejects(resolveCatalog(base,[x],x.fetcher),/Checksum/);
  x.assets.pop();
  await assert.rejects(resolveCatalog(base,[x],x.fetcher),/tepat satu aset/);
});
test('pemindaian tidak bisa menurunkan versi atau memindahkan link live diam-diam',()=>{
  const live=base.map(p=>p.id==='bom-workshop'?{...p,version:'0.2.2'}:p);
  assert.throws(()=>assertNoRollback(base,{schema:1,plugins:live}),/mundur/);
  assert.throws(()=>assertNoRollback(base,{schema:1,plugins:base.map(p=>p.id==='bom-workshop'?{...p,downloadUrl:'lain'}:p)}),/tautan/i);
  assert.doesNotThrow(()=>assertNoRollback(base.map(p=>p.id==='bom-workshop'?{...p,status:'held'}:p),{schema:1,plugins:live}));
});
