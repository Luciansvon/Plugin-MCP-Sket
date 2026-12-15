import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFile, writeFile, rename} from 'node:fs/promises';
import {pathToFileURL} from 'node:url';

export const repo = 'Luciansvon/Plugin-MCP-Sket';
export const filename = 'etalase-release.json';
const root = new URL('../', import.meta.url);
const assetLimit = 100 * 1024 * 1024;
const sha = (bytes) => createHash('sha256').update(bytes).digest('hex');
const version = (s) => {
  assert(typeof s === 'string' && /^(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})$/.test(s), 'Versi harus mayor.minor.patch');
  return s.split('.').map(Number);
};
const cmp = (a,b) => {
  const x=version(a), y=version(b);
  return x[0]-y[0] || x[1]-y[1] || x[2]-y[2];
};
const url = (tag, name) => `https://github.com/${repo}/releases/download/${tag}/${name}`;
const exactAsset = (list, tag, name) => {
  const found=list.filter(a=>a.name===name);
  assert.equal(found.length,1,`${tag}: perlu tepat satu aset ${name}`);
  const a=found[0];
  assert(a.state==='uploaded' && a.browser_download_url===url(tag,name),`${tag}: aset belum siap atau alamat tidak cocok`);
  return a;
};
function formatSize(bytes) {
  return bytes>=1048576
    ? `${(bytes/1048576).toFixed(1).replace('.',',')} MiB`
    : `${Math.ceil(bytes/1024)} KiB`;
}

export async function resolveCatalog(base, releases, download) {
  const byId=new Map(base.map(p=>[p.id,p]));
  const candidates=new Map();
  const versionsSeen=new Set();
  for (const release of releases) {
    if (release.draft || release.prerelease || !release.published_at) continue;
    const {tag_name:tag,assets}=release;
    if (!assets.some(a=>a.name===filename)) continue;
    assert(/^[A-Za-z0-9][A-Za-z0-9_.-]{0,79}$/.test(tag), 'Tag rilis tidak didukung');
    const manifest=exactAsset(assets,tag,filename);
    assert(Number.isSafeInteger(manifest.size) && manifest.size>0 && manifest.size<=16384,'Ukuran manifest tidak valid');
    const bytes=await download(manifest.browser_download_url,16384);
    assert.equal(bytes.length,manifest.size,'Ukuran manifest berubah');
    const data=JSON.parse(bytes.toString('utf8'));
    assert(data.schema===1 && Array.isArray(data.plugins) && data.plugins.length>0 && data.plugins.length<=byId.size,`${tag}: manifest tidak valid`);
    const seen=new Set();
    for (const entry of data.plugins) {
      const {id,version:v,asset,sha256}=entry;
      const p=byId.get(id);
      assert(p && p.status==='available' && id!=='sket-cnc',`${tag}: plugin tidak dikenal atau ditahan: ${id}`);
      assert(!seen.has(id),`${tag}: ID ganda: ${id}`);
      seen.add(id);
      version(v);
      const baseName=p.downloadUrl.split('/').at(-1), token='-'+p.version;
      assert(baseName.includes(token),'Nama aset awal tidak memuat versi plugin');
      assert(asset===baseName.replace(token,'-'+v),`${tag}: nama RBZ tidak cocok dengan ID dan versi ${id}`);
      assert(typeof sha256==='string' && /^[0-9a-f]{64}$/.test(sha256),`${tag}: SHA-256 tidak valid`);
      if (cmp(v,p.version)<=0) continue;
      const key=`${id}@${v}`;
      assert(!versionsSeen.has(key),`Versi ${id} ${v} muncul pada lebih dari satu rilis`);
      versionsSeen.add(key);
      const previous=candidates.get(id);
      if (previous && cmp(v,previous.v)<0) continue;
      candidates.set(id,{tag,v,assets,asset,sha256});
    }
  }
  return Promise.all(base.map(async p=>{
    const next=candidates.get(p.id);
    if (!next) return p;
    const a=exactAsset(next.assets,next.tag,next.asset);
    assert(Number.isSafeInteger(a.size) && a.size>=22 && a.size<=assetLimit,'Ukuran RBZ tidak valid');
    if (a.digest) assert.equal(a.digest,`sha256:${next.sha256}`,'Checksum GitHub berbeda dari manifest');
    const bytes=await download(a.browser_download_url,a.size);
    assert.equal(bytes.length,a.size,'Ukuran RBZ berubah');
    assert.equal(sha(bytes),next.sha256,'Checksum RBZ tidak cocok');
    assert.equal(bytes.subarray(0,4).toString('hex'),'504b0304','Aset bukan RBZ/ZIP');
    return {...p,version:next.v,size:formatSize(a.size),downloadUrl:a.browser_download_url};
  }));
}

export function assertNoRollback(catalog, previous) {
  assert(previous.schema===1 && Array.isArray(previous.plugins),'Status Etalase live tidak valid');
  const current=new Map(catalog.map(p=>[p.id,p]));
  for (const p of previous.plugins) {
    if(p.status!=='available') continue;
    const next=current.get(p.id);
    if(!next || next.status!=='available') continue; // Penghapusan atau hold yang disengaja.
    assert(cmp(next.version,p.version)>=0,`Versi ${p.id} akan mundur; deploy dibatalkan`);
    if(next.version===p.version) assert.equal(next.downloadUrl,p.downloadUrl,`Tautan versi ${p.id} yang sama berubah`);
  }
}

async function boundedDownload(input,max) {
  let next=input;
  for(let i=0;i<5;i++) {
    const u=new URL(next);
    assert(u.protocol==='https:' && !u.username && !u.password && !u.port &&
      ['github.com','release-assets.githubusercontent.com','objects.githubusercontent.com'].includes(u.hostname),'Redirect aset di luar GitHub');
    const r=await fetch(u,{redirect:'manual',signal:AbortSignal.timeout(45000)});
    if(r.status>=300 && r.status<400) {
      const loc=r.headers.get('location');
      assert(loc,'Redirect aset tanpa lokasi');
      await r.body?.cancel();
      next=new URL(loc,u).href;
      continue;
    }
    assert(r.ok,`Unduhan aset gagal: ${r.status}`);
    const chunks=[];
    let n=0;
    for await(const chunk of r.body) {
      n+=chunk.length;
      assert(n<=max,'Unduhan melebihi batas ukuran');
      chunks.push(chunk);
    }
    return Buffer.concat(chunks,n);
  }
  throw new Error('Terlalu banyak redirect aset');
}

async function main() {
  const base=JSON.parse(await readFile(new URL('catalog/plugins.json',root),'utf8'));
  const releases=[];
  const token=process.env.GITHUB_TOKEN;
  for(let page=1;page<=20;page++){
    const r=await fetch(`https://api.github.com/repos/${repo}/releases?per_page=100&page=${page}`,{
      redirect:'error',signal:AbortSignal.timeout(20000),headers:{accept:'application/vnd.github+json',...(token?{authorization:`Bearer ${token}`}:{})}});
    assert(r.ok,`GitHub API gagal: ${r.status}`);
    const batch=await r.json();
    assert(Array.isArray(batch),'GitHub API tidak mengembalikan daftar rilis');
    releases.push(...batch);
    if(batch.length<100)break;
    assert(page<20,'Jumlah rilis melebihi batas; deploy dibatalkan');
  }
  const next=await resolveCatalog(base,releases,boundedDownload);
  const status={schema:1,plugins:next.map(({id,status,version,downloadUrl})=>({id,status,version,downloadUrl}))};
  const origin=process.env.ETALASE_PUBLIC_URL;
  if(origin) {
    const baseUrl=new URL(origin);
    assert(baseUrl.protocol==='https:' && !baseUrl.username && !baseUrl.password && baseUrl.pathname==='/' && !baseUrl.search && !baseUrl.hash,'Gunakan URL dasar HTTPS Etalase');
    const response=await fetch(new URL('plugin-versions.json',baseUrl),{redirect:'error',cache:'no-store',signal:AbortSignal.timeout(15000)});
    if(response.ok) assertNoRollback(next,await response.json());
    else assert(process.env.ETALASE_BOOTSTRAP==='true' && response.status===404,`Status Etalase tidak bisa diperiksa: HTTP ${response.status}`);
  }
  const catalog=new URL('catalog/plugins.json',root);
  const tmp=new URL('catalog/plugins.sync.tmp',root);
  await writeFile(tmp,JSON.stringify(next,null,2)+'\n');
  await rename(tmp,catalog);
  await writeFile(new URL('dist/plugin-versions.json',root),JSON.stringify(status,null,2)+'\n');
  const changed=next.filter((p,i)=>p.version!==base[i].version);
  console.log(changed.length?changed.map(p=>`${p.id} → ${p.version}`).join('\n'):'Tidak ada versi plugin yang berubah.');
}
if(process.argv[1] && import.meta.url===pathToFileURL(process.argv[1]).href) await main();
