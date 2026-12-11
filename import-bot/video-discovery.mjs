import {publicRead} from './tunemir.mjs';
import {recordingTitle} from './downloader.mjs';
import {recordingKey,importArtistMatches} from './request.mjs';

// Host operator's article links Ayase's actual upload and author profile. The profile, not a display name, is trusted.
export const TRUSTED_VIDEO_CHANNELS=Object.freeze([
 {artist:'YOASOBI',provider:'niconico',uploaderId:'86488427',series:'YOASOBI',profile:'https://www.nicovideo.jp/user/86488427',provenance:'https://originalnews.nico/458123'},
 {artist:'Ayase',provider:'niconico',uploaderId:'86488427',profile:'https://www.nicovideo.jp/user/86488427',provenance:'https://originalnews.nico/458123'}
]);
const channelCache=new Map(),catalogCache=new Map();let musicBrainzAt=0;
export function musicVideoTitle(value){return recordingTitle(String(value||'').replace(/[／|｜]\s*(?:TVアニメ|anime|TV animation).*$/iu,'').replace(/_MV$/i,' (MV)'))}
export function exactVideoTitle(value,track){const title=recordingKey(musicVideoTitle(value)),wanted=recordingKey(musicVideoTitle(track.title)),artist=recordingKey(track.artist);return !!wanted&&[wanted,artist+wanted,wanted+artist].includes(title)}
export function isMusicVideoTitle(value){return !/\b(?:live|concert|cover|reaction|teaser|trailer|shorts?|behind the scenes|lyrics?|visuali[sz]er|audio)\b|歌ってみた|踊ってみた|弾いてみた|歌枠|演奏してみた|\bMMD\b|концерт|кавер|реакция|тизер|текст песни/iu.test(value||'')}
export function officialVideoProfiles(artist,relations,provenance){const found=[];for(const relation of relations||[]){if(relation.ended||!['video channel','youtube','free streaming','streaming','social network'].includes(relation.type))continue;let url;try{url=new URL(relation.url?.resource)}catch{continue}if(url.protocol!=='https:'||url.username||url.password||url.port)continue;const nico=url.hostname==='www.nicovideo.jp'&&url.pathname.match(/^\/user\/(\d+)\/?$/);if(nico)found.push({artist,provider:'niconico',uploaderId:nico[1],profile:'https://www.nicovideo.jp/user/'+nico[1],provenance});else if(url.hostname==='vimeo.com'&&/^\/[A-Za-z][A-Za-z0-9_-]*\/?$/.test(url.pathname))found.push({artist,provider:'vimeo',profile:url.origin+url.pathname.replace(/\/$/,''),provenance});else if(['vk.com','www.vk.com'].includes(url.hostname)&&/^\/(?:[A-Za-z][A-Za-z0-9_.-]*|public\d+|club\d+)\/?$/.test(url.pathname))found.push({artist,provider:'vk',profile:'https://vk.com'+url.pathname.replace(/\/$/,''),provenance});else if(url.hostname==='rutube.ru'&&/^\/channel\/\d+\/?$/.test(url.pathname))found.push({artist,provider:'rutube',profile:url.origin+url.pathname.replace(/\/$/,''),provenance})}return found}
// Public metadata services can briefly return 503. Retry before consuming a clip job attempt.
async function readJSON(url,read,signal,options={}){
 for(let attempt=0;attempt<3;attempt++){
  try{
   const bounded=signal?AbortSignal.any([signal,AbortSignal.timeout(12000)]):AbortSignal.timeout(12000);
   return JSON.parse((await read(url,{max:2*1024*1024,signal:bounded,...options})).bytes.toString('utf8'));
  }catch(error){
   if(signal?.aborted||attempt===2||!/503|502|504|timeout|fetch failed/i.test(String(error.message)))throw error;
   await new Promise(resolve=>setTimeout(resolve,1500*(attempt+1)));
  }
 }
}

async function resolveArtistChannels(artist,{read=publicRead,signal}={}){
 const trusted=TRUSTED_VIDEO_CHANNELS.filter(channel=>importArtistMatches(channel.artist,artist));if(trusted.length)return trusted;
 const key=recordingKey(artist);if(channelCache.has(key))return channelCache.get(key);if(channelCache.size>=256)channelCache.clear();
 const task=(async()=>{const wait=Math.max(0,musicBrainzAt+1100-Date.now());if(wait)await new Promise(resolve=>setTimeout(resolve,wait));musicBrainzAt=Date.now();const query='artist:"'+String(artist).replace(/["\\]/g,' ')+'"',result=await readJSON('https://musicbrainz.org/ws/2/artist/?'+new URLSearchParams({query,fmt:'json',limit:'5'}),read,signal);const matches=(result.artists||[]).filter(item=>importArtistMatches(item.name,artist)||item.aliases?.some(alias=>importArtistMatches(alias.name,artist)));if(matches.length!==1||!/^[-a-f0-9]{36}$/.test(matches[0].id))return [];const id=matches[0].id;await new Promise(resolve=>setTimeout(resolve,1100));musicBrainzAt=Date.now();const detail=await readJSON('https://musicbrainz.org/ws/2/artist/'+id+'?inc=url-rels&fmt=json',read,signal);return officialVideoProfiles(artist,detail.relations,'https://musicbrainz.org/artist/'+id)})();channelCache.set(key,task);try{return await task}catch(error){if(signal?.aborted)throw error;console.log('Official video-channel lookup unavailable');throw Object.assign(error,{downloadFailureCode:'SOURCE_DISCOVERY_UNAVAILABLE'})}
}
export function nicoArtistCandidates(items,track,channel){return items.map(item=>({video:item.essential||item,series:item.series})).filter(({video,series})=>/^sm\d+$/.test(video.id||'')&&String(video.owner?.id)===channel.uploaderId&&Number(video.duration)>=53&&Number(video.duration)<=1800&&isMusicVideoTitle(video.title)&&exactVideoTitle(video.title,track)&&(!channel.series||series?.title===channel.series||recordingKey(video.title).startsWith(recordingKey(track.artist)))).map(({video})=>({...channel,id:video.id,title:track.title,url:'https://www.nicovideo.jp/watch/'+video.id}))}
export async function discoverOfficialMusicVideos(track,{downloader,signal,read=publicRead}={}){
 const channels=await resolveArtistChannels(track.artist,{read,signal}),results=[];
 for(const channel of channels.slice(0,3)){
  if(signal?.aborted)throw Error('Задание отменено');
  try{if(channel.provider==='niconico'){
   const cacheKey=channel.uploaderId;let task=catalogCache.get(cacheKey);if(!task){task=(async()=>{const items=[];for(let page=1;page<=3;page++){const data=await readJSON('https://nvapi.nicovideo.jp/v3/users/'+channel.uploaderId+'/videos?'+new URLSearchParams({sortKey:'registeredAt',sortOrder:'desc',pageSize:'100',page:String(page)}),read,signal,{headers:{'x-frontend-id':'6','x-frontend-version':'0'}});if(data.meta?.status!==200)throw Error('Artist video catalog unavailable');items.push(...(data.data?.items||[]));if(items.length>=Number(data.data?.totalCount)||!(data.data?.items||[]).length)break}return items})();if(catalogCache.size>=128)catalogCache.clear();catalogCache.set(cacheKey,task)}
   results.push(...nicoArtistCandidates(await task,track,channel).slice(0,2));
  }else if(channel.provider==='vimeo'){
   const env={PATH:process.env.PATH||'/usr/local/bin:/usr/bin:/bin',LANG:'en_US.UTF-8',http_proxy:downloader.proxy,https_proxy:downloader.proxy};const response=await downloader.execute(downloader.tools.yt,[...downloader.arguments(),'--flat-playlist','--skip-download','--dump-single-json','--','vimeosearch8:'+track.artist+' '+track.title],{signal,timeout:45000,env});const data=JSON.parse(response.stdout);for(const candidate of data.entries||[]){if(!/^\d+$/.test(String(candidate.id))||!isMusicVideoTitle(candidate.title)||!exactVideoTitle(candidate.title,track))continue;const profile=String(candidate.uploader_url||'').replace(/\/$/,'');if(profile!==channel.profile)continue;results.push({...channel,id:String(candidate.id),title:track.title,url:'https://vimeo.com/'+candidate.id})}
  }else if(['vk','rutube'].includes(channel.provider)){
   const env={PATH:process.env.PATH||'/usr/local/bin:/usr/bin:/bin',LANG:'en_US.UTF-8',http_proxy:downloader.proxy,https_proxy:downloader.proxy};
   const channelURL=channel.provider==='rutube'?channel.profile+'/videos/':channel.profile.replace('https://vk.com/','https://vk.com/video/@');
   const response=await downloader.execute(downloader.tools.yt,[...downloader.arguments(),'--flat-playlist','--skip-download','--playlist-end','100','--dump-single-json','--',channelURL],{signal,timeout:45000,env});
   for(const candidate of JSON.parse(response.stdout).entries||[]){
    if(!isMusicVideoTitle(candidate.title)||!exactVideoTitle(candidate.title,track))continue;
    const id=String(candidate.id||''),url=String(candidate.webpage_url||candidate.url||'');
    const valid=channel.provider==='rutube'?/^https:\/\/rutube\.ru\/video\/[a-f0-9]+\/?$/.test(url):/^https:\/\/(?:www\.)?vk\.com\/video-?\d+_\d+$/.test(url);
    if(valid)results.push({...channel,id,title:track.title,url});
   }
  }}catch(error){if(signal?.aborted)throw error;console.log('Verified '+channel.provider+' channel unavailable')}
 }
 return results.slice(0,3);
}
