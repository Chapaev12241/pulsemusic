import {scanSpotifyBrowser} from './spotify-browser.mjs';
// Transfer public playlist metadata, never protected service audio or login credentials.
import {publicRead,decodeHTML} from './tunemir.mjs';
import {sourceURL} from './network.mjs';
import {importMetadata,cleanEdition} from './request.mjs';
function vkLink(u){
 if(!/^(?:(?:www|m|music)\.)?vk\.(?:ru|com)$/.test(u.hostname))return null
 const m=(u.searchParams.get('z')||u.pathname).match(/(?:^|\/)(?:audio_playlist|(?:music\/)?(?:playlists?|album)\/)(-?\d+)_(\d+)(?:_([\da-zA-Z-]+))?(?:\/|$)/)
 if(!m)return null
 const hash=m[3]||u.searchParams.get('access_hash')||''
 return /^[\w-]{0,128}$/.test(hash)?{oid:m[1],pid:m[2],hash}:null
}
async function vkPlaylist(raw,signal,read){
 const params=vkLink(sourceURL(raw))
 const url='https://vk.ru/widget_playlist.php?'+new URLSearchParams(params)
 const {bytes,type}=await read(url,{signal,max:8*1024*1024})
 const html=new TextDecoder(/1251/i.test(type||'')?'windows-1251':'utf-8').decode(bytes)
 const id=html.match(/data-playlist-id="playlist_(-?\d+_\d+)"/)?.[1]
 if(id!==params.oid+'_'+params.pid)throw Error('VK не открыл плейлист. Пришли полную публичную ссылку «Поделиться» с ключом доступа или выбери открытый плейлист.')
 const tracks=[];let unavailable=0
 for(const m of html.matchAll(/\bdata-audio="([^"]+)"/g)){
   // Read only track identity, credits and duration. Discard all stream fields.
   try{
     const [tid,owner,,title,artist,duration]=JSON.parse(decodeHTML(m[1]))
     if(!/^\d+$/.test(tid)||! /^-?\d+$/.test(owner)||!title||!artist)throw Error()
     const meta=track({id:owner+'_'+tid,title:decodeHTML(title),artists:[{name:decodeHTML(artist)}],durationMs:Number(duration)*1000,url:raw},'vk',tracks.length)
     if(meta)tracks.push(meta);else unavailable++
   }catch{unavailable++}
 }
 if(!tracks.length)throw Error('VK не показал треки в публичном плеере.')
 const name=decodeHTML(html.match(/data-title="([^"]+)"/)?.[1]||'VK Музыка').slice(0,100)
 return {tracks,unavailable,truncated:unavailable>0||/data-has-more="1"/.test(html),playlist:{name,source:raw,cover:''},note:'Переношу доступные треки из публичного плеера VK.'}
}
export function playlistTransferSource(raw){const u=sourceURL(raw),host=u.hostname.replace(/^www\./,'');if(vkLink(u))return 'vk';if(host==='open.spotify.com'&&/\/(?:playlist)\/([A-Za-z0-9]+)\/?$/.test(u.pathname))return 'spotify';if(host==='music.apple.com'&&/\/playlist\/(?:[^/]+\/)?pl\.[A-Za-z0-9.-]+\/?$/.test(u.pathname))return 'apple';if(/^music\.yandex\.(?:ru|com|kz|by|ua)$/.test(host)&&(/\/users\/[^/]+\/playlists\/\d+\/?$/.test(u.pathname)||/\/playlists\/[A-Za-z0-9-]+\/?$/.test(u.pathname)))return 'yandex';return null}
function scripts(html){const out=[];for(const m of html.matchAll(/<script\b[^>]*(?:type=["']application\/(?:ld\+)?json["']|id=["'](?:__NEXT_DATA__|serialized-server-data)["'])[^>]*>([\s\S]*?)<\/script>/gi)){try{out.push(JSON.parse(m[1]))}catch{}}return out}
function walk(x,visit,depth=0){if(!x||typeof x!=='object'||depth>24)return;visit(x);for(const child of Object.values(x))if(Array.isArray(child))for(const value of child)walk(value,visit,depth+1);else if(child&&typeof child==='object')walk(child,visit,depth+1)}
function title(html){return decodeHTML(html.match(/<meta[^>]*property=["']og:title["'][^>]*content=["']([^"']+)/i)?.[1]||html.match(/<title[^>]*>([^<]+)/i)?.[1]||'Плейлист').replace(/\s*[—–-]\s*(?:Spotify|Apple Music|Яндекс Музыка).*$/i,'').trim()}
function artwork(value){const raw=typeof value==='string'?value:value?.url||value?.uri||value?.sources?.slice().sort((a,b)=>(b.width||0)-(a.width||0))[0]?.url||value?.[0]?.url||'';if(!raw)return '';try{const u=new URL(raw.startsWith('//')?'https:'+raw:raw.replace(/^(?=(?:avatars\.|music-avatars\.))/,'https://').replaceAll('%%','600x600').replaceAll('{w}','600').replaceAll('{h}','600').replaceAll('{f}','jpg'));return u.protocol==='https:'&&!u.username&&!u.password?sourceURL(u.href).href:''}catch{return ''}}
function credit(row){const attrs=row.attributes||row,artists=row.artists||row.byArtist;return Array.isArray(artists)?artists.map(a=>typeof a==='string'?a:a?.name||a?.attributes?.name).filter(Boolean).join(', '):artists?.name||attrs.artistName||row.subtitle||row.artist?.name||row.artist||''}
function track(row,provider,index,album=''){const item=row?.track||row?.item||row;if(!item||typeof item!=='object')return null;const attrs=item.attributes||item;const name=attrs.name||attrs.title||attrs.trackName;if(!name||cleanEdition(name))return null;const id=String(item.id||item.identifier||item.uri?.split(':').pop()||attrs.url||index);let meta;try{meta=importMetadata({title:name,artist:credit(item),album:attrs.albumName||item.album?.name||item.inAlbum?.name||album})}catch{return null}return {...meta,sourceKey:provider+':'+id,url:provider==='spotify'?'https://open.spotify.com/track/'+id:provider==='apple'?(attrs.url||'https://music.apple.com/song/'+encodeURIComponent(id)):item.url||'',duration:Number(attrs.durationInMillis||item.durationMs||item.duration)/1000||undefined}}
async function readJSON(url,signal,read){const result=JSON.parse((await read(url,{signal,max:2*1024*1024})).bytes.toString('utf8'));if(result?.error||result?.type==='captcha'||result?.captcha)throw Error('Источник требует вход или временно ограничил доступ');return result}
export function parseSpotifyPlaylist(html,raw){const u=sourceURL(raw),id=u.pathname.match(/\/playlist\/([A-Za-z0-9]+)/)?.[1];let entity;for(const root of scripts(html))walk(root,x=>{if(x.uri==='spotify:playlist:'+id||String(x.id)===id&&(x.trackList||x.tracks))entity=x});if(!entity)throw Error('Spotify не отдала общедоступный список. Открой доступ к плейлисту по ссылке.');const rows=entity.trackList||entity.tracks?.items||[],tracks=rows.map((r,i)=>track(r,'spotify',i)).filter(Boolean),expected=Number(entity.tracks?.total||entity.totalCount||entity.trackCount)||0;return {tracks,expected,next:entity.tracks?.next||null,playlist:{name:String(entity.name||entity.title||title(html)).slice(0,100),cover:artwork(entity.coverArt||entity.images),source:u.href},truncated:!expected||rows.length<expected,unavailable:rows.length-tracks.length}}
export function parseApplePlaylist(html,raw){const u=sourceURL(raw),id=u.pathname.split('/').filter(Boolean).at(-1);let entity,ld;for(const root of scripts(html))walk(root,x=>{if(x['@type']==='MusicPlaylist')ld=x;if(String(x.id)===id&&(x.relationships?.tracks||x.tracks))entity=x});let rows=[],expected=0,next=null,name=title(html),cover='';if(entity){const attrs=entity.attributes||entity;const rel=entity.relationships?.tracks||entity.tracks;rows=Array.isArray(rel)?rel:rel?.data||rel?.items||[];expected=Number(attrs.trackCount||rel?.total)||0;next=rel?.next||null;name=attrs.name||attrs.title||name;cover=artwork(attrs.artwork||entity.artwork)}else if(ld){rows=ld.track?.itemListElement||ld.track||ld.tracks||[];if(!Array.isArray(rows))rows=[];expected=Number(ld.numTracks||ld.numberOfItems)||0;name=ld.name||name;cover=artwork(ld.image)}const tracks=rows.map((r,i)=>track(r,'apple',i)).filter(Boolean);if(!tracks.length)throw Error('Apple Music не отдала открытый список. Пришли публичную ссылку через «Поделиться плейлистом»; закрытые плейлисты требуют подключения аккаунта.');return {tracks,expected,next,playlist:{name:String(name).slice(0,100),cover,source:u.href},truncated:!expected||rows.length<expected,unavailable:rows.length-tracks.length}}
async function spotify(raw,signal,read){const id=new URL(raw).pathname.match(/\/playlist\/([A-Za-z0-9]+)/)[1],html=(await read('https://open.spotify.com/embed/playlist/'+id,{signal})).bytes.toString('utf8'),result=parseSpotifyPlaylist(html,raw);let next=result.next;const visited=new Set();while(next){const u=new URL(next,'https://api.spotify.com');if(u.origin!=='https://api.spotify.com'||u.pathname!=='/v1/playlists/'+id+'/tracks'||u.username||u.password||visited.has(u.href)||visited.size>=10000)throw Error('Spotify вернула неверную пагинацию');visited.add(u.href);let page;try{page=await readJSON(u.href,signal,read)}catch(e){if(signal?.aborted)throw e;result.truncated=true;break}if(!Array.isArray(page.items))throw Error('Spotify не отдала страницу плейлиста');result.tracks.push(...page.items.map((r,i)=>track(r,'spotify',result.tracks.length+i)).filter(Boolean));next=page.next||null;result.truncated=!!next||result.expected>result.tracks.length}if(result.truncated){if(read===publicRead){try{const browser=await scanSpotifyBrowser(raw,{signal});if(!browser.truncated||browser.tracks.length>result.tracks.length)return {...browser,playlist:{...result.playlist,...browser.playlist,cover:browser.playlist?.cover||result.playlist?.cover,source:browser.playlist?.source||result.playlist?.source||raw}}}catch(e){if(signal?.aborted)throw e}}result.note='Spotify открыла только часть списка. Для полного закрытого плейлиста нужно подключение аккаунта или публичный экспорт.';}delete result.next;delete result.expected;return result}
async function apple(raw,signal,read){const html=(await read(raw,{signal,max:2*1024*1024})).bytes.toString('utf8'),result=parseApplePlaylist(html,raw);let next=result.next;const visited=new Set(),origin=new URL(raw).origin;while(next){const u=new URL(next,raw);if(u.origin!==origin||u.pathname!==new URL(raw).pathname||u.username||u.password||visited.has(u.href)||visited.size>=10000) {result.truncated=true;break}visited.add(u.href);let page;try{page=parseApplePlaylist((await read(u.href,{signal})).bytes.toString('utf8'),raw)}catch(e){if(signal?.aborted)throw e;result.truncated=true;break}const known=new Set(result.tracks.map(t=>t.sourceKey)),fresh=page.tracks.filter(t=>!known.has(t.sourceKey));if(!fresh.length){result.truncated=true;break}result.tracks.push(...fresh);next=page.next;result.truncated=!!next||result.expected>result.tracks.length}if(result.truncated)result.note='Apple Music открыла только часть списка. Закрытые страницы и скрытая пагинация требуют подключения аккаунта или публичного экспорта.';delete result.next;delete result.expected;return result}
// The public site streams Next.js data over multiple script tags. Parse JSON only.
function yandexPage(html,match){
 const chunks=[],entries=new Map();let list
 function visit(x){
   const p=x.preloadedPlaylist||x.playlist||x
   if(!list&&Array.isArray(p.tracks)&&(p.title||p.name)&&
     (!match||((!p.kind||String(p.kind)===match[2])&&
     [p.uid,p.owner?.uid,p.owner?.login].filter(Boolean).map(String).some(v=>v===decodeURIComponent(match[1])))))list=p
   if(x.id&&x.title&&Array.isArray(x.artists)&&x.artists.length)entries.set(String(x.id),x)
 }
 for(const root of scripts(html))walk(root,visit)
 for(const m of html.matchAll(/<script\b[^>]*>([\s\S]*?)<\/script>/gi)){
   const body=m[1].trim()
   if(!body.includes('__next_f')&&!body.includes('__STATE_PATCHES__'))continue
   const payload=body.split('; window.dispatchEvent(')[0].match(/\.push\(([\s\S]*)\);?$/)?.[1]
   if(!payload)continue
   try{
     const v=JSON.parse(payload)
     if(v[0]===1&&typeof v[1]==='string')chunks.push(v[1])
     else walk(v,visit)
   }catch{}
 }
 for(const line of chunks.join('').split('\n')){
   const payload=line.replace(/^[a-f0-9]+:/i,'')
   if(/^[\[{]/.test(payload))try{walk(JSON.parse(payload),visit)}catch{}
 }
 const canonical=html.match(/<link\s+rel="canonical"\s+href="https:\/\/music\.yandex\.[a-z]+\/album\/(\d+)\/track\/(\d+)"/i)
 const name=html.match(/<meta property="og:title" content="([^"]+)"/i)?.[1]
 const artist=html.match(/<meta property="og:description" content="([^"]+?)\s*•\s*Трек/i)?.[1]
 if(canonical&&name&&artist&&!entries.has(canonical[2]))entries.set(canonical[2],{
   id:canonical[2],title:decodeHTML(name),artists:[{name:decodeHTML(artist)}],albums:[{id:canonical[1]}]
 })
 return {list,entries}
}
async function yandex(raw,signal,read){
 const u=new URL(raw),match=u.pathname.match(/\/users\/([^/]+)\/playlists\/(\d+)/)
 let list,entries=new Map()
 const optional=async fn=>{try{return await fn()}catch(e){if(signal?.aborted)throw e;return null}}
 if(match){
   const api=new URL('/handlers/playlist.jsx',u.origin)
   api.search=new URLSearchParams({owner:decodeURIComponent(match[1]),kinds:match[2],light:'true'}).toString()
   const data=await optional(()=>readJSON(api.href,signal,read))
   list=data?.playlist||data?.result||data
 }
 const page=async url=>yandexPage((await read(url,{signal,max:8*1024*1024})).bytes.toString('utf8'),match)
 if(!Array.isArray(list?.tracks)){
   const result=await page(u.origin+u.pathname)
   list=result.list;entries=result.entries
 }
 if(!list||list.visibility==='private')throw Error('Яндекс Музыка не показала список. Проверь публичный доступ к плейлисту или повтори позже.')
 if(list.tracks.every(t=>Number.isSafeInteger(t?.originalIndex)))list.tracks.sort((a,b)=>a.originalIndex-b.originalIndex)
 const albums=new Map()
 for(const ref of list.tracks){
   const t=ref?.track||ref
   if(!t?.id)continue
   const id=String(t.id)
   albums.set(id,t.albumId||ref.albumId||t.albums?.[0]?.id)
   if(t.title&&credit(t))entries.set(id,t)
 }
 const ids=(list.trackIds?.length?list.trackIds:list.tracks).map(x=>String(x?.track?.id??x?.id??x).split(':')[0])
 const missing=()=>[...new Set(ids.filter(id=>/^\d+$/.test(id)&&!entries.has(id)))]
 const batch=missing()
 for(let i=0;i<batch.length;i+=100){
   const url=new URL('/handlers/track-entries.jsx',u.origin)
   url.search=new URLSearchParams({entries:batch.slice(i,i+100).join(','),lang:'ru','external-domain':u.hostname,overembed:'false',strict:'true'}).toString()
   const more=await optional(()=>readJSON(url.href,signal,read))
   if(!more)break
   for(const t of Array.isArray(more)?more:more.tracks||[])if(t?.title&&credit(t))entries.set(String(t.id),t)
 }
 // Album pages can resolve several playlist entries at once. Limit concurrent requests.
 const groups=new Map()
 for(const id of missing()){
   const album=albums.get(id),key=/^\d+$/.test(album)?'/album/'+album:'/track/'+id
   if(!groups.has(key))groups.set(key,[])
   groups.get(key).push(id)
 }
 const work=Array.from(groups)
 let cursor=0
 async function hydrate(){
   while(cursor<work.length){
     signal?.throwIfAborted()
     const [path,keys]=work[cursor++]
     for(const id of keys){
       if(entries.has(id))continue
       let result=await optional(()=>page(u.origin+path+(path.startsWith('/album/')?'/track/'+id:'')))
       // A reissued album may point to a different edition. Resolve by the exact track ID.
       if(!result?.entries.has(id)&&path.startsWith('/album/')){
         result=await optional(()=>page(u.origin+'/track/'+id))
       }
       if(result)for(const [key,value] of result.entries)if(albums.has(key)&&!entries.has(key))entries.set(key,value)
     }
   }
 }
 await Promise.all(Array.from({length:Math.min(4,work.length)},hydrate))
 const tracks=[]
 for(const [i,id] of ids.entries()){
   const t=entries.get(id)
   if(!t)continue
   const meta=track({...t,name:t.title,album:{name:t.albums?.[0]?.title}},'yandex',i)
   if(meta){meta.url='https://music.yandex.ru/album/'+(t.albums?.[0]?.id||albums.get(id)||0)+'/track/'+id;tracks.push(meta)}
 }
 const unavailable=Math.max(ids.length,Number(list.trackCount)||0)-tracks.length
 if(!tracks.length)throw Error('Яндекс Музыка не вернула доступные названия треков. Повтори позже.')
 return {tracks,truncated:unavailable>0,unavailable,playlist:{name:String(list.title||list.name||'Плейлист Яндекс Музыки').slice(0,100),cover:artwork(list.cover?.uri||list.cover?.itemsUri?.[0]||list.coverUri),source:raw}}
}
export async function scanPlaylistTransfer(raw,signal,read=publicRead){const kind=playlistTransferSource(raw);try{if(kind==='vk')return await vkPlaylist(raw,signal,read);if(kind==='spotify')return await spotify(raw,signal,read);if(kind==='apple')return await apple(raw,signal,read);if(kind==='yandex')return await yandex(raw,signal,read)}catch(e){if(signal?.aborted)throw e;throw Error(e.message||'Не удалось прочитать публичный плейлист')}throw Error('Пришли ссылку на плейлист Spotify, Apple Music, VK или Яндекс Музыки')}
export async function playlistTransferCover(raw,signal,read=publicRead){if(!raw)return '';if(/^data:image\/jpeg;base64,/.test(raw)&&raw.length<410000)return raw;try{const response=await read(sourceURL(raw).href,{signal,max:300000});const bytes=response.bytes;return bytes.length>3&&bytes[0]===255&&bytes[1]===216?'data:image/jpeg;base64,'+bytes.toString('base64'):''}catch(e){if(signal?.aborted)throw e;return ''}}
